package com.waka.identity.admin;

import com.waka.finance.LedgerGuard;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralException;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.EnumSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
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
 * K119 on real MySQL (founder, 1 January 2027): the prospector and his code, a break, what a post opens, a sponsor the founder
 * gives. Sealed as on the real server; random keys give each run its own namespace; synthetic people only, no e-mail leaves.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ProspectorsMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private final String client = UUID.randomUUID().toString();
    private final List<EmailSender.Message> sent = new ArrayList<>();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private PersistentProfileService profiles;
    private Commercials commercials;
    private PersistentReferralService referrals;
    private GivenSponsors sponsors;
    private String gate;
    private Staff founder;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[][] keys = new byte[12][32];
        for (byte[] key : keys) random.nextBytes(key);
        clock = new MutableClock();
        var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(keys[0], keys[1], random), clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(30), Duration.ofDays(20)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random), new PasswordHasher(1_000, random), sent::add,
                EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[5], keys[6], "cle-locale", random),
                new AdminPolicy(Duration.ofHours(12), Duration.ofDays(1), 5, Duration.ofMinutes(2), Duration.ofMinutes(5)), clock, FOUNDER);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[7], keys[8], "cle-locale", random), Duration.ofMinutes(10), clock);
        var applications = new PersistentDriverApplicationService(sessions, jdbc, manager, new AdmissionCrypto(keys[9], keys[10], "cle-locale", random),
                Duration.ofMinutes(10), clock, DocumentCatalog.CURRENT);
        team = new AdminTeam(admin, sent::add);
        commercials = new Commercials(sessions, admin, profiles, applications, random);
        referrals = new PersistentReferralService(sessions, jdbc, random, clock);
        sponsors = new GivenSponsors(admin, profiles);
        LedgerGuard.open(jdbc, manager, gate, keys[11], clock);
        founder = staff(person(FOUNDER, "Franck Ngando"));
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        for (String table : List.of("identity_account", "admin_invitation", "admin_grant", "commercial")) {
            for (String ref : jdbc.queryForList("SELECT id FROM " + table + " WHERE gate_hash=?", String.class, gate)) {
                jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
            }
        }
        for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "ride_reservation", "ride_search", "quote", "commercial_link",
                "commercial", "account_welcome", "sponsor_question", "referral_attempt", "referral_link", "referral_code", "driver_application_command",
                "driver_application", "admin_post_setting", "admin_staff_post", "admin_invitation", "admin_trusted_device", "admin_session", "admin_totp",
                "admin_grant", "identity_profile_command", "identity_profile", "identity_email_code", "identity_password_failure",
                "identity_session_recovery", "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    // ---- The prospector ----

    @Test void aProspectorAlreadyHasAnOpenAccountWithAName() {
        int before = sent.size();
        assertAdmin(AdminException.Code.ACCOUNT_REQUIRED, () -> invite(founder, "serge.ndongo@gmail.com", "DOUALA", null));
        Person serge = unconfirmed("serge.ndongo@gmail.com");
        assertAdmin(AdminException.Code.ACCOUNT_NAME_MISSING, () -> invite(founder, "serge.ndongo@gmail.com", "DOUALA", null));
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, serge.account.toString());
        assertAdmin(AdminException.Code.ACCOUNT_REQUIRED, () -> invite(founder, "serge.ndongo@gmail.com", "DOUALA", null), "a suspended account signs nobody up");
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, serge.account.toString());
        name(serge, "Serge Ndongo");
        for (var wrong : List.<Runnable>of(() -> invite(founder, "serge.ndongo@gmail.com", null, null), () -> invite(founder, "serge.ndongo@gmail.com", "PARIS", null),
                () -> invite(founder, "serge.ndongo@gmail.com", "DOUALA", UUID.randomUUID()),
                () -> team.invite(founder.person.token, client, founder.adminToken, "serge.ndongo@gmail.com", StaffPost.PROSPECTEUR, CHEF, "DOUALA", null),
                () -> team.invite(founder.person.token, client, founder.adminToken, "serge.ndongo@gmail.com", StaffPost.DESIGNER, MEMBRE, "DOUALA", null))) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, wrong);
        }
        assertEquals(before, sent.size(), "nothing leaves for somebody refused");
        invite(founder, "serge.ndongo@gmail.com", "DOUALA", null);
        assertTrue(sent.getLast().subject().contains("prospecteur") && !sent.getLast().text().contains("http"));
        assertEquals(0, rows("commercial"), "no code before he accepts");
        assertAdmin(AdminException.Code.EMAIL_NOT_VERIFIED, () -> admin.enroll(serge.token, client), "an address nobody confirmed opens nothing");
        assertEquals(0, rows("commercial"));
    }

    @Test void heHasHisCodeAndHisOwnPageAndNothingElse() {
        Staff serge = prospector("serge.ndongo@gmail.com", "Serge  Ndongo", "DOUALA");
        assertEquals(Set.of(AdminFunction.PROSPECTION), functions(serge));
        var mine = mine(serge);
        assertEquals("Serge Ndongo", mine.name());
        assertEquals("DOUALA", mine.city());
        assertTrue(Commercials.CODE.matcher(mine.code()).matches());
        assertTrue(mine.active() && mine.people().isEmpty() && mine.drivers() == 0 && mine.clients() == 0);

        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> team.team(serge.person.token, client, serge.adminToken));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.month(serge.person.token, client, serge.adminToken, "2027-01"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.drivers(serge.person.token, client, serge.adminToken, commercial(serge)));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> sponsors.give(serge.person.token, client, serge.adminToken, serge.person.account, "AAAAAAAA"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> invite(serge, "rose.nkoulou@gmail.com", "DOUALA", null));
        // His page is nobody else's, not even the founder's: what they see of him is on the prospectors' page.
        Staff carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF);
        for (Staff other : List.of(founder, carine)) assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> mine(other));
        assertAdmin(AdminException.Code.POST_NOT_ALLOWED, () -> admin.grant(founder.person.token, client, founder.adminToken, carine.person.account,
                AdminFunction.PROSPECTION, "NOUVELLE_MISSION"), "never one by one");
        // A right written by hand in the database opens nothing.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'FINANCE',?,?,'POST_PROSPECTEUR')",
                gate, UUID.randomUUID().toString(), serge.person.account.toString(), now(), founder.person.account.toString());
        assertEquals(Set.of(AdminFunction.PROSPECTION), functions(serge));
        assertEquals(1, audits("PROSPECTING_READ", serge), "once a day, not at each look");
    }

    @Test void thePeopleOfHisCodeHaveNoSponsorAndHisOwnSponsorCodeRests() {
        Person serge = person("serge.ndongo@gmail.com", "Serge Ndongo"), paul = person("paul.etoa@gmail.com", "Paul Etoa");
        Person amina = person("amina.nkoulou@yahoo.fr", "Amina Nkoulou"), bruno = person("bruno.mbarga@gmail.com", "Bruno Mbarga");
        String sergesOwn = referrals.mine(serge.token, client).referralCode(), pauls = referrals.mine(paul.token, client).referralCode();
        Person old = person("denis.ngono@gmail.com", "Denis Ngono");
        referrals.attach(old.token, client, sergesOwn);

        invite(founder, "serge.ndongo@gmail.com", "DOUALA", null);
        Staff prospector = staff(serge);
        String code = mine(prospector).code();
        assertTrue(referrals.mine(serge.token, client).replaced());
        assertFalse(referrals.mine(paul.token, client).replaced());
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> referrals.attach(amina.token, client, sergesOwn));
        assertEquals(1, rows("referral_link"), "the one he already had stays his");
        assertReferral(ReferralException.Code.SELF_REFERRAL, () -> commercials.attach(serge.token, client, code, Commercials.Side.CLIENT, true));

        assertTrue(referrals.invitation(amina.token, client).ask());
        assertTrue(commercials.attach(amina.token, client, code, Commercials.Side.CLIENT, true).created());
        assertEquals(new PersistentReferralService.InvitationView(false, false), referrals.invitation(amina.token, client), "never asked for a sponsor");
        assertReferral(ReferralException.Code.REFERRER_ALREADY_SET, () -> referrals.attach(amina.token, client, pauls));
        assertEquals(1, rows("referral_link"), "no sponsor: no bonus is ever paid for her");

        // The other way round: a sponsor given first stays, and the prospector does not count that person.
        referrals.attach(bruno.token, client, pauls);
        assertReferral(ReferralException.Code.REFERRER_ALREADY_SET, () -> commercials.attach(bruno.token, client, code, Commercials.Side.DRIVER, true));
        assertFalse(commercials.welcome(bruno.token, client).codeOpen());
        assertEquals(1, mine(prospector).clients());

        // Out of the post: his sponsor's code works again, his prospecting code counts nobody, and the one he counted stays counted.
        team.remove(founder.person.token, client, founder.adminToken, serge.account);
        Person rose = person("rose.nkoulou@gmail.com", "Rose Nkoulou");
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.look(rose.token, client, code));
        assertTrue(referrals.attach(rose.token, client, sergesOwn).created());
        assertFalse(referrals.mine(serge.token, client).replaced());
        var left = seen(commercialOf(serge));
        assertEquals("LEFT", left.holder());
        assertNull(left.accountId(), "no sheet in the team any more");
        assertTrue(!left.active() && left.allClients() == 1);

        // Named again: the same code, the same people.
        invite(founder, "serge.ndongo@gmail.com", "YAOUNDE", null);
        Staff back = staff(serge);
        assertEquals(code, mine(back).code());
        assertEquals("YAOUNDE", mine(back).city(), "in the town asked for now");
        assertEquals(1, mine(back).clients());
    }

    @Test void heSeesHisOwnPeopleByFirstNameAndInitialAndTheirNumber() {
        Staff serge = prospector("serge.ndongo@gmail.com", "Serge Ndongo", "DOUALA"), rose = prospector("rose.nkoulou@gmail.com", "Rose Nkoulou", "YAOUNDE");
        String code = mine(serge).code();
        Person paul = person("paul.etoa@gmail.com", "Paul Etoa"), amina = person("amina.nkoulou@yahoo.fr", "Amina Nkoulou");
        Person bruno = person("bruno.mbarga@gmail.com", "Bruno Mbarga"), estelle = person("estelle.abena@gmail.com", "Estelle Abena");
        commercials.attach(paul.token, client, code, Commercials.Side.DRIVER, true);
        clock.advance(1); commercials.attach(amina.token, client, code, Commercials.Side.CLIENT, true);
        clock.advance(1); commercials.attach(bruno.token, client, code);
        commercials.attach(estelle.token, client, mine(rose).code(), Commercials.Side.CLIENT, true);

        var mine = mine(serge);
        assertEquals(List.of(new Commercials.MyPerson(null, false, false, "client", "registered", mine.people().getFirst().linkedAt()).toString(), "MyPerson[REDACTED]", "MyPerson[REDACTED]"),
                mine.people().stream().map(Object::toString).toList(), "never a name in a log");
        assertEquals(java.util.Arrays.asList(null, "Amina N.", "Paul E."), mine.people().stream().map(Commercials.MyPerson::name).toList());
        assertEquals(List.of(false, true, true), mine.people().stream().map(Commercials.MyPerson::nameKept).toList(), "told the opposite: counted, not named");
        assertEquals(List.of("client", "client", "driver"), mine.people().stream().map(Commercials.MyPerson::side).toList());
        assertEquals(List.of(1, 2, 1, 2), List.of(mine.drivers(), mine.clients(), mine.monthDrivers(), mine.monthClients()), "counted apart");
        assertEquals(1, mine(rose).people().size(), "and nobody else's people");
        assertEquals("Estelle A.", mine(rose).people().getFirst().name());
        for (var field : Commercials.MyPerson.class.getRecordComponents()) {
            assertFalse(List.of("accountId", "email", "phone", "id").contains(field.getName()), "nothing to find the person elsewhere");
        }

        // A first ride, then a file: a client who becomes a driver changes side, once.
        ride(amina.account, paul.account);
        assertEquals("ridden", one(mine(serge), "Amina N.").step());
        assertEquals(1, mine(serge).clientsRidden());
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at) "
                + "VALUES (?,?,?,'taxi','draft',1,1,'cle-locale',?,?,?)", gate, UUID.randomUUID().toString(), amina.account.toString(), new byte[32], now(), now());
        assertEquals("driver", one(mine(serge), "Amina N.").side());
        assertEquals(List.of(2, 1), List.of(mine(serge).drivers(), mine(serge).clients()));
        // Bruno came from an app of before: a client like another, his first ride counts.
        ride(bruno.account, paul.account);
        assertEquals(1, mine(serge).clientsRidden());

        // A client already served is nobody's new client, whichever app he comes from.
        Person denis = person("denis.ngono@gmail.com", "Denis Ngono");
        ride(denis.account, paul.account);
        assertFalse(commercials.welcome(denis.token, client).clientOpen());
        assertReferral(ReferralException.Code.WINDOW_CLOSED, () -> commercials.attach(denis.token, client, code, Commercials.Side.CLIENT, true));
        assertReferral(ReferralException.Code.WINDOW_CLOSED, () -> commercials.attach(denis.token, client, code));

        // A closed account leaves the number, not the name.
        jdbc.update("UPDATE identity_account SET status='DELETED',deleted_at=?,phone_lookup_mac=NULL,phone_verified_at=NULL,google_lookup_mac=NULL,google_linked_at=NULL,"
                + "email_lookup_mac=NULL,email_cipher=NULL,email_key_id=NULL,email_verified_at=NULL,password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?", now(), gate, paul.account.toString());
        assertEquals(2, mine(serge).drivers());
        assertEquals(List.of(true), mine(serge).people().stream().filter(one -> one.name() == null && one.nameKept()).map(Commercials.MyPerson::closed).toList(), "said to be closed");
        assertEquals(1, mine(serge).people().stream().filter(Commercials.MyPerson::closed).count());

        // The founder sees the same numbers, and who is at work.
        var seen = seen(commercialOf(serge.person));
        assertEquals("WORKING", seen.holder());
        assertEquals(List.of(2, 1), List.of(seen.allRegistered(), seen.allClients()));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> commercials.change(founder.person.token, client, founder.adminToken, seen.id(), false),
                "a prospector is put on a break, like everybody in the team");
    }

    @Test void aCommercialOfBeforeKeepsHisCodeAndHisPeople() {
        UUID emile = former("Emile Mbarga", "KRTWPQ");
        Person paul = person("paul.etoa@gmail.com", "Paul Etoa");
        commercials.attach(paul.token, client, "KRTWPQ", Commercials.Side.DRIVER, true);
        Person account = person("emile.mbarga@gmail.com", "Emile Mbarga"), rose = person("rose.nkoulou@gmail.com", "Rose Nkoulou");
        assertEquals("NONE", seen(emile).holder());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> invite(founder, "emile.mbarga@gmail.com", null, UUID.randomUUID()));
        invite(founder, "emile.mbarga@gmail.com", null, emile);
        assertAdmin(AdminException.Code.PROSPECTOR_CODE_TAKEN, () -> invite(founder, "rose.nkoulou@gmail.com", null, emile), "promised to one person");
        Staff staff = staff(account);
        assertEquals("KRTWPQ", mine(staff).code());
        assertEquals(1, mine(staff).drivers());
        assertEquals("WORKING", seen(emile).holder());
        assertAdmin(AdminException.Code.PROSPECTOR_CODE_TAKEN, () -> invite(founder, "rose.nkoulou@gmail.com", null, emile));

        // A code pointed at somebody else by hand in the database shows them nobody, and counts nobody any more.
        Staff other = prospector("bruno.mbarga@gmail.com", "Bruno Mbarga", "DOUALA");
        jdbc.update("DELETE FROM commercial WHERE gate_hash=? AND account_id=?", gate, other.person.account.toString());
        jdbc.update("UPDATE commercial SET account_id=? WHERE gate_hash=? AND id=?", other.person.account.toString(), gate, emile.toString());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> mine(other));
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.look(rose.token, client, "KRTWPQ"));
    }

    @Test void theShortNameIsAFirstNameAndAnInitial() {
        for (var one : java.util.Map.of("Serge Ndongo", "Serge N.", "Serge  Alain Ndongo", "Serge N.", "NGONO Denis", "Denis N.", "NGONO MBARGA Denis Paul", "Denis N.",
                "NGONO DENIS", "NGONO D.", "Serge", "Serge", "serge ndongo", "serge n.", "Serge NDONGO", "Serge N.", "É. Ndongo", "É. N.", "NDONGO S.", "S. N.").entrySet()) {
            assertEquals(one.getValue(), Prospectors.shortName(one.getKey()), one.getKey());
        }
        // Never an address nor a phone number, even written in the name; a no-break space parts two words like any other.
        for (var one : java.util.Map.of("699123456 Paul", "Paul", "Paul 699123456", "Paul", "paul.etoa@gmail.com Paul Etoa", "Paul E.", "Paul\u00a0Etoa", "Paul E.",
                "\u00a0Serge Ndongo", "Serge N.", "+237 699 12 34 56 Serge", "Serge").entrySet()) {
            assertEquals(one.getValue(), Prospectors.shortName(one.getKey()), one.getKey());
        }
        assertNull(Prospectors.shortName("paul.etoa@gmail.com"));
        assertNull(Prospectors.shortName("699123456"));
    }

    // ---- A break ----

    @Test void aBreakClosesEverythingAtOnceAndComesBackAsItWas() {
        Staff serge = prospector("serge.ndongo@gmail.com", "Serge Ndongo", "DOUALA");
        Staff amina = member("amina.nkoulou@yahoo.fr", StaffPost.SERVICE_CLIENT, MEMBRE);
        UUID aminaId = amina.person.account;
        give(founder, aminaId, AdminFunction.STATISTICS);
        var before = functions(amina);
        assertTrue(before.contains(AdminFunction.STATISTICS));
        String code = mine(serge).code();

        var view = pause(founder, aminaId, true);
        assertNotNull(view.pausedAt());
        assertEquals(before, view.accesses().stream().map(AdminTeam.AccessView::function).collect(java.util.stream.Collectors.toSet()), "what comes back is shown");
        assertEquals(0, active(aminaId));
        assertThrows(AdminException.class, () -> admin.authenticate(amina.person.token, client, amina.adminToken), "the open page is closed too");
        assertAdmin(AdminException.Code.ACCESS_PAUSED, () -> reopen(amina.person, amina.secret));
        assertEquals(view.pausedAt(), pause(founder, aminaId, true).pausedAt(), "the same request again changes nothing");
        assertAdmin(AdminException.Code.MEMBER_PAUSED, () -> give(founder, aminaId, AdminFunction.AUDIT));
        assertAdmin(AdminException.Code.MEMBER_PAUSED, () -> team.changePost(founder.person.token, client, founder.adminToken, aminaId, StaffPost.DESIGNER, MEMBRE));
        assertNull(pause(founder, aminaId, false).pausedAt());
        assertEquals(before, functions(again(amina)));

        // The prospector on a break: nobody is counted meanwhile, and his sponsor's code still rests.
        pause(founder, serge.person.account, true);
        Person rose = person("rose.nkoulou@gmail.com", "Rose Nkoulou");
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.attach(rose.token, client, code, Commercials.Side.CLIENT, true));
        assertEquals("PAUSED", seen(commercialOf(serge.person)).holder());
        assertEquals(serge.person.account, seen(commercialOf(serge.person)).accountId(), "his sheet opens from « Prospecteurs », on a break too");
        Staff chief = member("denise.atangana@gmail.com", StaffPost.FINANCES, CHEF);
        assertTrue(commercials.month(chief.person.token, client, chief.adminToken, "2027-01").commercials().stream().allMatch(c -> c.accountId() == null),
                "the chief of finances reads the counts, never whose account it is");
        assertTrue(referrals.mine(serge.person.token, client).replaced());
        pause(founder, serge.person.account, false);
        assertTrue(commercials.attach(rose.token, client, code, Commercials.Side.CLIENT, true).created());

        // Ended by hand in the database, the break gives nothing back, and the prospector's code stays at rest; a longer list written by hand neither.
        pause(founder, aminaId, true);
        jdbc.update("UPDATE admin_staff_post SET paused_at=NULL,paused_by=NULL,paused_grants=NULL WHERE gate_hash=? AND account_id=?", gate, aminaId.toString());
        assertEquals(0, active(aminaId));
        pause(founder, serge.person.account, true);
        jdbc.update("UPDATE admin_staff_post SET paused_at=NULL,paused_by=NULL,paused_grants=NULL WHERE gate_hash=? AND account_id=?", gate, serge.person.account.toString());
        Person denis = person("denis.ngono@gmail.com", "Denis Ngono");
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.attach(denis.token, client, code, Commercials.Side.CLIENT, true));
        String finance = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code,revoked_at,revoked_by,revoke_reason) "
                + "VALUES (?,?,?,'FINANCE',?,?,'NOUVELLE_MISSION',?,?,'TEAM_PAUSE')", gate, finance, aminaId.toString(), now(), founder.person.account.toString(),
                now(), founder.person.account.toString());
        jdbc.update("UPDATE admin_staff_post SET paused_at=?,paused_by=?,paused_grants=? WHERE gate_hash=? AND account_id=?", now(), founder.person.account.toString(),
                finance, gate, aminaId.toString());
        pause(founder, aminaId, false);
        assertFalse(functions(again(amina)).contains(AdminFunction.FINANCE));
    }

    @Test void whoMayPauseWhomAndTheFoundersBreakIsHisOwn() {
        Staff carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF), paul = member("paul.etoa@gmail.com", StaffPost.SERVICE_CLIENT, CHEF);
        Staff amina = member("amina.nkoulou@yahoo.fr", StaffPost.SERVICE_CLIENT, MEMBRE);
        UUID aminaId = amina.person.account;
        assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> pause(carine, founder.person.account, true));
        assertAdmin(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> pause(carine, carine.person.account, true));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> pause(amina, paul.person.account, true));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> pause(founder, UUID.randomUUID(), true));
        pause(founder, aminaId, true);
        assertFalse(Objects.requireNonNull(member(carine, aminaId)).resumable());
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> pause(carine, aminaId, false));
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> pause(paul, aminaId, false));
        // Nor by the back door: removed and invited again, the break would be over.
        for (Staff other : List.of(carine, paul)) {
            assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> team.remove(other.person.token, client, other.adminToken, aminaId));
        }
        assertNotNull(Objects.requireNonNull(member(founder, aminaId)).pausedAt());
        // Given to somebody else by hand in the database, his break stays his.
        jdbc.update("UPDATE admin_staff_post SET paused_by=? WHERE gate_hash=? AND account_id=?", carine.person.account.toString(), gate, aminaId.toString());
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> pause(carine, aminaId, false));
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> team.remove(carine.person.token, client, carine.adminToken, aminaId));
        pause(founder, aminaId, false);
        pause(paul, aminaId, true);
        assertNull(pause(carine, aminaId, false).pausedAt(), "whom a chief paused, the deputy resumes");
        // Removed while on a break: nothing remains, and coming back later starts afresh.
        pause(founder, aminaId, true);
        team.remove(founder.person.token, client, founder.adminToken, aminaId);
        assertEquals(0, active(aminaId));
        team.invite(founder.person.token, client, founder.adminToken, "amina.nkoulou@yahoo.fr", StaffPost.DESIGNER, MEMBRE);
        assertEquals(StaffPost.DESIGNER.functions(MEMBRE), functions(staff(amina.person)));
    }

    /** What he took back from somebody does not come back by another door held by somebody else; he alone gives it again. */
    @Test void whatTheFounderTookBackNobodyElseGivesAgain() {
        Staff carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF), amina = member("amina.nkoulou@yahoo.fr", StaffPost.MARKETING, MEMBRE);
        UUID aminaId = amina.person.account;
        Set<AdminFunction> whole = StaffPost.MARKETING.functions(MEMBRE), left = Set.of(AdminFunction.STATISTICS);
        assertEquals(whole, functions(amina));
        admin.revoke(founder.person.token, client, founder.adminToken, grantOf(aminaId, "PROMOTIONS"), "FIN_DE_MISSION");
        assertEquals(left, functions(amina));
        // The post she already has changes nothing, whoever asks.
        for (Staff by : List.of(carine, founder)) move(by, aminaId, StaffPost.MARKETING);
        assertEquals(left, functions(again(amina)));
        // Another post and back; then out of the team and invited again.
        move(carine, aminaId, StaffPost.DESIGNER);
        move(carine, aminaId, StaffPost.MARKETING);
        assertEquals(left, functions(again(amina)));
        team.remove(carine.person.token, client, carine.adminToken, aminaId);
        team.invite(carine.person.token, client, carine.adminToken, "amina.nkoulou@yahoo.fr", StaffPost.MARKETING, MEMBRE);
        Staff back = staff(amina.person);
        assertEquals(left, functions(back));
        // What the deputy took back, the deputy gives again; and the founder gives the whole post.
        admin.revoke(carine.person.token, client, carine.adminToken, grantOf(aminaId, "STATISTICS"), "FIN_DE_MISSION");
        move(carine, aminaId, StaffPost.DESIGNER);
        move(carine, aminaId, StaffPost.MARKETING);
        assertEquals(left, functions(again(back)));
        move(founder, aminaId, StaffPost.DESIGNER);
        move(founder, aminaId, StaffPost.MARKETING);
        assertEquals(whole, functions(again(back)));
    }

    /** Naming people in a post the founder widened is not a way for a chief to hand out the money. */
    @Test void whatTheFounderAddedToAPostOnlyPassesThroughWhoeverHoldsIt() {
        Staff paul = member("paul.etoa@gmail.com", StaffPost.SERVICE_CLIENT, CHEF), carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF);
        set(founder, StaffPost.SERVICE_CLIENT, MEMBRE, EnumSet.of(AdminFunction.ASSISTANCE, AdminFunction.FINANCE), true);
        Person amina = person("amina.nkoulou@yahoo.fr", null), bruno = person("bruno.mbarga@gmail.com", null);
        team.invite(paul.person.token, client, paul.adminToken, "amina.nkoulou@yahoo.fr", StaffPost.SERVICE_CLIENT, MEMBRE);
        team.invite(carine.person.token, client, carine.adminToken, "bruno.mbarga@gmail.com", StaffPost.SERVICE_CLIENT, MEMBRE);
        assertEquals(Set.of(AdminFunction.ASSISTANCE), functions(staff(amina)));
        assertEquals(Set.of(AdminFunction.ASSISTANCE, AdminFunction.FINANCE), functions(staff(bruno)));
        give(founder, amina.account, AdminFunction.FINANCE);
    }

    // ---- What a post opens ----

    @Test void theFounderSetsWhatAPostOpensForThoseWhoHaveItAndThoseToCome() {
        Staff paul = member("paul.etoa@gmail.com", StaffPost.MARKETING, MEMBRE), amina = member("amina.nkoulou@yahoo.fr", StaffPost.MARKETING, MEMBRE);
        Set<AdminFunction> start = StaffPost.MARKETING.functions(MEMBRE);
        AdminFunction leaving = start.iterator().next();
        // What the founder took back from Amina by hand stays taken back.
        EnumSet<AdminFunction> wanted = EnumSet.copyOf(start);
        wanted.add(AdminFunction.AUDIT); wanted.add(AdminFunction.PRIVACY);
        give(founder, amina.person.account, AdminFunction.PRIVACY);
        admin.revoke(founder.person.token, client, founder.adminToken, grantOf(amina.person.account, "PRIVACY"), "FIN_DE_MISSION");

        var asked = set(founder, StaffPost.MARKETING, MEMBRE, wanted, false);
        assertFalse(asked.saved());
        assertEquals(List.of(new AdminTeam.PostEffect(AdminFunction.AUDIT, true, 2), new AdminTeam.PostEffect(AdminFunction.PRIVACY, true, 1)), asked.effects());
        assertEquals(start, functions(paul), "asking changes nothing");
        assertEquals(0, rows("admin_post_setting"));

        var saved = set(founder, StaffPost.MARKETING, MEMBRE, wanted, true);
        assertEquals(asked.effects(), saved.effects(), "what was announced is what happened");
        assertEquals(wanted, functions(paul));
        assertFalse(functions(amina).contains(AdminFunction.PRIVACY));
        assertEquals(List.of(), set(founder, StaffPost.MARKETING, MEMBRE, wanted, true).effects(), "the same again changes nothing");
        assertEquals(wanted, functions(member("bruno.mbarga@gmail.com", StaffPost.MARKETING, MEMBRE)), "and for those named afterwards");
        assertEquals(StaffPost.MARKETING.functions(CHEF), functions(member("rose.nkoulou@gmail.com", StaffPost.MARKETING, CHEF)), "the other level is its own");

        // Closed: gone at once from everybody, except what was given to one person alone.
        give(founder, paul.person.account, AdminFunction.ASSISTANCE);
        wanted.remove(leaving);
        set(founder, StaffPost.MARKETING, MEMBRE, wanted, true);
        assertFalse(functions(paul).contains(leaving));
        assertTrue(functions(paul).contains(AdminFunction.ASSISTANCE));
        set(founder, StaffPost.MARKETING, MEMBRE, start, true);
        assertEquals(start, functions(amina), "as at the start");

        // A setting written by hand in the database opens nothing at all, and saving the post again puts everything right.
        jdbc.update("UPDATE admin_post_setting SET added='FINANCE',removed='' WHERE gate_hash=?", gate);
        Person denis = person("denis.ngono@gmail.com", null);
        team.invite(founder.person.token, client, founder.adminToken, "denis.ngono@gmail.com", StaffPost.MARKETING, MEMBRE);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> staff(denis));
        set(founder, StaffPost.MARKETING, MEMBRE, start, true);
        assertEquals(start, functions(staff(denis)));
    }

    @Test void onlyTheFounderSetsAPostAndNeverBeyondWhatAPostMayOpen() {
        Staff carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF);
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> set(carine, StaffPost.MARKETING, MEMBRE, EnumSet.of(AdminFunction.FINANCE), true));
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> set(carine, StaffPost.MARKETING, MEMBRE, EnumSet.of(AdminFunction.FINANCE), false));
        assertNull(team.team(carine.person.token, client, carine.adminToken).posts());
        for (var wrong : List.<Runnable>of(() -> set(founder, StaffPost.MARKETING, MEMBRE, EnumSet.noneOf(AdminFunction.class), true),
                () -> set(founder, StaffPost.SUPPLEANT, CHEF, EnumSet.of(AdminFunction.HABILITATIONS), true),
                () -> set(founder, StaffPost.MARKETING, MEMBRE, EnumSet.of(AdminFunction.PROSPECTION), true),
                () -> set(founder, StaffPost.PROSPECTEUR, MEMBRE, EnumSet.of(AdminFunction.STATISTICS), true),
                () -> set(founder, StaffPost.PROSPECTEUR, CHEF, EnumSet.of(AdminFunction.PROSPECTION), true))) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, wrong);
        }
        assertEquals(0, rows("admin_post_setting"));
        // The deputy's own post, narrowed by the founder: at once, and it does not come back at the next opening.
        EnumSet<AdminFunction> narrowed = EnumSet.copyOf(StaffPost.SUPPLEANT.functions(CHEF));
        narrowed.remove(AdminFunction.FINANCE);
        set(founder, StaffPost.SUPPLEANT, CHEF, narrowed, true);
        assertEquals(narrowed, functions(again(carine)));
        assertEquals(1, audits("ADMIN_POST_SETTING", founder));
    }

    // ---- A sponsor the founder gives ----

    @Test void theFounderAloneGivesASponsorOnceToSomebodyWhoHasNone() {
        Staff serge = prospector("serge.ndongo@gmail.com", "Serge Ndongo", "DOUALA"), carine = member("carine.fouda@gmail.com", StaffPost.SUPPLEANT, CHEF);
        Person paul = person("paul.etoa@gmail.com", "Paul Etoa"), amina = person("amina.nkoulou@yahoo.fr", "Amina Nkoulou");
        String pauls = referrals.mine(paul.token, client).referralCode(), aminas = referrals.mine(amina.token, client).referralCode();
        commercials.attach(amina.token, client, mine(serge).code(), Commercials.Side.CLIENT, true);

        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> sponsors.give(carine.person.token, client, carine.adminToken, amina.account, pauls));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> sponsors.look(carine.person.token, client, carine.adminToken, amina.account, pauls));
        assertAdmin(AdminException.Code.SPONSOR_NOT_POSSIBLE, () -> sponsor(amina, aminas));
        assertAdmin(AdminException.Code.SPONSOR_NOT_FOUND, () -> sponsor(amina, pauls.equals("AAAAAAAA") ? "BBBBBBBB" : "AAAAAAAA"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> sponsor(amina, "' OR 1=1"));
        // Found by name in « Personnes »: the account itself, under the same rules; the deputy still cannot.
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> sponsors.give(carine.person.token, client, carine.adminToken, amina.account, paul.account.toString()));
        assertAdmin(AdminException.Code.SPONSOR_NOT_POSSIBLE, () -> sponsor(amina, amina.account.toString()), "nobody sponsors themselves");
        assertAdmin(AdminException.Code.SPONSOR_NOT_FOUND, () -> sponsor(amina, UUID.randomUUID().toString()));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> sponsor(amina, paul.account.toString().toUpperCase(java.util.Locale.ROOT)));
        assertEquals("Paul Etoa", sponsors.look(founder.person.token, client, founder.adminToken, amina.account, paul.account.toString()).name());
        assertEquals("Paul Etoa", sponsors.look(founder.person.token, client, founder.adminToken, amina.account, pauls).name());
        assertEquals(0, rows("referral_link"), "looking gives nothing");
        assertEquals(paul.account, sponsor(amina, pauls).accountId());
        assertEquals(paul.account, sponsor(amina, paul.account.toString()).accountId(), "twice, by the account this time: the same");
        assertEquals(1, rows("referral_link"));
        assertEquals(1, audits("SPONSOR_GIVEN", founder));
        assertEquals("founder", jdbc.queryForObject("SELECT source FROM referral_link WHERE gate_hash=?", String.class, gate));
        assertAdmin(AdminException.Code.SPONSOR_ALREADY_SET, () -> sponsor(amina, referrals.mine(carine.person.token, client).referralCode()));
        assertAdmin(AdminException.Code.SPONSOR_NOT_POSSIBLE, () -> sponsor(paul, aminas), "nobody sponsors their own sponsor");
        assertEquals(1, mine(serge).clients(), "still counted by the prospector");
        // His account closed, his name is gone; what he brought stays said. Nobody gives a sponsor to a closed account.
        Instant at = clock.instant();
        assertEquals("Serge Ndongo", sponsors.of(amina.account, at).prospector(), "the founder reads the whole name");
        jdbc.update("UPDATE commercial SET name_cipher='' WHERE gate_hash=? AND account_id=?", gate, serge.person.account.toString());
        assertNull(sponsors.of(amina.account, at).prospector());
        assertNotNull(sponsors.of(amina.account, at).prospectedAt());
        assertTrue(sponsors.of(paul.account, at).mayGive());
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?", now().plusDays(30), gate, paul.account.toString());
        assertFalse(sponsors.of(paul.account, at).mayGive());
        jdbc.update("UPDATE identity_account SET status='ACTIVE',deletion_due_at=NULL WHERE gate_hash=? AND id=?", gate, paul.account.toString());

        // During a ride already paid: later. More than twelve months after the first one: no bonus could come, so no sponsor.
        Person rose = person("rose.nkoulou@gmail.com", "Rose Nkoulou");
        UUID ride = ride(rose.account, paul.account);
        jdbc.update("UPDATE ride_reservation SET state='boarded',ended_at=NULL,active_marker=1 WHERE gate_hash=? AND id=?", gate, ride.toString());
        assertAdmin(AdminException.Code.SPONSOR_RIDE_UNDERWAY, () -> sponsor(rose, pauls));
        // Over, but its money still waits for « Es-tu bien arrivé ? »: the new sponsor would be paid for a ride of before.
        jdbc.update("UPDATE ride_reservation SET state='finished',ended_at=?,active_marker=NULL,dispute_until=?,arrival_asked_at=?,arrival_distance_m=900,arrival_held=1 WHERE gate_hash=? AND id=?",
                now(), now().plusHours(4), now(), gate, ride.toString());
        assertAdmin(AdminException.Code.SPONSOR_RIDE_UNDERWAY, () -> sponsor(rose, pauls));
        jdbc.update("UPDATE ride_reservation SET arrival_held=NULL WHERE gate_hash=? AND id=?", gate, ride.toString());
        jdbc.update("UPDATE ride_reservation SET state='finished',ended_at=?,active_marker=NULL WHERE gate_hash=? AND id=?", now().minusMonths(13), gate, ride.toString());
        assertAdmin(AdminException.Code.SPONSOR_TOO_LATE, () -> sponsor(rose, pauls));
        jdbc.update("UPDATE ride_reservation SET ended_at=? WHERE gate_hash=? AND id=?", now().minusMonths(2), gate, ride.toString());
        assertEquals(paul.account, sponsor(rose, pauls).accountId());
    }

    // ---- Back to the version of before, and the return ----

    /** The two files of tools/serveur, run for real: nothing is lost, and whoever cannot come back is told. */
    @Test void goingBackToTheFormerVersionAndReturningLosesNothing() throws Exception {
        try {
            Staff serge = prospector("serge.ndongo@gmail.com", "Serge Ndongo", "DOUALA"), estelle = prospector("estelle.fouda@gmail.com", "Estelle Fouda", "YAOUNDE");
            Staff amina = prospector("amina.nkoulou@yahoo.fr", "Amina Nkoulou", "DOUALA"), denis = prospector("denis.ngono@gmail.com", "Denis Ngono", "DOUALA");
            person("rose.nkoulou@gmail.com", "Rose Nkoulou");
            invite(founder, "rose.nkoulou@gmail.com", "DOUALA", null);
            pause(founder, estelle.person.account, true);
            team.remove(founder.person.token, client, founder.adminToken, denis.person.account);
            var before = kept();
            assertEquals(3, rows("admin_staff_post"));

            sql("retour-avant-prospecteurs.sql");
            sql("retour-avant-prospecteurs.sql");
            assertEquals(0, count("admin_grant WHERE admin_function='PROSPECTION'"), "nothing the former version cannot read, even taken back long ago");
            assertEquals(0, count("admin_staff_post WHERE post='PROSPECTEUR'") + count("admin_invitation WHERE post='PROSPECTEUR'"));
            sql("retour-des-prospecteurs.sql");
            assertEquals(before, kept(), "every line is back as it was");
            assertEquals("WORKING", seen(commercial(serge)).holder());
            assertEquals(1, active(serge.person.account));
            assertNull(pause(founder, estelle.person.account, false).pausedAt(), "the break is still a true one");

            // Meanwhile Amina gets another post and leaves it: her line of before holds no more, and she does not come back by herself.
            sql("retour-avant-prospecteurs.sql");
            team.invite(founder.person.token, client, founder.adminToken, "amina.nkoulou@yahoo.fr", StaffPost.SERVICE_CLIENT, MEMBRE);
            again(amina);
            team.remove(founder.person.token, client, founder.adminToken, amina.person.account);
            sql("retour-des-prospecteurs.sql");
            assertNotNull(member(founder, serge.person.account));
            assertNull(member(founder, amina.person.account));
            assertEquals(0, active(amina.person.account), "no access comes back without the post that gave it");

            // The return forgotten, then somebody named again: going back a second time stops instead of losing one of the two lines.
            sql("retour-avant-prospecteurs.sql");
            invite(founder, "serge.ndongo@gmail.com", null, commercial(serge));
            again(serge);
            var named = kept();
            String stop = assertThrows(org.springframework.dao.DataAccessException.class, () -> sql("retour-avant-prospecteurs.sql")).getMostSpecificCause().getMessage();
            // MySQL under Windows writes the name in small letters.
            assertTrue(stop.toLowerCase(java.util.Locale.ROOT).contains("arret_lancer_d_abord_retour-des-prospecteurs"), stop);
            assertEquals(named, kept(), "stopped before anything moved");
            sql("retour-des-prospecteurs.sql");
            assertEquals(1, active(serge.person.account), "the newer post only, never both accesses");
            assertEquals("WORKING", seen(commercial(serge)).holder());
        } finally {
            jdbc.execute("DROP TABLE IF EXISTS attente_prospecteurs_acces, attente_prospecteurs_postes, attente_prospecteurs_invitations, attente_prospecteurs_tours");
        }
    }
    private List<String> kept() {
        var all = new ArrayList<String>();
        for (String table : List.of("admin_staff_post", "admin_grant", "admin_invitation")) {
            jdbc.query("SELECT * FROM " + table + " WHERE gate_hash=?", row -> {
                var line = new StringBuilder(table);
                for (int i = 1; i <= row.getMetaData().getColumnCount(); i++) line.append('|').append(row.getString(i));
                all.add(line.toString());
            }, gate);
        }
        return all.stream().sorted().toList();
    }
    private int count(String where) { return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM " + where + " AND gate_hash=?", Integer.class, gate)); }
    /** As « mysql < file » does: one connection, and the first error stops everything. */
    private void sql(String file) {
        String text;
        try { text = java.nio.file.Files.readString(java.nio.file.Path.of("..", "tools", "serveur", file)); }
        catch (java.io.IOException missing) { throw new java.io.UncheckedIOException(missing); }
        String statements = text.lines().filter(line -> !line.startsWith("--")).collect(java.util.stream.Collectors.joining("\n"));
        jdbc.execute((org.springframework.jdbc.core.ConnectionCallback<Void>) connection -> {
            try (var statement = connection.createStatement()) {
                for (String one : statements.split(";")) if (!one.isBlank()) statement.execute(one);
            }
            return null;
        });
    }

    // ---- Helpers ----

    private Staff prospector(String email, String name, String city) {
        Person person = person(email, name);
        invite(founder, email, city, null);
        return staff(person);
    }
    private Staff member(String email, StaffPost post, StaffPost.Level level) {
        Person person = person(email, null);
        team.invite(founder.person.token, client, founder.adminToken, email, post, level);
        return staff(person);
    }
    private AdminTeam.InvitationView invite(Staff by, String email, String city, UUID commercial) {
        return team.invite(by.person.token, client, by.adminToken, email, StaffPost.PROSPECTEUR, MEMBRE, city, commercial);
    }
    private AdminTeam.MemberView pause(Staff by, UUID who, boolean paused) { return team.pause(by.person.token, client, by.adminToken, who, paused); }
    private void move(Staff by, UUID who, StaffPost post) { team.changePost(by.person.token, client, by.adminToken, who, post, MEMBRE); }
    private AdminTeam.PostSetting set(Staff by, StaffPost post, StaffPost.Level level, Set<AdminFunction> functions, boolean save) {
        return team.setPost(by.person.token, client, by.adminToken, post, level, functions, save);
    }
    private AdminTeam.MemberView member(Staff by, UUID who) {
        return team.team(by.person.token, client, by.adminToken).members().stream().filter(one -> one.accountId().equals(who)).findFirst().orElse(null);
    }
    private GivenSponsors.Sponsor sponsor(Person referee, String code) { return sponsors.give(founder.person.token, client, founder.adminToken, referee.account, code); }
    private Commercials.MyPeople mine(Staff who) { return commercials.mine(who.person.token, client, who.adminToken); }
    private static Commercials.MyPerson one(Commercials.MyPeople mine, String name) { return mine.people().stream().filter(p -> name.equals(p.name())).findFirst().orElseThrow(); }
    private Commercials.CommercialView seen(UUID commercial) {
        return commercials.month(founder.person.token, client, founder.adminToken, "2027-01").commercials().stream().filter(c -> c.id().equals(commercial)).findFirst().orElseThrow();
    }
    private UUID commercial(Staff who) { return commercialOf(who.person); }
    private UUID commercialOf(Person who) {
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM commercial WHERE gate_hash=? AND account_id=?", String.class, gate, who.account.toString()));
    }
    /** A commercial as the version of before wrote it: a name, a town and a code, without an account. */
    private UUID former(String name, String code) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,created_by,created_at,updated_at) VALUES (?,?,?,?,'DOUALA',?,1,?,?,?)", gate,
                id.toString(), admin.crypto().keyId(), admin.crypto().encrypt(name.getBytes(StandardCharsets.UTF_8), Prospectors.aad(gate, id.toString())), code,
                founder.person.account.toString(), now(), now());
        return id;
    }
    private UUID ride(UUID rider, UUID driver) {
        UUID quote = UUID.randomUUID(), search = UUID.randomUUID(), ride = UUID.randomUUID();
        LocalDateTime at = now().minusMinutes(40);
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,"
                + "band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at) VALUES (?,?,?,?,?,'shared',1,500,'launch-v1','B01',150,150,'cle-locale',?,?,?)",
                gate, quote.toString(), rider.toString(), mac(), mac(), new byte[32], at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,reservation_id,request_mac,created_at,expires_at) "
                + "VALUES (?,?,?,?,'matched',?,?,?,?)", gate, search.toString(), quote.toString(), rider.toString(), ride.toString(), mac(), at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,ended_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                + "VALUES (?,?,?,?,?,'shared',1,150,15,135,'launch-v1','finished',NULL,?,?,'cle-locale',?,?,?)", gate, ride.toString(), search.toString(),
                rider.toString(), driver.toString(), at.plusMinutes(3), now(), mac(), new byte[16], at);
        return ride;
    }
    private static String mac() { return (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", ""); }

    private Person person(String email, String name) {
        Person person;
        UUID signup = emails.startSignup(email, PASSWORD, client);
        var code = java.util.regex.Pattern.compile("(?m)^([0-9]{6})$").matcher(sent.getLast().text());
        assertTrue(code.find());
        try (SessionGrant grant = emails.confirmSignup(signup, code.group(1).toCharArray(), client)) { person = new Person(grant.token().clone(), grant.accountId()); }
        if (name != null) name(person, name);
        return person;
    }
    /** An account opened in the app with an address nobody confirmed yet. */
    private Person unconfirmed(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private void name(Person person, String name) { profiles.patch(person.token, client, UUID.randomUUID(), 1, name); }
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        return new Staff(person, secret, reopen(person, secret));
    }
    private Staff again(Staff who) { return new Staff(who.person, who.secret, reopen(who.person, who.secret)); }
    private char[] reopen(Person person, byte[] secret) {
        clock.advance(31);
        try (var grant = admin.open(person.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) { return grant.token(); }
    }
    private PersistentAdminService.GrantView give(Staff by, UUID to, AdminFunction function) {
        return admin.grant(by.person.token, client, by.adminToken, to, function, "NOUVELLE_MISSION");
    }
    private Set<AdminFunction> functions(Staff who) { return Set.copyOf(admin.authenticate(who.person.token, client, who.adminToken).functions()); }
    private UUID grantOf(UUID account, String function) {
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NULL",
                String.class, gate, account.toString(), function));
    }
    private int active(UUID account) {
        return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL",
                Integer.class, gate, account.toString()));
    }
    private int rows(String table) { return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate)); }
    private int audits(String event, Staff by) {
        return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=?", Integer.class, event, by.person.account.toString()));
    }
    private LocalDateTime now() { return LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC); }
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
    private static void assertAdmin(AdminException.Code code, Runnable operation) { assertAdmin(code, operation, null); }
    private static void assertAdmin(AdminException.Code code, Runnable operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::run, why).code(), why);
    }
    private static void assertReferral(ReferralException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(ReferralException.class, operation::run).code());
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2027-01-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
