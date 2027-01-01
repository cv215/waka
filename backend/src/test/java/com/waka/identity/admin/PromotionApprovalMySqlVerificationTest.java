package com.waka.identity.admin;

import com.waka.finance.PromotionService;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import java.io.ByteArrayOutputStream;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 16 December 2026, on real MySQL (opt-in): a launch offer created by the marketing waits for a second person
 * (« moi ou le chef des finance ou l'admin adjoint »), and none costs more than 500 000 F. Random keys give each run its
 * own namespace; e-mails are captured in memory, never sent; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class PromotionApprovalMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com", DENIS = "denis.ngono@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private PromotionService offers;
    private byte[] adminEnc, adminMac;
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
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            offers = new PromotionService(sessions, admin, jdbc, team, new PromotionNotices(admin, emails, clock, Runnable::run));
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM promotion WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "promotion", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void anOfferOfTheMarketingWaitsForASecondPersonWhoIsNeverItsAuthor() {
        Staff founder = staff(signUp(FOUNDER));
        Staff marketing = member(founder, PAUL, StaffPost.MARKETING, CHEF), accountant = member(founder, AMINA, StaffPost.FINANCES, MEMBRE);
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF), deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF);
        Staff examiner = member(founder, DENIS, StaffPost.EXAMINATEUR, CHEF);
        mailbox.sent.clear();

        var offer = create(marketing, 100, 500_000);
        assertEquals("pending", offer.state());
        assertEquals("Marketing (responsable)", offer.createdBy());
        assertNull(offer.decidedBy());
        assertFalse(offer.mayDecide(), "its author never decides");
        assertEquals(Set.of(FOUNDER, BRUNO, CARINE), mailbox.recipients(), "told to those who may accept, not to its author");
        assertTrue(mailbox.last().text().contains("100 % de réduction"));
        assertTrue(mailbox.last().text().contains("Marketing (responsable)"));
        assertFalse(mailbox.last().text().contains("@"), "no address of anybody in the e-mail");
        assertEquals(offer.id(), offers.create(marketing.person.token, client, marketing.adminToken, draft(offer.id(), 100, 500_000)).id());
        assertEquals(3, mailbox.sent.size(), "the same request again tells nobody again");

        // Nobody without the right, and not its author, even when he resumes it.
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> decide(marketing, offer.id(), true));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> change(marketing, offer.id(), "resume"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> change(marketing, offer.id(), "pause"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> decide(accountant, offer.id(), true), "a member of finances is not its chief");
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> offers.list(accountant.person.token, client, accountant.adminToken));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> decide(examiner, offer.id(), true));
        assertEquals("pending", state(offer.id()));

        // The chief of finances sees it and accepts it; he creates none.
        var waiting = offers.list(finances.person.token, client, finances.adminToken);
        assertEquals(List.of(offer.id()), waiting.stream().map(PromotionService.PromotionView::id).toList());
        assertTrue(waiting.getFirst().mayDecide());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> create(finances, 10, 1000));
        mailbox.sent.clear();
        var accepted = decide(finances, offer.id(), true);
        assertEquals("active", accepted.state());
        assertEquals("Finances (responsable)", accepted.decidedBy());
        assertEquals(clock.instant(), accepted.decidedAt());
        assertEquals(Set.of(FOUNDER), mailbox.recipients(), "the super administrator hears about it");
        assertEquals("Une offre a été accordée", mailbox.last().subject());
        assertEquals("active", decide(finances, offer.id(), true).state(), "the same answer again changes nothing");
        assertEquals(1, mailbox.sent.size());
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> decide(deputy, offer.id(), false));
        assertEquals(1, audits("PROMOTION_ACCEPTED", finances.person.account, offer.id()));

        // Refused, it is closed for good.
        var second = create(marketing, 20, 50_000);
        assertEquals("refused", decide(deputy, second.id(), false).state());
        for (String action : List.of("resume", "pause", "end")) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> change(marketing, second.id(), action), action);
        }
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> decide(finances, second.id(), true));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> decide(finances, UUID.randomUUID(), true));
    }

    @Test void evenTheDeputyNeedsSomebodyElseAndOnlyTheSuperAdministratorStartsAlone() {
        Staff founder = staff(signUp(FOUNDER));
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), marketing = member(founder, PAUL, StaffPost.MARKETING, MEMBRE);
        mailbox.sent.clear();
        var own = create(founder, 50, 500_000);
        assertEquals("active", own.state());
        assertEquals("Fondateur", own.decidedBy());
        assertTrue(mailbox.sent.isEmpty());

        // The deputy has the offers with his post (K106): his own waits for somebody else.
        var his = create(deputy, 50, 100_000);
        assertEquals("pending", his.state());
        assertFalse(his.mayDecide());
        assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> decide(deputy, his.id(), true));
        assertEquals("active", decide(founder, his.id(), true).state());

        // Withdrawn by its author, too late, or too many at once.
        var withdrawn = create(marketing, 10, 1000);
        assertEquals("ended", change(marketing, withdrawn.id(), "end").state());
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> decide(founder, withdrawn.id(), true));
        for (int i = 0; i < 5; i++) create(marketing, 10, 1000);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> create(marketing, 10, 1000));
        var late = offers.list(founder.person.token, client, founder.adminToken).getFirst();
        assertEquals("pending", late.state(), "those that wait come first");
        jdbc.update("UPDATE promotion SET starts_at=?,ends_at=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant().minusSeconds(60), ZoneOffset.UTC),
                java.time.LocalDateTime.ofInstant(clock.instant().minusSeconds(1), ZoneOffset.UTC), gate, late.id().toString());
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> decide(founder, late.id(), true), "an offer already over cannot start");
        assertEquals("refused", decide(founder, late.id(), false).state());
    }

    /** « 500 000 F »: by the server for everybody, the super administrator included, and by the database behind it. */
    @Test void noOfferCostsMoreThanHalfAMillion() {
        Staff founder = staff(signUp(FOUNDER));
        assertEquals(500_000, create(founder, 100, 500_000).budgetXaf());
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> create(founder, 100, 500_001));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> create(founder, 100, 100_000_000));
        String id = jdbc.queryForObject("SELECT id FROM promotion WHERE gate_hash=?", String.class, gate);
        assertThrows(org.springframework.dao.DataAccessException.class,
                () -> jdbc.update("UPDATE promotion SET budget_xaf=500001 WHERE gate_hash=? AND id=?", gate, id), "not even by hand");
        assertThrows(org.springframework.dao.DataAccessException.class,
                () -> jdbc.update("UPDATE promotion SET state='pending' WHERE gate_hash=? AND id=?", gate, id), "a decided offer does not wait again");
        // An offer created before this rule stays as it was, and can still be ended.
        jdbc.update("UPDATE promotion SET decided_by=NULL,decided_at=NULL,budget_xaf=2000000 WHERE gate_hash=? AND id=?", gate, id);
        assertEquals("ended", change(founder, UUID.fromString(id), "end").state());
    }

    /** The figures changed in the database between the request and the answer: what was asked for is all that can be accepted. */
    @Test void anOfferChangedByHandWhileItWaitsCannotBeAccepted() {
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock);
        Staff founder = staff(signUp(FOUNDER));
        Staff marketing = member(founder, PAUL, StaffPost.MARKETING, MEMBRE), finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF);
        var asked = create(marketing, 10, 1_000);
        String id = asked.id().toString();
        for (String change : List.of("discount_value=100", "budget_xaf=500000", "rides_per_client=10", "max_discount_xaf=50000", "created_by=UUID()")) {
            var before = jdbc.queryForMap("SELECT discount_value,budget_xaf,rides_per_client,max_discount_xaf,created_by FROM promotion WHERE gate_hash=? AND id=?", gate, id);
            assertEquals(1, jdbc.update("UPDATE promotion SET " + change + " WHERE gate_hash=? AND id=?", gate, id), change);
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> decide(finances, asked.id(), true), change);
            assertEquals("pending", state(asked.id()));
            assertEquals(1, jdbc.update("UPDATE promotion SET discount_value=?,budget_xaf=?,rides_per_client=?,max_discount_xaf=?,created_by=? WHERE gate_hash=? AND id=?",
                    before.get("discount_value"), before.get("budget_xaf"), before.get("rides_per_client"), before.get("max_discount_xaf"), before.get("created_by"), gate, id));
        }
        assertEquals("active", decide(finances, asked.id(), true).state(), "as it was asked for, it is accepted");
        var other = create(marketing, 10, 1_000);
        assertEquals(1, jdbc.update("UPDATE promotion SET budget_xaf=400000 WHERE gate_hash=? AND id=?", gate, other.id().toString()));
        assertEquals("refused", decide(finances, other.id(), false).state());
    }

    /**
     * K117 (founder, 31 December 2026: « c'est à activer manuellement dans l'admin »): the offer for those who gave their
     * sponsor's code. None exists before somebody starts it; the marketing's waits like the others; a fixed amount only.
     */
    @Test void theOfferOfTheReferredStartsByHandAndOnlyAsAFixedAmount() {
        Staff founder = staff(signUp(FOUNDER));
        Staff marketing = member(founder, PAUL, StaffPost.MARKETING, CHEF);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM promotion WHERE kind='referred' AND gate_hash=?", Integer.class, gate));
        assertTrue(offers.list(founder.person.token, client, founder.adminToken).isEmpty(), "nothing starts by itself");
        java.util.function.BiFunction<Staff, PromotionService.Draft, PromotionService.PromotionView> start =
                (by, draft) -> offers.create(by.person.token, client, by.adminToken, draft);
        for (var bad : List.of(referred(null, "percent", 50, null), referred("FILLEUL", "amount", 50, null), referred(null, "amount", 50, 1000),
                referred(null, "amount", 49, null), referred(null, "amount", -50, null), referred(null, "amount", 50_001, null),
                referred(null, "amount", 300, null, 1_499))) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> start.apply(founder, bad), bad.toString());
        }
        mailbox.sent.clear();
        var asked = start.apply(marketing, referred(null, "amount", 50, null));
        assertEquals("pending", asked.state());
        assertNull(PromotionService.referred(jdbc, gate, clock.instant()), "an offer that waits is announced to nobody");
        assertTrue(mailbox.last().text().contains("50 F de réduction par course, 5 courses par client"));
        assertTrue(mailbox.last().text().contains("donné le code de leur parrain"), "the second person knows who it is for");
        assertEquals("active", decide(founder, asked.id(), true).state());
        var mine = start.apply(founder, referred(null, "amount", 100, null));
        assertEquals("active", mine.state());
        assertNull(mine.maxUses(), "the administration reads no limit of uses");
        assertEquals(List.of("referred", "referred"), offers.list(founder.person.token, client, founder.adminToken).stream().map(PromotionService.PromotionView::kind).toList());
        assertEquals(new PromotionService.Referred(100, 5, mine.endsAt()), PromotionService.referred(jdbc, gate, clock.instant()), "the largest is announced");
        assertEquals("paused", change(founder, mine.id(), "pause").state());
        assertEquals(50, PromotionService.referred(jdbc, gate, clock.instant()).discountXaf());
        assertEquals("ended", change(founder, asked.id(), "end").state());
        assertNull(PromotionService.referred(jdbc, gate, clock.instant()));
        assertEquals("active", change(founder, mine.id(), "resume").state());
        assertEquals(100, PromotionService.referred(jdbc, gate, clock.instant()).discountXaf());

        assertEquals("active", start.apply(founder, referred(null, "amount", 300, null, 1_500)).state(), "one whole person, no less");
        assertEquals(300, PromotionService.referred(jdbc, gate, clock.instant()).discountXaf());

        // Behind the server, the database: no percentage, and nothing for a server that does not know this offer.
        for (String change : List.of("discount_kind='percent'", "max_uses=NULL", "max_uses=10", "code='FILLEUL'")) {
            assertThrows(org.springframework.dao.DataAccessException.class,
                    () -> jdbc.update("UPDATE promotion SET " + change + " WHERE gate_hash=? AND id=?", gate, mine.id().toString()), change);
        }
    }

    private PromotionService.Draft referred(String code, String discount, int value, Integer uses) { return referred(code, discount, value, uses, 50_000); }

    private PromotionService.Draft referred(String code, String discount, int value, Integer uses, long budget) {
        return new PromotionService.Draft(UUID.randomUUID(), "referred", code, "Offre des filleuls", discount, value, Math.max(value, 50), 5, uses, budget, null,
                clock.instant().plus(Duration.ofDays(90)));
    }

    /** The grants V84 gave to those already in post are the very ones their post gives today. */
    @Test void thePostGivesTheRightAndTakesItBack() {
        Staff founder = staff(signUp(FOUNDER));
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF);
        assertEquals("POST_FINANCES", grants(finances.person.account).get("PROMOTION_APPROVAL"));
        team.changePost(founder.person.token, client, founder.adminToken, finances.person.account, StaffPost.FINANCES, MEMBRE);
        assertFalse(grants(finances.person.account).containsKey("PROMOTION_APPROVAL"));
    }

    // ---- Helpers ----

    /** Invited by the founder, accepted, second factor active, session open. */
    private Staff member(Staff founder, String email, StaffPost post, StaffPost.Level level) {
        team.invite(founder.person.token, client, founder.adminToken, email, post, level);
        Person person = signUp(email);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(person.token, client, "123456"));
        return staff(person);
    }
    private PromotionService.Draft draft(UUID id, int percent, long budget) {
        return new PromotionService.Draft(id, "first_rides", null, "Bienvenue sur Ouimoon", "percent", percent, 1000, 1, null, budget, null,
                clock.instant().plus(Duration.ofDays(30)));
    }
    private PromotionService.PromotionView create(Staff by, int percent, long budget) {
        return offers.create(by.person.token, client, by.adminToken, draft(UUID.randomUUID(), percent, budget));
    }
    private PromotionService.PromotionView decide(Staff by, UUID id, boolean accept) { return offers.decide(by.person.token, client, by.adminToken, id, accept); }
    private PromotionService.PromotionView change(Staff by, UUID id, String action) { return offers.change(by.person.token, client, by.adminToken, id, action); }
    private String state(UUID id) { return jdbc.queryForObject("SELECT state FROM promotion WHERE gate_hash=? AND id=?", String.class, gate, id.toString()); }
    private int audits(String event, UUID actor, UUID object) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? AND object_ref=?", Integer.class, event,
                actor.toString(), object.toString());
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Enrolls the second factor, confirms it, then opens an administrative session, as the administration app does. */
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        return new Staff(person, secret, reopen(person, secret));
    }
    private char[] reopen(Person person, byte[] secret) {
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return grant.token(); }
    }
    /** Active grants of an account: function to reason. */
    private Map<String, String> grants(UUID account) {
        Map<String, String> grants = new TreeMap<>();
        jdbc.query("SELECT admin_function,reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL",
                rs -> { grants.put(rs.getString(1), rs.getString(2)); }, gate, account.toString());
        return grants;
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
    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized Message last() { return sent.getLast(); }
        synchronized Set<String> recipients() { return sent.stream().map(Message::to).collect(java.util.stream.Collectors.toSet()); }
        synchronized char[] code() {
            var matcher = CODE.matcher(last().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
