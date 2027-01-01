package com.waka.identity.admin;

import com.waka.finance.LedgerGuard;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.TeamChatFiles;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.notifications.PushSender;
import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.security.KeyPairGenerator;
import java.security.SecureRandom;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;

/**
 * K114. Founder, 31 December 2026 (« fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer des
 * images et d'ecrire aussi à chacun individuellement »), on real MySQL (opt-in): who writes to whom, that nobody reaches a
 * conversation that is not his, what is kept and erased, and what the phones say. Random keys give each run its own
 * namespace; phones and e-mails are captured in memory, never sent; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class TeamChatMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) {
        String id() { return person.account.toString(); }
    }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com", DENIS = "denis.ngono@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1";
    /** Long sessions: a check may cross a night. */
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofHours(12), Duration.ofHours(24), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    /** 10:00 in Douala. */
    private static final Instant MORNING = Instant.parse("2026-12-04T09:00:00Z");
    private final String client = UUID.randomUUID().toString();
    private final Map<UUID, String> names = new HashMap<>();
    @TempDir Path folder;
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AdminTeam team;
    private Phones phones;
    private StaffNotices notices;
    private TeamChat chat;
    private PersistentProfileService profiles;
    private String gate;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[][] keys = new byte[16][32];
        for (byte[] key : keys) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox(); phones = new Phones();
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(keys[0], keys[1], random), clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofHours(48), Duration.ofHours(24)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random), new PasswordHasher(1_000, random), mailbox,
                EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[5], keys[6], "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        notices = new StaffNotices(admin, manager, new ProfileCrypto(keys[7], keys[8], "cle-locale", random), keys[9], "cle-publique", phones, () -> false, clock);
        chat = new TeamChat(admin, notices, new TeamChatFiles(new PrivateFileStore(folder, keys[10], keys[11], "cle-locale", random)),
                new ProfileCrypto(keys[12], keys[13], "cle-locale", random), keys[9], clock);
        chat.useNames(names::get);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[14], keys[15], "cle-locale", random), Duration.ofMinutes(10), clock);
        admin.prospectors(new Prospectors(admin, profiles, random));
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
        for (String table : List.of("admin_invitation", "admin_grant", "staff_push_device", "team_message")) refs.addAll(jdbc.queryForList("SELECT id FROM " + table + " WHERE gate_hash=?", String.class, gate));
        for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
        for (String table : List.of("team_message_told", "team_message_reader", "team_message", "staff_notice_recipient", "staff_notice", "staff_notice_mute", "staff_push_device", "money_seal",
                "account_deletion", "commercial", "identity_profile_command", "identity_profile", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure",
                "identity_session_recovery", "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    // ---- Who writes to whom ----

    /** « moi et le supléant et pour les autres chaque chef a son groupe d'equipe à qui il peut ecrire aussi ». */
    @Test void theFounderAndTheDeputyWriteToEachPersonAndEachChiefHasTheGroupOfHisService() {
        Staff founder = staff(signUp(FOUNDER));
        assertEquals(List.of(), list(founder), "alone: nobody to write to");
        Staff deputy = member(founder, PAUL, StaffPost.SUPPLEANT, CHEF), chief = member(founder, AMINA, StaffPost.MARKETING, CHEF);
        assertEquals(List.of("team:Toute l’équipe", "direct:Fondateur", "direct:Suppléant"), list(chief), "a service of one person has no group");
        Staff member = member(founder, BRUNO, StaffPost.MARKETING, MEMBRE), alone = member(founder, CARINE, StaffPost.FINANCES, MEMBRE);
        fresh();
        assertEquals(List.of("team:Toute l’équipe", "service:Marketing", "direct:Finances", "direct:Marketing", "direct:Marketing (responsable)", "direct:Suppléant"), list(founder));
        assertEquals(List.of("team:Toute l’équipe", "service:Marketing", "direct:Finances", "direct:Fondateur", "direct:Marketing", "direct:Marketing (responsable)"), list(deputy));
        assertEquals(List.of("team:Toute l’équipe", "service:Marketing", "direct:Fondateur", "direct:Suppléant"), list(chief));
        assertEquals(list(chief), list(member), "two members do not write to each other in private");
        assertEquals(List.of("team:Toute l’équipe", "direct:Fondateur", "direct:Suppléant"), list(alone), "no chief, no group of the service");
        assertEquals(5, conversation(alone, "team", null).people().size());
        assertEquals(4, conversation(chief, "service", null).people().size(), "the chief, his member, the founder and the deputy");
        assertEquals(1, conversation(chief, "service", null).people().stream().filter(TeamChat.PersonView::you).count());
        assertEquals(id(founder, "service", null), id(member, "service", null), "one same group for all");
        assertEquals(id(founder, "direct", "Finances"), id(alone, "direct", "Fondateur"), "one same conversation for both");
        assertTrue(home(founder).removesAny());
        for (Staff other : List.of(deputy, chief, member, alone)) assertFalse(home(other).removesAny());
    }

    /** K119: a prospector works outside. He writes to the founder and to the deputy; the group of the team never shows him, nor to him. */
    @Test void aProspectorWritesToTheFounderAndTheDeputyAndIsNotInTheGroup() {
        Staff founder = staff(signUp(FOUNDER)), deputy = member(founder, PAUL, StaffPost.SUPPLEANT, CHEF), amina = member(founder, AMINA, StaffPost.MARKETING, MEMBRE);
        Person serge = signUp(DENIS);
        profiles.patch(serge.token, client, UUID.randomUUID(), 1, "Denis Ngono");
        team.invite(founder.person.token, client, founder.adminToken, DENIS, StaffPost.PROSPECTEUR, MEMBRE, "DOUALA", null);
        Staff prospector = staff(serge);
        fresh();
        assertEquals(List.of("direct:Fondateur", "direct:Suppléant"), list(prospector));
        assertEquals(3, conversation(founder, "team", null).people().size(), "the founder, the deputy and Amina");
        assertEquals(List.of("team:Toute l’équipe", "direct:Fondateur", "direct:Suppléant"), list(amina), "nobody else reaches him");
        UUID group = id(founder, "team", null), hers = id(amina, "direct", "Fondateur");
        for (UUID closed : List.of(group, hers)) {
            assertAdmin(AdminException.Code.NOT_FOUND, () -> read(prospector, closed));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> send(prospector, closed, "Bonjour à tous"));
        }
        send(prospector, id(prospector, "direct", "Fondateur"), "J’ai inscrit trois chauffeurs à Akwa.");
        assertEquals(1, unread(founder));
        assertEquals(0, unread(deputy));
        // On a break: no conversation at all, and nobody writes to him meanwhile.
        team.pause(founder.person.token, client, founder.adminToken, serge.account, true);
        fresh();
        assertThrows(AdminException.class, () -> home(prospector));
        assertTrue(list(deputy).stream().noneMatch(one -> one.contains("Prospect")), list(deputy).toString());
    }

    @Test void everybodyWritesInTheGroupAndEachSeesWhoWroteAndWhatIsNew() {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE), bruno = member(founder, BRUNO, StaffPost.SERVICE_CLIENT, MEMBRE);
        names.put(amina.person.account, "Amina");
        fresh();
        UUID group = id(founder, "team", null);
        TeamChat.MessageView first = send(founder, group, "  Bonjour à tous 👋\nRéunion à 15 h.  ");
        assertEquals("Bonjour à tous 👋\nRéunion à 15 h.", first.text());
        assertTrue(first.mine() && first.removable() && !first.idempotentReplay());
        clock.advance(2);
        send(amina, group, "Bien reçu <b>chef</b> ' OR 1=1 --");
        assertEquals(1, unread(founder)); assertEquals(1, unread(amina)); assertEquals(2, unread(bruno));
        var seen = read(bruno, group).messages();
        assertEquals(List.of("Fondateur", "Amina"), seen.stream().map(TeamChat.MessageView::by).toList());
        assertNull(seen.getFirst().post());
        assertEquals("Service client", seen.getLast().post(), "a first name comes with the post");
        assertEquals("Bien reçu <b>chef</b> ' OR 1=1 --", seen.getLast().text());
        assertFalse(seen.getLast().mine() || seen.getLast().removable());
        var last = conversation(bruno, "team", null).last();
        assertEquals("Amina", last.by()); assertFalse(last.mine()); assertEquals("text", last.kind());
        chat.read(bruno.person.token, client, bruno.adminToken, group, seen.getFirst().seq());
        assertEquals(1, unread(bruno));
        chat.read(bruno.person.token, client, bruno.adminToken, group, Long.MAX_VALUE);
        chat.read(bruno.person.token, client, bruno.adminToken, group, 1);
        assertEquals(0, unread(bruno), "it never goes back");
        send(founder, group, "Encore un mot");
        assertEquals(1, unread(bruno), "reading « everything » does not hide what comes next");
        // Two people with the same post and no name are told apart, and nobody's address is ever shown.
        names.clear();
        var again = chatWithoutMemory();
        var titles = again.home(founder.person.token, client, founder.adminToken).conversations().stream().filter(one -> one.kind().equals("direct")).map(TeamChat.ConversationView::title).toList();
        assertEquals(List.of("Service client 1", "Service client 2"), titles.stream().sorted().toList());
        // Nor do two people with the same first name and the same post look the same: a private message goes to the right one.
        names.put(amina.person.account, "Paul"); names.put(bruno.person.account, "Paul");
        var same = chatWithoutMemory().home(founder.person.token, client, founder.adminToken).conversations().stream().filter(one -> one.kind().equals("direct")).toList();
        assertEquals(List.of("Paul 1", "Paul 2"), same.stream().map(TeamChat.ConversationView::title).sorted().toList());
        assertEquals(List.of("Service client", "Service client"), same.stream().map(TeamChat.ConversationView::post).toList());
    }

    /** IDOR: an identifier that is not in one's own list does not exist, whatever is asked with it. */
    @Test void aConversationOfOthersDoesNotExist() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), deputy = member(founder, PAUL, StaffPost.SUPPLEANT, CHEF), chief = member(founder, AMINA, StaffPost.MARKETING, CHEF),
                member = member(founder, BRUNO, StaffPost.MARKETING, MEMBRE), other = member(founder, CARINE, StaffPost.FINANCES, MEMBRE);
        fresh();
        UUID service = id(chief, "service", null), privately = id(founder, "direct", "Marketing"), ofTheDeputy = id(deputy, "direct", "Marketing"), team = id(other, "team", null);
        var said = send(chief, service, "Les affiches sont prêtes");
        var picture = picture(founder, privately, UUID.randomUUID(), png(40, 40));
        send(deputy, ofTheDeputy, "Entre nous");
        for (var reach : List.of(Map.entry(other, service), Map.entry(other, privately), Map.entry(chief, privately), Map.entry(founder, ofTheDeputy), Map.entry(other, UUID.randomUUID()))) {
            Staff who = reach.getKey(); UUID where = reach.getValue();
            assertAdmin(AdminException.Code.NOT_FOUND, () -> read(who, where));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.messages(who.person.token, client, who.adminToken, where, 5L, null));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> send(who, where, "Coucou"));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> picture(who, where, UUID.randomUUID(), png(40, 40)));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> { chat.read(who.person.token, client, who.adminToken, where, 1); return null; });
            for (UUID message : List.of(said.id(), picture.id())) {
                assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.picture(who.person.token, client, who.adminToken, where, message));
                assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.remove(who.person.token, client, who.adminToken, where, message));
                // A message of another conversation, asked through one's own.
                assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.picture(other.person.token, client, other.adminToken, team, message));
                assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.remove(other.person.token, client, other.adminToken, team, message));
            }
        }
        assertEquals(1, files().size(), "a refused picture leaves nothing behind");
        assertEquals(0, unread(other));
        assertEquals("Les affiches sont prêtes", read(member, service).messages().getFirst().text());
        // Not a member of the team at all.
        Person stranger = signUp(DENIS);
        assertThrows(RuntimeException.class, () -> chat.home(stranger.token, client, founder.adminToken));
        assertThrows(RuntimeException.class, () -> chat.messages(stranger.token, client, founder.adminToken, team, null, null));
    }

    @Test void aRightTakenAwayClosesTheConversationAtOnce() {
        Staff founder = staff(signUp(FOUNDER)), chief = member(founder, AMINA, StaffPost.MARKETING, CHEF), member = member(founder, BRUNO, StaffPost.MARKETING, MEMBRE),
                second = member(founder, CARINE, StaffPost.MARKETING, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null), service = id(member, "service", null), privately = id(member, "direct", "Fondateur");
        send(member, service, "Je m'en occupe");
        chat.read(member.person.token, client, member.adminToken, group, send(second, group, "Salut").seq());
        send(second, group, "Bonjour");
        send(founder, privately, "Passe me voir");
        assertEquals(2, unread(member));
        clock.advance(1);
        team.changePost(founder.person.token, client, founder.adminToken, member.person.account, StaffPost.FINANCES, MEMBRE);
        assertAdmin(AdminException.Code.NOT_FOUND, () -> read(member, service), "at once: neither another session nor a wait");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> send(member, service, "Encore là ?"));
        assertEquals(2, unread(member), "another post makes nobody forget what was not read");
        char[] open = reopen(member.person, member.secret);
        Staff moved = new Staff(member.person, member.secret, open);
        assertAdmin(AdminException.Code.NOT_FOUND, () -> read(moved, service), "another service");
        assertEquals("Bonjour", read(moved, group).messages().getLast().text());
        send(moved, privately, "Merci");
        team.remove(founder.person.token, client, founder.adminToken, second.person.account);
        assertThrows(RuntimeException.class, () -> read(second, group));
        assertThrows(RuntimeException.class, () -> chat.home(second.person.token, client, second.adminToken));
        fresh();
        var kept = read(founder, group).messages();
        assertEquals("Ancien membre", kept.getLast().by());
        assertEquals("Bonjour", kept.getLast().text());
        assertEquals(List.of("team:Toute l’équipe", "direct:Finances", "direct:Marketing (responsable)"), list(founder), "a chief left alone has no group any more");
        assertEquals(3, conversation(chief, "team", null).people().size());
    }

    /** With the sealed register on, a post written straight into the database opens no group and no private conversation. */
    @Test void aPostWithoutItsSealOpensNothing() {
        LedgerGuard.open(jdbc, manager, gate, new SecureRandom().generateSeed(32), clock);
        Staff founder = staff(signUp(FOUNDER)), chief = member(founder, AMINA, StaffPost.MARKETING, CHEF), member = member(founder, BRUNO, StaffPost.MARKETING, MEMBRE),
                finances = member(founder, CARINE, StaffPost.FINANCES, MEMBRE);
        fresh();
        assertEquals(List.of("team:Toute l’équipe", "service:Marketing", "direct:Fondateur"), list(member));
        jdbc.update("UPDATE admin_staff_post SET post='SUPPLEANT',post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, finances.id());
        fresh();
        assertEquals(List.of("team:Toute l’équipe", "direct:Fondateur"), list(finances));
        assertEquals(3, conversation(member, "service", null).people().size(), "nobody slipped into the group");
        assertEquals(List.of("team:Toute l’équipe", "service:Marketing", "direct:Fondateur"), list(chief));
    }

    @Test void somebodyWhoJoinsLaterReadsTheGroupButIsNotToldOfTheOldMessages() {
        Staff founder = staff(signUp(FOUNDER)), chief = member(founder, AMINA, StaffPost.MARKETING, CHEF);
        fresh();
        for (int i = 0; i < 3; i++) send(founder, id(founder, "team", null), "Message " + i);
        clock.advance(60);
        Staff late = member(founder, BRUNO, StaffPost.MARKETING, MEMBRE);
        fresh();
        assertEquals(0, unread(late));
        assertEquals(3, read(late, id(late, "team", null)).messages().size());
        assertEquals(3, unread(chief));
    }

    // ---- Writing ----

    @Test void theSameSendingMakesOneMessage() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null), privately = id(founder, "direct", null), key = UUID.randomUUID(), other = UUID.randomUUID();
        var sent = send(founder, group, key, "Bonjour");
        var again = send(founder, group, key, "Bonjour");
        assertEquals(sent.id(), again.id());
        assertTrue(again.idempotentReplay());
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> send(founder, group, key, "Bonsoir"));
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> send(founder, privately, key, "Bonjour"));
        assertFalse(send(amina, group, key, "Bonjour").idempotentReplay(), "a key belongs to its author");
        byte[] picture = png(60, 40);
        var shown = picture(founder, group, other, picture);
        assertEquals(shown.id(), picture(founder, group, other, picture).id());
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> picture(founder, group, other, png(61, 40)));
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> send(founder, group, other, "Bonjour"));
        assertEquals(3, rows("team_message")); assertEquals(1, files().size());
    }

    @Test void aPersonCannotFloodTheTeam() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(amina, "team", null), first = UUID.randomUUID();
        send(amina, group, first, "Message 0");
        for (int i = 1; i < TeamChat.PER_MINUTE; i++) send(amina, group, "Message " + i);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> send(amina, group, "Un de trop"));
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> picture(amina, group, UUID.randomUUID(), png(40, 40)));
        assertTrue(send(amina, group, first, "Message 0").idempotentReplay(), "a repeat is never refused");
        send(founder, group, "Moi, je peux");
        clock.advance(61);
        send(amina, group, "Une minute plus tard");
        jdbc.update("UPDATE team_message SET kind='photo',text_cipher=NULL,photo_file_id=id WHERE gate_hash=? AND author_account_id=?", gate, amina.id());
        String copy = "INSERT INTO team_message (gate_hash,id,conversation_id,author_account_id,kind,key_id,photo_file_id,request_mac,payload_mac,created_at,erase_after) VALUES (?,?,?,?,'photo','k',?,?,?,?,?)";
        for (int i = rows("team_message") - 1; i < TeamChat.PICTURES_A_DAY; i++) {
            String id = UUID.randomUUID().toString(), mac = id.replace("-", "").repeat(2);
            jdbc.update(copy, gate, id, group.toString(), amina.id(), id, mac, mac, sql(clock.instant()), sql(clock.instant().plus(TeamChat.KEPT)));
        }
        clock.advance(120);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> picture(amina, group, UUID.randomUUID(), png(40, 40)));
        send(amina, group, "Un texte passe encore");
        assertEquals(0, files().size());
    }

    @Test void aTextThatCouldDeceiveOrBreakIsRefused() {
        Staff founder = staff(signUp(FOUNDER)); member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null);
        for (String wrong : new String[] { "", "   \n ", "a".repeat(TeamChat.MAX_TEXT + 1), "a\n".repeat(TeamChat.MAX_LINES) + "b", "a\u0000b", "a\tb", "a\rb", "\u202Etxt.exe", "a\u2066b", "a\uD83Db" })
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> send(founder, group, wrong), wrong);
        String longest = "é".repeat(TeamChat.MAX_TEXT), smile = "😀".repeat(TeamChat.MAX_TEXT / 2);
        assertEquals(longest, send(founder, group, longest).text());
        assertEquals(smile, send(founder, group, smile).text());
        var last = conversation(founder, "team", null).last().text();
        assertTrue(last.length() <= 120 && last.endsWith("…") && !Character.isHighSurrogate(last.charAt(last.length() - 2)), "never half a picture character");
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> chat.messages(founder.person.token, client, founder.adminToken, group, 0L, null));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> { chat.read(founder.person.token, client, founder.adminToken, group, 0); return null; });
    }

    // ---- Pictures ----

    @Test void aPictureIsMadeAgainKeptEncryptedAndSeenByItsConversationOnly() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null);
        byte[] taken = withPlace(jpeg(2600, 1300));
        assertTrue(new String(taken, StandardCharsets.ISO_8859_1).contains("GPS-3.8480"));
        var sent = picture(amina, group, UUID.randomUUID(), taken, "image/jpeg");
        assertEquals(List.of("photo", 2000, 1000), List.of(sent.kind(), sent.width(), sent.height()));
        byte[] shown = chat.picture(founder.person.token, client, founder.adminToken, group, sent.id()).jpeg();
        assertFalse(new String(shown, StandardCharsets.ISO_8859_1).contains("GPS"));
        assertEquals(2000, ImageIO.read(new java.io.ByteArrayInputStream(shown)).getWidth());
        byte[] kept = Files.readAllBytes(files().getFirst());
        assertFalse(new String(kept, StandardCharsets.ISO_8859_1).contains("JFIF"), "encrypted on the disk");
        assertEquals("photo", conversation(founder, "team", null).last().kind());
        assertEquals(16, picture(founder, group, UUID.randomUUID(), png(16, 16)).width());
        byte[] page = "<html><script>alert(1)</script></html>".getBytes(StandardCharsets.UTF_8), cut = Arrays.copyOf(taken, 400);
        for (byte[] wrong : new byte[][] { page, cut, new byte[0], png(15, 40), "GIF89a".getBytes(StandardCharsets.US_ASCII) })
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> picture(founder, group, UUID.randomUUID(), wrong));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> picture(founder, group, UUID.randomUUID(), png(40, 40), "image/svg+xml"));
        assertEquals(2, files().size());
        var text = send(founder, group, "Belle photo");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> chat.picture(founder.person.token, client, founder.adminToken, group, text.id()));
    }

    // ---- Taking back ----

    @Test void eachTakesBackHisOwnMessagesAndTheFounderAnybodys() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), deputy = member(founder, PAUL, StaffPost.SUPPLEANT, CHEF), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null);
        var hers = send(amina, group, "Numéro du client : à garder pour vous");
        var picture = picture(amina, group, UUID.randomUUID(), png(40, 40));
        var his = send(founder, group, "Réunion annulée");
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> remove(amina, group, his));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> remove(deputy, group, hers), "the founder only");
        assertTrue(read(founder, group).messages().stream().allMatch(TeamChat.MessageView::removable));
        assertEquals(List.of(false, false, false), read(deputy, group).messages().stream().map(TeamChat.MessageView::removable).toList());
        String before = read(deputy, group).stamp();
        assertEquals(3, unread(deputy));
        var gone = remove(founder, group, hers);
        assertEquals(List.of("removed", "founder"), List.of(gone.kind(), gone.removedBy()));
        assertNull(gone.text());
        assertEquals("author", remove(amina, group, picture).removedBy());
        assertEquals(0, files().size(), "the picture is erased");
        assertEquals("founder", remove(amina, group, hers).removedBy(), "already done");
        assertEquals(1, unread(deputy));
        assertNotEquals(before, read(deputy, group).stamp(), "an open page learns of it");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM team_message WHERE gate_hash=? AND removed_at IS NOT NULL AND (text_cipher IS NOT NULL OR photo_file_id IS NOT NULL)", Integer.class, gate));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='TEAM_MESSAGE_REMOVED' AND actor_ref=? AND object_ref=?", Integer.class, founder.id(), hers.id().toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='TEAM_MESSAGE_REMOVED' AND actor_ref=?", Integer.class, amina.id()), "one's own is not a decision");
        remove(founder, group, his);
        assertEquals("removed", conversation(amina, "team", null).last().kind());
        assertNull(conversation(amina, "team", null).last().text());
    }

    // ---- Reading again, and older ----

    @Test void anOpenPageAsksForNothingWhenNothingChangedAndReadsOlderOnes() {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        UUID group = id(founder, "team", null);
        assertEquals(List.of(), read(amina, group).messages());
        for (int i = 1; i <= TeamChat.LISTED + 5; i++) { if (i % 15 == 0) clock.advance(61); send(founder, group, "Message " + i); }
        var latest = read(amina, group);
        assertEquals(TeamChat.LISTED, latest.messages().size()); assertTrue(latest.more());
        assertEquals(List.of("Message 6", "Message 55"), List.of(latest.messages().getFirst().text(), latest.messages().getLast().text()));
        assertNull(chat.messages(amina.person.token, client, amina.adminToken, group, null, latest.stamp()));
        var older = chat.messages(amina.person.token, client, amina.adminToken, group, latest.messages().getFirst().seq(), latest.stamp());
        assertEquals(5, older.messages().size()); assertFalse(older.more());
        send(founder, group, "Nouveau");
        assertNotNull(chat.messages(amina.person.token, client, amina.adminToken, group, null, latest.stamp()));
    }

    // ---- The phones ----

    @Test void thePhonesSayOnlyThatThereAreMessages() {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE), bruno = member(founder, BRUNO, StaffPost.FINANCES, MEMBRE);
        names.put(founder.person.account, "Franck");
        fresh();
        phone(founder, "f"); phone(amina, "a"); phone(bruno, "b");
        phones.clear();
        UUID group = id(founder, "team", null);
        send(founder, group, "Le code du coffre");
        assertEquals(0, chat.tellPhones(), "whoever has it open has a few seconds to read it");
        clock.advance(9);
        chat.read(bruno.person.token, client, bruno.adminToken, group, Long.MAX_VALUE);
        assertEquals(1, chat.tellPhones());
        assertEquals(List.of(token("a")), phones.to, "not its author, nor the one who read it");
        var told = phones.sent.getFirst();
        assertEquals("Nouveau message de l’équipe", told.title());
        assertEquals(Map.of("about", "message", "section", "messages"), told.data());
        for (String secret : List.of("coffre", "Franck", "Fondateur")) assertFalse((told.title() + told.body()).contains(secret));
        assertFalse(told.urgent());
        assertEquals(0, chat.tellPhones(), "once");
        // One a minute at most, and it says how many wait.
        send(founder, group, "Deux"); send(bruno, group, "Trois");
        clock.advance(10);
        phones.clear(); chat.tellPhones();
        assertFalse(phones.to.contains(token("a")));
        clock.advance(60);
        chat.tellPhones();
        assertEquals("3 nouveaux messages de l’équipe", phones.sent.get(phones.to.indexOf(token("a"))).title());
        // Between the founder and one person: nobody else's phone.
        clock.advance(120); phones.clear();
        send(founder, id(founder, "direct", "Finances"), "Rien que pour toi");
        clock.advance(9);
        chat.tellPhones();
        assertEquals(List.of(token("b")), phones.to);
        // Turned off from the bell; the others go on.
        assertTrue(notices.settings(amina.person.token, client, amina.adminToken).subjects().stream().anyMatch(one -> one.code().equals("messages") && one.on() && !one.always()));
        notices.choose(amina.person.token, client, amina.adminToken, "messages", false);
        clock.advance(120); phones.clear();
        send(founder, group, "Quatre");
        clock.advance(9);
        chat.tellPhones();
        assertEquals(List.of(token("b")), phones.to);
        notices.choose(amina.person.token, client, amina.adminToken, "messages", true);
        clock.advance(120); phones.clear();
        assertEquals(0, chat.tellPhones(), "turned on again: nothing old");
    }

    @Test void nothingRingsAtNightAndTheMorningSaysItOnce() {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        phone(amina, "a"); phones.clear();
        UUID group = id(founder, "team", null);
        clock.time.set(Instant.parse("2026-12-04T20:00:00Z")); // 21:00 in Douala
        for (int i = 0; i < 3; i++) send(founder, group, "Ce soir " + i);
        clock.advance(600);
        assertEquals(0, chat.tellPhones());
        clock.time.set(Instant.parse("2026-12-05T05:59:59Z"));
        assertEquals(0, chat.tellPhones());
        clock.time.set(Instant.parse("2026-12-05T06:00:00Z")); // 7:00
        assertEquals(1, chat.tellPhones());
        assertEquals("3 nouveaux messages de l’équipe", phones.sent.getFirst().title());
        assertEquals(1, phones.sent.size());
    }

    @Test void aPushServiceThatIsDownIsTriedAgainAndAPersonWhoLeftIsNotTold() {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE), bruno = member(founder, BRUNO, StaffPost.FINANCES, MEMBRE);
        fresh();
        phone(amina, "a"); phone(bruno, "b"); phones.clear();
        phones.answers.put(token("a"), PushSender.Result.FAILED);
        send(founder, id(founder, "team", null), "Bonjour");
        clock.advance(9);
        team.remove(founder.person.token, client, founder.adminToken, bruno.person.account);
        assertEquals(0, chat.tellPhones());
        phones.answers.clear();
        clock.advance(61);
        assertEquals(1, chat.tellPhones());
        assertEquals(List.of(token("a")), phones.to);
    }

    // ---- What is kept ----

    @Test void messagesAreKeptOneYearEncryptedAndAPersonsMarksGoWithTheAccount() throws IOException {
        Staff founder = staff(signUp(FOUNDER)), amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        fresh();
        phone(amina, "a");
        UUID group = id(founder, "team", null);
        send(founder, group, "Bonjour Amina"); picture(founder, group, UUID.randomUUID(), png(40, 40));
        byte[] cipher = jdbc.queryForObject("SELECT text_cipher FROM team_message WHERE gate_hash=? AND kind='text'", byte[].class, gate);
        assertFalse(new String(cipher, StandardCharsets.UTF_8).contains("Amina"));
        clock.advance(9); chat.tellPhones();
        chat.read(amina.person.token, client, amina.adminToken, group, Long.MAX_VALUE);
        assertEquals(1, rows("team_message_reader")); assertEquals(1, rows("team_message_told"));
        assertEquals(0, chat.sweep(clock.instant().plus(TeamChat.KEPT).minusSeconds(60), 500));
        // A picture whose message was never written, and one just being sent.
        Path lost = folder.resolve(UUID.randomUUID().toString()), fresh = folder.resolve(UUID.randomUUID().toString());
        for (Path file : List.of(lost, fresh)) Files.write(file, new byte[] { 1 });
        for (Path file : files()) Files.setLastModifiedTime(file, FileTime.from(clock.instant().minusSeconds(file.equals(fresh) ? 60 : 7200)));
        chat.sweep(clock.instant(), 500);
        assertFalse(Files.exists(lost)); assertTrue(Files.exists(fresh)); assertEquals(2, files().size());
        assertEquals(2, chat.sweep(clock.instant().plus(TeamChat.KEPT), 500));
        assertEquals(0, rows("team_message")); assertEquals(List.of(fresh), files());
        // The account closed for good: who had read what, and which phone was told, are erased with it.
        send(founder, group, "Un dernier mot");
        chat.read(amina.person.token, client, amina.adminToken, group, Long.MAX_VALUE);
        team.remove(founder.person.token, client, founder.adminToken, amina.person.account);
        assertEquals(2, rows("team_message_reader") + rows("team_message_told"));
        assertNull(emails.deletions().closeOnRequest(amina.person.account, clock.instant()));
        assertEquals(0, rows("team_message_reader") + rows("team_message_told"));
    }

    // ---- Shortcuts ----

    /** The team is kept in memory for fifteen seconds. */
    private void fresh() { clock.advance(16); }
    private TeamChat chatWithoutMemory() { clock.advance(400); return chat; }
    private TeamChat.Home home(Staff who) { return chat.home(who.person.token, client, who.adminToken); }
    private List<String> list(Staff who) {
        var all = home(who).conversations().stream().map(one -> one.kind() + ":" + one.title()).toList();
        var sorted = new ArrayList<>(all.stream().filter(one -> !one.startsWith("direct")).toList());
        sorted.addAll(all.stream().filter(one -> one.startsWith("direct")).sorted().toList());
        return sorted;
    }
    private TeamChat.ConversationView conversation(Staff who, String kind, String title) {
        return home(who).conversations().stream().filter(one -> one.kind().equals(kind) && (title == null || one.title().equals(title))).findFirst().orElseThrow();
    }
    private UUID id(Staff who, String kind, String title) { return conversation(who, kind, title).id(); }
    private int unread(Staff who) {
        int count = chat.unread(who.person.token, client, who.adminToken).count();
        assertEquals(count, home(who).conversations().stream().mapToInt(TeamChat.ConversationView::unread).sum());
        return count;
    }
    private TeamChat.MessagesView read(Staff who, UUID where) { return chat.messages(who.person.token, client, who.adminToken, where, null, null); }
    private TeamChat.MessageView send(Staff who, UUID where, String text) { return send(who, where, UUID.randomUUID(), text); }
    private TeamChat.MessageView send(Staff who, UUID where, UUID key, String text) { return chat.send(who.person.token, client, who.adminToken, where, key, text); }
    private TeamChat.MessageView picture(Staff who, UUID where, UUID key, byte[] content) { return picture(who, where, key, content, "image/png"); }
    private TeamChat.MessageView picture(Staff who, UUID where, UUID key, byte[] content, String type) {
        return chat.sendPicture(who.person.token, client, who.adminToken, where, key, type, content);
    }
    private TeamChat.MessageView remove(Staff who, UUID where, TeamChat.MessageView message) { return chat.remove(who.person.token, client, who.adminToken, where, message.id()); }
    private UUID phone(Staff who, String name) { return notices.register(who.person.token, client, who.adminToken, token(name), IPHONE, false).id(); }
    private int rows(String table) { return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate); }
    private List<Path> files() throws IOException { try (var all = Files.list(folder)) { return all.sorted().toList(); } }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }

    private static byte[] png(int width, int height) { return image(width, height, "png"); }
    private static byte[] jpeg(int width, int height) { return image(width, height, "jpg"); }
    private static byte[] image(int width, int height, String format) {
        var image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        var pen = image.createGraphics();
        pen.setColor(new Color(20, 120, 90)); pen.fillRect(0, 0, width, height);
        pen.setColor(Color.ORANGE); pen.fillOval(width / 4, height / 4, width / 2, height / 2);
        pen.dispose();
        try (var out = new ByteArrayOutputStream()) { ImageIO.write(image, format, out); return out.toByteArray(); }
        catch (IOException impossible) { throw new IllegalStateException(impossible); }
    }
    /** A comment inside the picture, as a phone writes the place where it was taken. */
    private static byte[] withPlace(byte[] jpeg) {
        byte[] place = "GPS-3.8480,11.5021".getBytes(StandardCharsets.US_ASCII);
        var out = new ByteArrayOutputStream();
        out.write(jpeg, 0, 2);
        out.write(0xFF); out.write(0xFE); out.write(0); out.write(place.length + 2); out.writeBytes(place);
        out.write(jpeg, 2, jpeg.length - 2);
        return out.toByteArray();
    }

    private final Map<String, String> tokens = new HashMap<>();
    /** A phone's subscription, as the administration's page writes it; always the same for the same name. */
    private String token(String phone) { return tokens.computeIfAbsent(phone, name -> token("https://web.push.apple.com/QGuQyavXutnMH_" + name, key(), new byte[16])); }
    private static String token(String endpoint, byte[] key, byte[] auth) {
        var e = Base64.getUrlEncoder().withoutPadding();
        return "wp1." + e.encodeToString(endpoint.getBytes(StandardCharsets.UTF_8)) + "." + e.encodeToString(key) + "." + e.encodeToString(auth);
    }
    private static byte[] key() {
        try {
            var generator = KeyPairGenerator.getInstance("EC");
            generator.initialize(new ECGenParameterSpec("secp256r1"));
            var point = ((ECPublicKey) generator.generateKeyPair().getPublic()).getW();
            byte[] raw = new byte[65], x = point.getAffineX().toByteArray(), y = point.getAffineY().toByteArray();
            raw[0] = 4;
            int xl = Math.min(32, x.length), yl = Math.min(32, y.length);
            System.arraycopy(x, x.length - xl, raw, 33 - xl, xl);
            System.arraycopy(y, y.length - yl, raw, 65 - yl, yl);
            return raw;
        } catch (java.security.GeneralSecurityException impossible) { throw new IllegalStateException(impossible); }
    }

    /** Invited by the founder, accepted, second factor active, session open. */
    private Staff member(Staff founder, String email, StaffPost post, StaffPost.Level level) {
        team.invite(founder.person.token, client, founder.adminToken, email, post, level);
        Person person = signUp(email);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(person.token, client, "123456"));
        return staff(person);
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        return new Staff(person, secret, reopen(person, secret));
    }
    private char[] reopen(Person person, byte[] secret) {
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return grant.token(); }
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            buffer = (buffer << 5) | alphabet.indexOf(c); bits += 5;
            if (bits >= 8) { out.write((buffer >> (bits - 8)) & 0xff); bits -= 8; }
        }
        return out.toByteArray();
    }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) { assertAdmin(code, operation, null); }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::get, why).code(), why);
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    /** The phones: what each would have shown, and what its push service answers. */
    private static final class Phones implements PushSender {
        final List<Message> sent = Collections.synchronizedList(new ArrayList<>());
        final Map<String, Result> answers = new HashMap<>();
        final List<String> to = Collections.synchronizedList(new ArrayList<>());
        void clear() { sent.clear(); to.clear(); }
        @Override public Result send(String token, String title, String body) { throw new AssertionError("ORDINARY_SEND"); }
        @Override public Result deliver(String token, Message message) {
            Result answer = answers.getOrDefault(token, Result.SENT);
            if (answer == Result.SENT) { sent.add(message); to.add(token); }
            return answer;
        }
    }
    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(MORNING);
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
