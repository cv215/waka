package com.waka.identity.admin;

import com.waka.finance.LedgerGuard;
import com.waka.finance.PromotionService;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.AccountDeletions;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.notifications.PushSender;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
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
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.UUID;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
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
 * K61. Founder, 16 December 2026 (« je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur ce
 * qui concerne leur travail »), on real MySQL (opt-in): who is told about what, at which hour, on which phone, and never
 * somebody else's work. Random keys give each run its own namespace; phones and e-mails are captured in memory, never
 * sent; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class StaffNoticesMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) {
        String id() { return person.account.toString(); }
    }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com", DENIS = "denis.ngono@gmail.com";
    private static final String ESTHER = "esther.biya@gmail.com", HENRI = "henri.owona@gmail.com", IRENE = "irene.manga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1";
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    /** 10:00 and 23:30 in Douala, the same day, and 7:00 the next one. */
    private static final Instant MORNING = Instant.parse("2026-12-04T09:00:00Z"), NIGHT = Instant.parse("2026-12-04T22:30:00Z"), NEXT_DAY = Instant.parse("2026-12-05T06:00:00Z");
    private final String client = UUID.randomUUID().toString();
    private final AtomicBoolean stopped = new AtomicBoolean();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AdminTeam team;
    private PromotionService offers;
    private Phones phones;
    private StaffNotices notices;
    private ProfileCrypto vault;
    private byte[] adminEnc, adminMac, noticeMac;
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
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32], pushEnc = new byte[32], pushMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32]; noticeMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, pushEnc, pushMac, adminEnc, adminMac, noticeMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox(); phones = new Phones();
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random), new PasswordHasher(1_000, random), mailbox,
                EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        offers = new PromotionService(sessions, admin, jdbc, team, new PromotionNotices(admin, emails, clock, Runnable::run));
        vault = new ProfileCrypto(pushEnc, pushMac, "cle-locale", random);
        notices = server();
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
        for (String table : List.of("admin_invitation", "admin_grant", "promotion", "staff_push_device")) refs.addAll(jdbc.queryForList("SELECT id FROM " + table + " WHERE gate_hash=?", String.class, gate));
        for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
        for (String table : List.of("platform_setting_change", "platform_setting", "car_paper_reminder", "maps_allowance", "staff_notice_recipient", "staff_notice", "staff_notice_mute", "staff_push_device", "money_seal", "ledger_alarm", "ledger_checkpoint",
                "ledger_late_seal", "monthly_offer_run", "promotion", "provider_gap", "provider_rates_notice", "support_mail_thread", "privacy_request", "payment", "withdrawal", "refund_request", "lost_item_return", "incident_message", "incident",
                "voyage_reservation", "voyage_live", "voyage_stop", "voyage", "driver_piece_review", "vehicle_photo", "driver_document", "vehicle_condition", "identity_video",
                "driver_withdrawal", "driver_application", "account_deletion", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session", "identity_account", "identity_google_token_use",
                "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    /** The list shown to the founder before the work started, post by post. */
    @Test void eachMemberIsToldAboutTheWorkOfHisPostAndNothingElse() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE), chief = member(founder, HENRI, StaffPost.EXAMINATEUR, CHEF);
        Staff assistance = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE), finances = member(founder, BRUNO, StaffPost.FINANCES, MEMBRE);
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), marketing = member(founder, DENIS, StaffPost.MARKETING, MEMBRE);
        Staff people = member(founder, ESTHER, StaffPost.RH, MEMBRE);
        notices.run(now());
        // The invited people who arrived: told to those who see their post on the « Équipe » page, never to the person.
        assertEquals(7, told(founder).get("TEAM_JOINED"));
        assertEquals(6, told(deputy).get("TEAM_JOINED"));
        assertEquals(6, told(people).get("TEAM_JOINED"));
        for (Staff other : List.of(examiner, assistance, finances, marketing)) assertEquals(Map.of(), told(other));

        Everything all = everything();
        var offer = offer(marketing);
        stopped.set(true);
        notices.run(now());
        clock.advance(StaffNotices.SETTLED.toSeconds());
        notices.run(now());

        var files = Set.of("DRIVER_FILE", "DRIVER_PIECE", "IDENTITY_VIDEO", "VEHICLE_CONDITION", "CAR_PAPER_EXPIRED");
        var help = Set.of("DANGER", "RETURN_WAITING", "REPORT", "PAYMENT_DISPUTE", "VOYAGE_BLOCKED", "VOYAGE_SEAT");
        var money = Set.of("PAYMENT_CASE", "REFUND", "PROVIDER_GAP", "WITHDRAWALS_STOPPED");
        assertEquals(files, told(examiner).keySet(), "a removal is decided above him");
        assertEquals(with(files, "DRIVER_REMOVAL"), withoutArrivals(chief));
        assertEquals(help, told(assistance).keySet());
        assertEquals(money, told(finances).keySet(), "an offer is accepted by his chief only");
        assertEquals(Set.of(), told(marketing).keySet(), "his own offer waits for somebody else");
        assertEquals(Set.of("TEAM_JOINED"), told(people).keySet());
        var everything = new TreeSet<String>(files);
        everything.addAll(help);
        everything.addAll(money);
        everything.addAll(Set.of("DRIVER_REMOVAL", "SUPPORT_MAIL", "OFFER_WAITING", "PRIVACY_REQUEST", "TEAM_JOINED", "PROVIDER_RATES"));
        assertEquals(everything, told(founder).keySet(), "the founder hears about everything");
        assertEquals(1, told(founder).get("DRIVER_FILE"));
        assertEquals(3, told(founder).get("REPORT"), "a behaviour, a lost item, and a danger the person contests");
        assertEquals(1, told(founder).get("RETURN_WAITING"), "K116: the driver has not answered for fifteen minutes");
        assertEquals(3, told(founder).get("PAYMENT_CASE"), "to check, a payment and a withdrawal without an answer for an hour");
        assertEquals(everything, told(deputy).keySet(), "K106: the deputy hears about everything too, the money and the box included");

        // The same round again, or one by a second server: nothing is told twice.
        long lines = count("staff_notice");
        assertEquals(new StaffNotices.Round(0, 0, 0, 0, null), server().run(now()));
        assertEquals(lines, count("staff_notice"));

        // The box opened to somebody of the assistance, and the answer to the offer told to its author.
        jdbc.update("INSERT INTO support_mail_thread (gate_hash,id,reference,correspondent_mac,correspondent_cipher,subject_cipher,key_id,created_at,last_message_at,"
                + "last_direction,message_count,sender_verified) VALUES (?,?,'ABCDEFGH',?,?,?,'cle',?,?,'in',1,1)", gate, UUID.randomUUID().toString(), "a".repeat(64), new byte[8], new byte[8], at(), at());
        admin.grant(founder.person.token, client, founder.adminToken, assistance.person.account, AdminFunction.SUPPORT_MAIL, "NOUVELLE_MISSION");
        offers.decide(founder.person.token, client, founder.adminToken, offer.id(), false);
        clock.advance(120);
        notices.run(now());
        assertEquals(2, told(assistance).get("SUPPORT_MAIL"), "the new one, and the one that already waited before the box was opened");
        assertEquals(Map.of("OFFER_REFUSED", 1), told(marketing));
        assertFalse(told(founder).containsKey("OFFER_REFUSED"), "he refused it himself");
        assertTrue(listed(founder).stream().filter(notice -> notice.kind().equals("OFFER_WAITING")).allMatch(StaffNotices.Notice::done));
        assertNotNull(all);
    }

    /** K99 (founder, 26 December 2026: « Rappel au chauffeur et à l'équipe »): from midnight in Douala until the new one is sent. */
    @Test void anExpiredCarPaperIsToldToTheExaminersUntilANewOneIsSent() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE), finances = member(founder, BRUNO, StaffPost.FINANCES, MEMBRE);
        UUID driver = signUp(IRENE).account;
        UUID file = file(driver, "approved");
        String paper = expiredPaper(driver, now());
        notices.run(now());
        assertFalse(told(examiner).containsKey("CAR_PAPER_EXPIRED"), "valid until the end of the day");
        jdbc.update("UPDATE driver_document SET valid_until=DATE_SUB(valid_until,INTERVAL 1 DAY) WHERE gate_hash=? AND id=?", gate, paper);
        clock.advance(120);
        notices.run(now());
        assertEquals(1, told(examiner).get("CAR_PAPER_EXPIRED"));
        assertEquals(1, told(founder).get("CAR_PAPER_EXPIRED"));
        assertFalse(told(finances).containsKey("CAR_PAPER_EXPIRED"));
        var line = listed(examiner).stream().filter(notice -> notice.kind().equals("CAR_PAPER_EXPIRED")).findFirst().orElseThrow();
        assertEquals("applications", line.section());
        assertFalse(line.urgent());
        jdbc.update("UPDATE driver_document SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND id=?", at(), gate, paper);
        clock.advance(120);
        notices.run(now());
        assertTrue(listed(examiner).stream().filter(notice -> notice.kind().equals("CAR_PAPER_EXPIRED")).allMatch(StaffNotices.Notice::done), "renewed");
        // Withdrawn from the drivers: nothing to renew any more.
        jdbc.update("UPDATE driver_document SET current_marker=1,superseded_at=NULL WHERE gate_hash=? AND id=?", gate, paper);
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL WHERE gate_hash=? AND id=?", gate, file.toString());
        clock.advance(120);
        notices.run(now());
        assertTrue(listed(examiner).stream().filter(notice -> notice.kind().equals("CAR_PAPER_EXPIRED")).allMatch(StaffNotices.Notice::done));
    }

    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): a maps allowance is told to the founder alone, at 80 % and when
     * spent; the count written never goes down, survives a restart, and the notices end the next day.
     */
    @Test void theMapsAllowanceIsToldToTheFounderAloneAtEightyPercentThenSpent() {
        Staff founder = staff(signUp(FOUNDER));
        Staff marketing = member(founder, DENIS, StaffPost.MARKETING, MEMBRE);
        var calls = new MapsCalls(jdbc, gate, clock);
        var service = com.waka.geo.MapsUsage.Service.MAPBOX_ROUTES;
        java.time.LocalDate today = java.time.LocalDate.ofInstant(now(), ZoneOffset.UTC);
        calls.spent(service, today, 79, 100);
        notices.run(now());
        assertFalse(told(founder).containsKey("MAPS_NEAR"), "79 %: nothing yet");
        calls.spent(service, today, 80, 100);
        notices.run(now());
        assertEquals(1, told(founder).get("MAPS_NEAR"));
        assertEquals(Map.of(), withoutTeam(told(marketing)), "his post sees the statistics; what more calls cost is the founder's decision");
        calls.spent(service, today, 50, 100);
        assertEquals(80, calls.usedToday(service, today), "never lower: a restart starts again from the highest count");
        assertEquals(0, calls.usedToday(com.waka.geo.MapsUsage.Service.GOOGLE_ROUTES, today), "each service its own allowance");
        calls.spent(service, today, 100, 100);
        notices.run(now());
        assertEquals(1, told(founder).get("MAPS_SPENT"));
        assertTrue(listed(founder).stream().filter(notice -> notice.kind().equals("MAPS_NEAR")).allMatch(StaffNotices.Notice::done));
        assertEquals(Map.of(), withoutTeam(told(marketing)));
        clock.advance(24 * 3600);
        notices.run(now());
        assertEquals(0, count("staff_notice WHERE kind LIKE 'MAPS!_%' ESCAPE '!' AND open_marker=1"), "a new day, a new allowance");
        assertEquals(0, calls.usedToday(service, java.time.LocalDate.ofInstant(now(), ZoneOffset.UTC)));
    }

    /** K88 (founder, 22 December 2026): the budget of the month's offers waits for who may decide it, the founder and since K106 his deputy, and is no other offer. */
    @Test void theBudgetOfTheMonthWaitsForTheFounderAndHisDeputyOnly() {
        Staff founder = staff(signUp(FOUNDER));
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF);
        Staff marketing = member(founder, DENIS, StaffPost.MARKETING, CHEF);
        String month = month(1).toString();
        notices.run(now());
        for (Staff decides : List.of(founder, deputy)) assertEquals(Map.of("MONTHLY_OFFER_WAITING", 1), withoutTeam(told(decides)));
        for (Staff other : List.of(finances, marketing)) assertEquals(Map.of(), withoutTeam(told(other)));
        jdbc.update("UPDATE promotion SET state='active',decided_by=?,decided_at=?,updated_at=? WHERE gate_hash=? AND id=?", founder.person.account.toString(),
                at(), at(), gate, month);
        clock.advance(120);
        notices.run(now());
        // Handled for both, and nothing more to read: it is not announced again as an accepted offer.
        for (Staff decides : List.of(founder, deputy)) {
            assertEquals(Map.of("MONTHLY_OFFER_WAITING", 1), withoutTeam(told(decides)));
            assertTrue(listed(decides).stream().filter(notice -> notice.kind().equals("MONTHLY_OFFER_WAITING")).allMatch(StaffNotices.Notice::done));
        }
        for (Staff other : List.of(finances, marketing)) assertEquals(Map.of(), withoutTeam(told(other)), "nor told that it was accepted");
    }

    /** « Jamais son propre dossier, sa propre course, son propre argent »; the founder alone is told of his own file and examines it (K105). */
    @Test void nobodyIsToldAboutWhatConcernsHimself() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, CHEF), assistance = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF);
        UUID paul = examiner.person.account, amina = assistance.person.account, bruno = finances.person.account, boss = founder.person.account;
        UUID driver = signUp(IRENE).account;
        UUID hisFile = file(paul, "submitted"), bossFile = file(boss, "submitted"), otherFile = file(signUp(CARINE).account, "submitted");
        UUID seat = seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), amina, "confirmed");
        UUID danger = incident(seat, amina, driver, "safety", "open");
        UUID otherSeat = seat(voyage(amina, now().plus(Duration.ofDays(2)), 0), driver, "confirmed");
        UUID asDriver = incident(otherSeat, driver, amina, "behaviour", "open");
        payment(bruno, "review", 5);
        UUID removal = removal(driver, paul);
        notices.run(now());
        assertFalse(told(examiner).containsKey("DRIVER_REMOVAL"), "he asked for it");
        assertEquals(Map.of("DRIVER_FILE", 1), withoutTeam(told(examiner)), "somebody else's file: neither his own nor the founder's");
        assertEquals(Map.of(), told(assistance), "neither as a client nor as a driver");
        assertEquals(Map.of(), withoutTeam(told(finances)), "not his own payment");
        assertEquals(3, told(founder).get("DRIVER_FILE"), "the founder examines his own file too");
        assertEquals(1, told(founder).get("DANGER"));
        assertEquals(1, told(founder).get("PAYMENT_CASE"));
        assertEquals(Set.of(hisFile.toString(), bossFile.toString(), otherFile.toString(), danger.toString(), asDriver.toString(), removal.toString()),
                new TreeSet<>(jdbc.queryForList("SELECT subject_ref FROM staff_notice WHERE gate_hash=? AND kind IN ('DRIVER_FILE','DANGER','REPORT','DRIVER_REMOVAL')", String.class, gate)));
        // The author of an offer is never asked to accept it, even with the right to accept the others'.
        admin.grant(founder.person.token, client, founder.adminToken, bruno, AdminFunction.PROMOTIONS, "NOUVELLE_MISSION");
        offer(finances);
        notices.run(now());
        assertFalse(told(finances).containsKey("OFFER_WAITING"));
        assertTrue(told(founder).containsKey("OFFER_WAITING"));
    }

    @Test void handledItIsDoneAndWaitingAgainItIsToldAgain() {
        Staff founder = staff(signUp(FOUNDER));
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        UUID seat = seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed");
        UUID report = incident(seat, passenger, driver, "behaviour", "open");
        assertEquals(new StaffNotices.Round(1, 0, 0, 0, null), notices.run(now()));
        assertEquals(new StaffNotices.Unread(1, false), unread(founder));
        var first = listed(founder).getFirst();
        assertEquals("Nouveau signalement à traiter", first.text());
        assertEquals("assistance", first.section());
        assertFalse(first.read());
        assertFalse(first.done());
        // Seen: the number goes, the line stays.
        notices.read(founder.person.token, client, founder.adminToken, page(founder).asOf());
        assertEquals(new StaffNotices.Unread(0, false), unread(founder));
        assertTrue(listed(founder).getFirst().read());
        // Told after the list was given: still unread.
        Instant asOf = page(founder).asOf();
        clock.advance(60);
        incident(seat(voyage(driver, now().plus(Duration.ofDays(3)), 0), passenger, "confirmed"), passenger, driver, "other", "open");
        notices.run(now());
        notices.read(founder.person.token, client, founder.adminToken, asOf);
        assertEquals(1, unread(founder).count());

        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=? AND id=?", gate, report.toString());
        clock.advance(60);
        assertEquals(1, notices.run(now()).ended());
        assertEquals(1, listed(founder).stream().filter(StaffNotices.Notice::done).count());
        jdbc.update("UPDATE incident SET state='contested' WHERE gate_hash=? AND id=?", gate, report.toString());
        clock.advance(60);
        assertEquals(1, notices.run(now()).created(), "contested, it waits again");
        assertEquals(3, listed(founder).size());
        assertEquals(2, unread(founder).count());

        // Handled for a month, it goes; what still waits stays (the two reports, and by then their two seats to settle).
        notices.run(now().plus(StaffNotices.KEPT).plus(Duration.ofHours(2)));
        assertEquals(4, count("staff_notice"));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM staff_notice WHERE gate_hash=? AND ended_at IS NOT NULL", Integer.class, gate));
    }

    /** Second review of 31 December 2026: words written after the answer to a danger wait again, without the alarm of a new one. */
    @Test void whatFollowsTheAnswerToADangerIsOrdinaryWork() {
        Staff founder = staff(signUp(FOUNDER));
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        UUID danger = incident(seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        said(danger, passenger, "client", "report", 1);
        said(danger, passenger, "client", "reply", 2);
        notices.run(now());
        assertEquals(Set.of("DANGER"), withoutArrivals(founder), "nobody answered yet: a danger");
        said(danger, UUID.randomUUID(), "assistance", "decision", 3);
        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=? AND id=?", gate, danger.toString());
        clock.advance(60);
        assertEquals(1, notices.run(now()).ended());
        said(danger, passenger, "client", "reply", 4);
        jdbc.update("UPDATE incident SET state='open' WHERE gate_hash=? AND id=?", gate, danger.toString());
        clock.advance(60);
        notices.run(now());
        assertEquals(Map.of("DANGER", 1, "REPORT", 1), withoutTeam(told(founder)));
        // Help asked again (« Urgence ») is a danger again, whatever was answered before.
        said(danger, passenger, "client", "contest", 5);
        clock.advance(60);
        notices.run(now());
        assertEquals(Map.of("DANGER", 2, "REPORT", 1), withoutTeam(told(founder)));
    }
    private void said(UUID incident, UUID author, String role, String kind, int position) {
        UUID id = UUID.randomUUID();
        boolean decision = kind.equals("decision");
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,text_cipher,request_mac,payload_mac,created_at,position) "
                + "VALUES (?,?,?,?,?,?,?,?,'cle-locale',?,?,?,?,?)", gate, id.toString(), incident.toString(), author.toString(), role, kind, decision ? "no_action" : null,
                decision ? "NOTHING_FOUND" : null, decision ? null : new byte[40], mac(id), "e".repeat(64), at(), position);
    }

    /** « de 7 h à 21 h », « regroupé en une seule le matin », and not one each time something arrives. */
    @Test void ordinaryWorkIsSilentGroupedAndNeverAtNight() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE);
        notices.run(now());
        phone(examiner, "a");
        phones.sent.clear();
        file(signUp(IRENE).account, "submitted");
        assertEquals(1, notices.run(now()).sent());
        var alone = phones.sent.getFirst();
        assertEquals("Nouveau dossier de chauffeur à examiner", alone.title());
        assertEquals(StaffNotices.ORDINARY, alone.kind());
        assertEquals(Map.of("about", "work", "section", "applications"), alone.data());
        assertFalse(alone.urgent());
        assertEquals(11 * 3600 - 60, alone.ttlSeconds(), 60 * 10, "dropped by the push service at 21:00 at the latest");

        // Ten minutes between two, and the next one says everything that still waits.
        UUID second = signUp(HENRI).account;
        file(second, "submitted");
        notices.run(now().plus(Duration.ofMinutes(5)));
        video(signUp(ESTHER).account);
        notices.run(now().plus(Duration.ofMinutes(9)));
        assertEquals(1, phones.sent.size());
        notices.run(now().plus(Duration.ofMinutes(11)));
        assertEquals(2, phones.sent.size());
        assertEquals("3 nouveautés dans ton travail", phones.sent.getLast().title());
        assertEquals("2 dossiers de chauffeur, 1 vidéo d’identité.", phones.sent.getLast().body());
        assertEquals(List.of(), jdbc.queryForList("SELECT push_state FROM staff_notice_recipient WHERE gate_hash=? AND push_state IN ('due','sending')", String.class, gate));

        // At night: kept in the list, and one notification at 7:00.
        phones.sent.clear();
        for (String mail : List.of(AMINA, BRUNO, CARINE)) condition(signUp(mail).account);
        assertEquals(3, notices.run(NIGHT).created());
        for (Instant hour : List.of(NIGHT.plus(Duration.ofHours(3)), NEXT_DAY.minusSeconds(1))) notices.run(hour);
        assertEquals(List.of(), phones.sent, "nothing between 21:00 and 7:00");
        notices.run(NEXT_DAY);
        notices.run(NEXT_DAY.plusSeconds(30));
        assertEquals(1, phones.sent.size());
        assertEquals("6 nouveautés dans ton travail", phones.sent.getFirst().title());
        assertEquals(14 * 3600, phones.sent.getFirst().ttlSeconds());

        // Read in the administration, or handled by somebody else during the night: the phone stays quiet.
        phones.sent.clear();
        UUID late = file(signUp(DENIS).account, "submitted");
        notices.run(NIGHT.plus(Duration.ofDays(1)));
        jdbc.update("UPDATE driver_application SET state='correction_requested' WHERE gate_hash=? AND id=?", gate, late.toString());
        notices.run(NEXT_DAY.plus(Duration.ofDays(1)));
        assertEquals(List.of(), phones.sent);
    }

    /** « Urgences jour et nuit », « Son pour les urgences », and nobody can turn them off. */
    @Test void aDangerOrStoppedWithdrawalsArriveAtAnyHour() {
        Staff founder = staff(signUp(FOUNDER));
        Staff assistance = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE), finances = member(founder, BRUNO, StaffPost.FINANCES, MEMBRE);
        notices.run(now());
        phone(founder, "a"); phone(assistance, "b"); phone(finances, "c");
        phones.sent.clear();
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        incident(seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        notices.run(NIGHT);
        assertEquals(2, phones.sent.size(), "the founder and the assistance");
        for (var message : phones.sent) {
            assertEquals("Danger signalé", message.title());
            assertEquals(StaffNotices.URGENT, message.kind());
            assertEquals("assistance", message.data().get("section"));
            assertTrue(message.urgent());
        }
        notices.run(NIGHT.plusSeconds(30));
        assertEquals(2, phones.sent.size(), "once, not again and again");

        // The withdrawals: a passing doubt, which the control clears after two minutes and its next round, wakes nobody up.
        phones.sent.clear();
        stopped.set(true);
        for (int after = 60; after <= 210; after += 30) notices.run(NIGHT.plusSeconds(after));
        stopped.set(false);
        notices.run(NIGHT.plusSeconds(240));
        stopped.set(true);
        notices.run(NIGHT.plusSeconds(270));
        notices.run(NIGHT.plusSeconds(420));
        assertEquals(List.of(), phones.sent);
        notices.run(NIGHT.plusSeconds(450));
        assertEquals(Set.of("Retraits d’argent arrêtés"), titles());
        assertEquals(2, phones.sent.size(), "the founder and the finances, not the assistance");
        assertTrue(phones.sent.stream().allMatch(message -> message.kind().equals(StaffNotices.URGENT) && "finance".equals(message.data().get("section"))));
        assertTrue(unread(finances).urgent());
        stopped.set(false);
        assertEquals(1, notices.run(NIGHT.plusSeconds(480)).ended());

        for (String always : List.of("danger", "withdrawals")) assertAdmin(AdminException.Code.INVALID_REQUEST, () -> choose(founder, always, false), always);
        // Not even by hand in the database.
        jdbc.update("INSERT INTO staff_notice_mute (gate_hash,account_id,subject,muted_at) VALUES (?,?,'danger',?)", gate, founder.id(), at());
        phones.sent.clear();
        incident(seat(voyage(driver, now().plus(Duration.ofDays(4)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        notices.run(NIGHT.plus(Duration.ofHours(1)));
        assertEquals(2, phones.sent.size());
        assertTrue(settings(founder).subjects().stream().filter(subject -> subject.always()).allMatch(StaffNotices.SubjectView::on));
    }

    /** « Tout, réglable »: each one turns off what they no longer want, for themselves only. */
    @Test void aSubjectTurnedOffIsToldNoMoreToThatPersonOnly() {
        clock.time.set(NEXT_DAY.minus(Duration.ofMinutes(25))); // 6:35 in Douala
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE);
        notices.run(now());
        phone(founder, "a"); phone(examiner, "b");
        phones.sent.clear();
        assertEquals(20, settings(founder).subjects().size(), "the clients without an answer since 1 January 2027, the messages of the team since 31 December 2026, the maps allowance since 19 December 2026, the accesses, the settings and the payment fees since the 30th");
        assertEquals(List.of("files", "pieces", "messages"), settings(examiner).subjects().stream().map(StaffNotices.SubjectView::code).toList());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> choose(examiner, "refunds", false), "not his work");
        for (String wrong : new String[] { "argent", "FILES", "", "files;" }) assertAdmin(AdminException.Code.INVALID_REQUEST, () -> choose(examiner, wrong, false), wrong);
        file(signUp(IRENE).account, "submitted");
        notices.run(now());
        assertFalse(choose(founder, "files", false).subjects().stream().filter(subject -> subject.code().equals("files")).findFirst().orElseThrow().on());
        file(signUp(HENRI).account, "submitted");
        assertTrue(now().isBefore(NEXT_DAY));
        clock.time.set(NEXT_DAY);
        notices.run(now());
        assertEquals(1, phones.sent.size(), "the examiner only: what waited for the founder's morning went with his choice");
        assertEquals("2 dossiers de chauffeur à examiner", phones.sent.getFirst().title());
        assertEquals(Map.of("DRIVER_FILE", 1), withoutTeam(told(founder)), "the first one stays in his list");
        assertEquals(1, unread(founder).count(), "the arrival of the examiner");
        choose(founder, "files", true);
        file(signUp(ESTHER).account, "submitted");
        clock.advance(60);
        notices.run(now());
        assertEquals(2, told(founder).get("DRIVER_FILE"));
    }

    /** Protocol, points 2, 5, 7 and 11: somebody else's phone, an address chosen by somebody, repetitions. */
    @Test void aPhoneBelongsToThePersonWhoTurnedItOn() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE);
        var registered = notices.register(founder.person.token, client, founder.adminToken, token("a"), IPHONE, true);
        assertEquals(Boolean.TRUE, registered.reached());
        assertEquals("Notifications activées", phones.sent.getLast().title());
        assertEquals("Safari · iPhone", settings(founder).devices().getFirst().label());
        assertEquals(1, audits("STAFF_NOTICE_DEVICE_ADDED", founder.person.account));
        assertNull(notices.register(founder.person.token, client, founder.adminToken, token("a"), IPHONE, false).reached());
        assertEquals(1, settings(founder).devices().size(), "the same phone is one phone");
        assertEquals(1, audits("STAFF_NOTICE_DEVICE_ADDED", founder.person.account));

        UUID his = registered.id();
        assertEquals(List.of(), settings(examiner).devices());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> { notices.forget(examiner.person.token, client, examiner.adminToken, his); return null; });
        assertEquals(1, settings(founder).devices().size());

        // Never an address outside the known push services: the server calls nobody else.
        for (String hostile : new String[] { "https://ouimoon.com/api", "https://169.254.169.254/latest/meta-data", "http://web.push.apple.com/x", "https://127.0.0.1/x" }) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> notices.register(founder.person.token, client, founder.adminToken, token(hostile, key(), new byte[16]), IPHONE, true), hostile);
        }
        for (String wrong : new String[] { "", "wp1.", "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001", "x".repeat(5000) }) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> notices.register(founder.person.token, client, founder.adminToken, wrong, IPHONE, false));
        }
        // Kept encrypted: nothing of the address can be read in the database.
        var row = jdbc.queryForMap("SELECT * FROM staff_push_device WHERE gate_hash=? AND id=?", gate, his.toString());
        assertFalse(new String((byte[]) row.get("token_cipher"), StandardCharsets.ISO_8859_1).contains("web.push.apple.com"));

        // The same phone used by somebody else afterwards: it is theirs, no longer the first one's.
        notices.register(examiner.person.token, client, examiner.adminToken, token("a"), IPHONE, false);
        assertEquals(List.of(), settings(founder).devices());
        assertEquals(1, settings(examiner).devices().size());

        for (int i = 0; i < 7; i++) { clock.advance(1); phone(founder, "n" + i); }
        assertEquals(StaffNotices.MAX_DEVICES, settings(founder).devices().size(), "the oldest ones go");
        notices.forget(founder.person.token, client, founder.adminToken, settings(founder).devices().getFirst().id());
        assertEquals(StaffNotices.MAX_DEVICES - 1, settings(founder).devices().size());
        assertEquals(1, audits("STAFF_NOTICE_DEVICE_REMOVED", founder.person.account));
        // Ten confirmations an hour for one person.
        for (int i = 1; i < 10; i++) notices.register(founder.person.token, client, founder.adminToken, token("n6"), IPHONE, true);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> notices.register(founder.person.token, client, founder.adminToken, token("n6"), IPHONE, true));
        // Without the administration's own session, nothing.
        for (Supplier<?> call : List.<Supplier<?>>of(() -> notices.list(founder.person.token, client, "faux".toCharArray()),
                () -> notices.unread(founder.person.token, client, examiner.adminToken), () -> notices.settings(examiner.person.token, client, founder.adminToken))) {
            assertNotNull(assertThrows(AdminException.class, call::get).code());
        }
    }

    @Test void aPhoneThatIsGoneRefusedOrUnreachableIsTreatedForWhatItIs() {
        Staff founder = staff(signUp(FOUNDER));
        UUID a = phone(founder, "a"), b = phone(founder, "b");
        phones.sent.clear();
        phones.answers.put(token("a"), PushSender.Result.GONE);
        phones.answers.put(token("b"), PushSender.Result.REFUSED);
        file(signUp(IRENE).account, "submitted");
        assertEquals(1, notices.run(now()).failed());
        var kept = settings(founder).devices();
        assertEquals(List.of(b), kept.stream().map(StaffNotices.DeviceView::id).toList(), "the phone gone is forgotten, not " + a);
        assertNotNull(kept.getFirst().refusedSince(), "said on the page, with the button that repairs it");
        assertEquals(0, notices.run(now().plus(Duration.ofMinutes(1))).failed(), "a phone that refuses is not tried again for this one");
        // It works again: the page says so.
        phones.answers.clear();
        file(signUp(HENRI).account, "submitted");
        assertEquals(1, notices.run(now().plus(Duration.ofMinutes(20))).sent());
        assertNull(settings(founder).devices().getFirst().refusedSince());

        // The push service is down: tried again quickly, then every ten minutes, and it arrives when the service comes back.
        phones.answers.put(token("b"), PushSender.Result.FAILED);
        phones.sent.clear();
        file(signUp(ESTHER).account, "submitted");
        Instant at = now().plus(Duration.ofHours(1));
        int failed = 0;
        for (int i = 0; i < 24; i++) failed += notices.run(at.plusSeconds(30L * i)).failed();
        for (int minute = 12; minute < 60; minute += 2) failed += notices.run(at.plusSeconds(60L * minute)).failed();
        assertTrue(failed >= StaffNotices.MAX_TRIES + 3 && failed <= StaffNotices.MAX_TRIES + 5, "tried " + failed + " times in one hour");
        phones.answers.clear();
        for (int minute = 60; minute < 74; minute += 2) notices.run(at.plusSeconds(60L * minute));
        assertEquals(1, phones.sent.size());
        assertEquals(0, count("staff_notice_recipient WHERE push_state IN ('due','sending') AND 1=1"));
    }

    /** One phone reached is not enough: the other is tried again, alone, and the first one does not ring twice. */
    @Test void aDangerReachesEachPhoneOnceEvenAfterAnOutage() {
        Staff founder = staff(signUp(FOUNDER));
        phone(founder, "a"); phone(founder, "b");
        notices.run(now());
        phones.sent.clear(); phones.to.clear();
        phones.answers.put(token("b"), PushSender.Result.FAILED);
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        incident(seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        for (int i = 0; i < 24; i++) notices.run(NIGHT.plusSeconds(30L * i));
        for (int minute = 12; minute < 30; minute += 2) notices.run(NIGHT.plusSeconds(60L * minute));
        assertEquals(List.of(token("a")), phones.to, "once on the phone that works");
        phones.answers.clear();
        for (int minute = 30; minute < 44; minute += 2) notices.run(NIGHT.plusSeconds(60L * minute));
        assertEquals(List.of(token("a"), token("b")), phones.to, "half an hour later, the other one at last");
        assertEquals(StaffNotices.URGENT, phones.sent.getLast().kind());

        // Read in the bell meanwhile: no phone is tried any more.
        phones.to.clear();
        phones.answers.put(token("a"), PushSender.Result.FAILED); phones.answers.put(token("b"), PushSender.Result.FAILED);
        incident(seat(voyage(driver, now().plus(Duration.ofDays(4)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        assertEquals(1, notices.run(now().plusSeconds(60)).failed());
        clock.advance(90);
        notices.read(founder.person.token, client, founder.adminToken, page(founder).asOf());
        phones.answers.clear();
        notices.run(now().plusSeconds(30));
        assertEquals(List.of(), phones.to);
    }

    /** A second server that read the same list before an outage was partly overcome rings nobody twice. */
    @Test void aServerLateByOneReadingRingsNobodyTwice() {
        Staff founder = staff(signUp(FOUNDER)), assistance = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        phone(founder, "a"); phone(founder, "b"); phone(assistance, "c"); phone(assistance, "d");
        notices.run(now());
        phones.answers.put(token("b"), PushSender.Result.FAILED); phones.answers.put(token("d"), PushSender.Result.FAILED);
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        incident(seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        phones.to.clear();
        // While the first server sends its first one, another does a whole round: it reaches a phone and fails on the next.
        phones.meanwhile = () -> server().run(now());
        notices.run(now());
        assertEquals(List.of(token("a"), token("c")).stream().sorted().toList(), phones.to.stream().sorted().toList());
    }

    /** What still waits is always in the list, the urgent first, however much arrived since; and only what was shown is read. */
    @Test void aDangerNeverLeavesTheListBehindNewerLines() {
        Staff founder = staff(signUp(FOUNDER));
        UUID driver = signUp(IRENE).account, passenger = signUp(HENRI).account;
        incident(seat(voyage(driver, now().plus(Duration.ofDays(2)), 0), passenger, "confirmed"), passenger, driver, "safety", "open");
        notices.run(now());
        clock.advance(60);
        for (int i = 0; i < 130; i++) {
            String id = UUID.randomUUID().toString();
            boolean done = i >= 110;
            jdbc.update("INSERT INTO staff_notice (gate_hash,id,kind,subject_ref,open_marker,waiting_since,created_at,ended_at) VALUES (?,?,'DRIVER_FILE',?,?,?,?,?)",
                    gate, id, UUID.randomUUID().toString(), done ? null : 1, at(), at(), done ? at() : null);
            jdbc.update("INSERT INTO staff_notice_recipient (gate_hash,notice_id,account_id,push_state) VALUES (?,?,?,'none')", gate, id, founder.id());
        }
        var shown = listed(founder);
        assertEquals(StaffNotices.LISTED, shown.size());
        assertEquals("DANGER", shown.getFirst().kind());
        assertTrue(shown.stream().noneMatch(StaffNotices.Notice::done), "what waits comes before what is done");
        assertEquals(new StaffNotices.Unread(111, true), unread(founder));
        notices.read(founder.person.token, client, founder.adminToken, page(founder).asOf());
        assertEquals(new StaffNotices.Unread(11, false), unread(founder), "eleven files did not fit in the list: the bell still counts them");
    }

    /** Somebody who arrives, or turns a subject on again, is told what already waits: at once, in one notification. */
    @Test void whoeverComesAfterIsToldWhatAlreadyWaits() {
        Staff founder = staff(signUp(FOUNDER));
        choose(founder, "files", false);
        UUID driver = signUp(IRENE).account;
        file(driver, "submitted"); file(signUp(HENRI).account, "submitted");
        UUID removal = removal(driver, founder.person.account);
        notices.run(now());
        assertFalse(told(founder).containsKey("DRIVER_FILE"));
        Staff first = member(founder, AMINA, StaffPost.RH, MEMBRE), examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, CHEF);
        file(examiner.person.account, "submitted");
        notices.run(now());
        assertFalse(told(examiner).containsKey("DRIVER_FILE"), "nothing new for him yet, and never his own");
        phone(examiner, "a");
        phones.sent.clear();
        choose(founder, "files", true);
        clock.advance(StaffNotices.CATCH_UP.toSeconds());
        notices.run(now());
        assertEquals(List.of(), phones.sent, "the phones already waiting come first");
        notices.run(now().plusSeconds(30));
        assertEquals(2, told(examiner).get("DRIVER_FILE"), "not his own");
        assertEquals(1, phones.sent.size(), "one notification for all of it");
        assertEquals(3, told(founder).get("DRIVER_FILE"), "turned on again");
        assertTrue(told(examiner).containsKey("DRIVER_REMOVAL"));
        // A piece of news is for those who were there.
        Staff second = member(founder, CARINE, StaffPost.RH, MEMBRE);
        clock.advance(StaffNotices.CATCH_UP.toSeconds());
        Staff again = new Staff(second.person, second.secret, reopen(second.person, second.secret));
        notices.run(now());
        assertFalse(told(again).getOrDefault("TEAM_JOINED", 0) > 1, "the earlier arrivals are not told again");
        // No longer the chief: the requests only a chief decides leave the list and the bell with the post.
        team.changePost(founder.person.token, client, reopen(founder.person, founder.secret), examiner.person.account, StaffPost.EXAMINATEUR, MEMBRE);
        Staff former = new Staff(examiner.person, examiner.secret, reopen(examiner.person, examiner.secret));
        assertFalse(told(former).containsKey("DRIVER_REMOVAL"), removal + " is decided by a chief");
        assertEquals(2, told(former).get("DRIVER_FILE"));
        assertNotNull(first);
    }

    /** K119 « Mettre en pause »: told nothing meanwhile, and his phone is there again when he comes back. */
    @Test void somebodyOnABreakIsToldNothingAndFindsHisPhoneAgain() {
        Staff founder = staff(signUp(FOUNDER)), examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE);
        phone(examiner, "a");
        notices.run(now());
        // Something was still to be sent to him when the break started: it does not leave, and his phone is not forgotten.
        file(signUp(HENRI).account, "submitted");
        clock.advance(120);
        notices.run(now());
        assertTrue(jdbc.update("UPDATE staff_notice_recipient SET push_state='due',push_tries=0,pushed_at=NULL WHERE gate_hash=? AND account_id=?", gate, examiner.id()) > 0);
        team.pause(founder.person.token, client, founder.adminToken, examiner.person.account, true);
        phones.sent.clear();
        file(signUp(ESTHER).account, "submitted");
        clock.advance(120);
        notices.run(now());
        // Later on, the hourly tidying of the phones of those who left: his is not among them.
        notices.run(now().plus(Duration.ofHours(2)));
        assertEquals(List.of(), phones.sent);
        assertEquals(1, rows("staff_push_device", examiner.id()), "kept for his return");
        assertThrows(AdminException.class, () -> notices.list(examiner.person.token, client, examiner.adminToken));
        team.pause(founder.person.token, client, founder.adminToken, examiner.person.account, false);
        Staff back = new Staff(examiner.person, examiner.secret, reopen(examiner.person, examiner.secret));
        notices.run(now().plus(Duration.ofHours(3)));
        assertEquals(1, settings(back).devices().size());
        assertEquals(Map.of("DRIVER_FILE", 2), withoutTeam(told(back)), "what arrived during his break is told to him too");
    }

    /** Protocol, points 1, 2 and 8: a right taken away closes everything with it; one written by hand opens nothing. */
    @Test void withoutTheRightNothingIsToldAnyMore() {
        LedgerGuard.open(jdbc, manager, gate, new SecureRandom().generateSeed(32), clock);
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE), assistance = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        Person intruder = signUp(IRENE);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'HABILITATIONS',?,'SYSTEM','NOUVELLE_MISSION')",
                gate, UUID.randomUUID().toString(), intruder.account.toString(), at());
        file(signUp(ESTHER).account, "submitted");
        notices.run(now());
        assertEquals(1, withoutTeam(told(examiner)).size(), "told in the morning, and in his list");
        phone(examiner, "a"); phone(assistance, "b");
        phones.sent.clear();
        file(signUp(HENRI).account, "submitted");
        notices.run(NIGHT);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM staff_notice_recipient WHERE gate_hash=? AND account_id=?", Integer.class, gate, intruder.account.toString()),
                "a right written by hand in the database tells nothing");
        assertEquals(2, unread(examiner).count());
        // Moved during the night to another service: nothing of the former work, neither on the phone nor in the list.
        team.changePost(founder.person.token, client, founder.adminToken, examiner.person.account, StaffPost.SERVICE_CLIENT, MEMBRE);
        Staff moved = new Staff(examiner.person, examiner.secret, reopen(examiner.person, examiner.secret));
        notices.run(NEXT_DAY);
        assertEquals(List.of(), phones.sent);
        assertEquals(new StaffNotices.Unread(0, false), unread(moved));
        assertEquals(List.of(), listed(moved));
        assertEquals(1, settings(moved).devices().size(), "still of the team: the phone stays on");
        // Out of the team: the phone is forgotten within the hour.
        team.remove(founder.person.token, client, founder.adminToken, examiner.person.account);
        notices.run(NEXT_DAY.plus(Duration.ofHours(2)));
        assertEquals(0, rows("staff_push_device", examiner.id()));
        assertEquals(1, rows("staff_push_device", assistance.id()));
        // A lost phone: its authenticator goes, the notifications too.
        admin.resetSecondFactor(assistance.person.account);
        assertEquals(0, rows("staff_push_device", assistance.id()));
        // A new password ends the sessions and the trusted browsers: the notifications go with them.
        phone(founder, "c");
        UUID reset = emails.startReset(FOUNDER, client);
        emails.confirmReset(reset, mailbox.code(), "Plage de Limbe 9".toCharArray(), client);
        assertEquals(0, rows("staff_push_device", founder.id()));
    }

    /** Two servers at the same moment: one line each, one notification each. */
    @Test void twoServersAtTheSameMomentTellOnce() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        phone(founder, "a");
        phones.sent.clear();
        for (String mail : List.of(IRENE, HENRI, ESTHER)) file(signUp(mail).account, "submitted");
        var gateway = new CyclicBarrier(4);
        try (var pool = Executors.newFixedThreadPool(4)) {
            var rounds = new ArrayList<java.util.concurrent.Future<StaffNotices.Round>>();
            for (int i = 0; i < 4; i++) rounds.add(pool.submit(() -> { StaffNotices mine = server(); gateway.await(); return mine.run(now()); }));
            int created = 0;
            for (var round : rounds) { assertEquals(0, round.get().failed(), String.valueOf(round.get().failure())); created += round.get().created(); }
            assertEquals(3, created);
        }
        assertEquals(3, count("staff_notice"));
        assertTrue(phones.sent.size() >= 1 && phones.sent.size() <= 3, phones.sent.size() + " notifications for three files told at once by four servers");
        assertEquals(3, jdbc.queryForObject("SELECT SUM(push_tries) FROM staff_notice_recipient WHERE gate_hash=?", Integer.class, gate), "each one left once");
        assertEquals(3, count("staff_notice_recipient WHERE push_state='sent' AND 1=1"));
    }

    /**
     * K105, independent review of 30 December 2026: an access opens documents or money, so the founder learns at once of every
     * one that somebody else gave or took back; never of his own, nor of those of an accepted invitation (told as an arrival).
     * Second review, the same day: another post, or somebody taken out of the team, moves accesses too, so he learns of it once.
     */
    @Test void theFounderAloneIsToldOfEveryAccessSomebodyElseGaveOrTookBack() {
        Staff founder = staff(signUp(FOUNDER));
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), paul = member(founder, PAUL, StaffPost.SERVICE_CLIENT, CHEF);
        phone(founder, "a"); phone(deputy, "b");
        UUID paulId = paul.person.account;
        admin.grant(founder.person.token, client, founder.adminToken, paulId, AdminFunction.STATISTICS, "NOUVELLE_MISSION");
        notices.run(now());
        assertNull(told(founder).get("ACCESS_CHANGED"), "his own decision, and those that came with a post, are not news to him");
        UUID given = admin.grant(deputy.person.token, client, deputy.adminToken, paulId, AdminFunction.PRIVACY, "NOUVELLE_MISSION").grantId();
        notices.run(now());
        assertEquals(1, told(founder).get("ACCESS_CHANGED"));
        var line = listed(founder).stream().filter(one -> one.kind().equals("ACCESS_CHANGED")).findFirst().orElseThrow();
        assertEquals("grants", line.section());
        assertEquals("Un accès ou un poste a été changé par quelqu’un d’autre que toi", line.text());
        clock.advance(60);
        admin.revoke(deputy.person.token, client, deputy.adminToken, given, "FIN_DE_MISSION");
        notices.run(now());
        notices.run(now());
        assertEquals(2, told(founder).get("ACCESS_CHANGED"), "given, then taken back: two things, each told once");
        // Another post, then out of the team: one line each, whatever the number of accesses; what the founder does himself, none.
        Staff amina = member(founder, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        admin.grant(founder.person.token, client, founder.adminToken, amina.person.account, AdminFunction.FINANCE, "NOUVELLE_MISSION");
        team.changePost(founder.person.token, client, founder.adminToken, amina.person.account, StaffPost.MARKETING, MEMBRE);
        clock.advance(60);
        notices.run(now());
        assertEquals(2, told(founder).get("ACCESS_CHANGED"), "his own decisions");
        team.changePost(deputy.person.token, client, deputy.adminToken, amina.person.account, StaffPost.SERVICE_CLIENT, MEMBRE);
        clock.advance(60);
        notices.run(now());
        assertEquals(3, told(founder).get("ACCESS_CHANGED"), "another post");
        team.remove(deputy.person.token, client, deputy.adminToken, amina.person.account);
        clock.advance(60);
        notices.run(now());
        notices.run(now());
        assertEquals(4, told(founder).get("ACCESS_CHANGED"), "out of the team, with the access the founder had given by hand");
        assertNull(told(deputy).get("ACCESS_CHANGED"));
        assertNull(told(paul).get("ACCESS_CHANGED"));
        // A choice of its own: turning off the arrivals never turns these off.
        choose(founder, "team", false);
        admin.grant(deputy.person.token, client, deputy.adminToken, paulId, AdminFunction.PRIVACY, "NOUVELLE_MISSION");
        clock.advance(60);
        notices.run(now());
        assertEquals(5, told(founder).get("ACCESS_CHANGED"));
    }

    /** K106: the deputy may change what the founder alone changed; the founder learns of each change, and nobody else does. */
    @Test void theFounderAloneIsToldWhenSomebodyElseChangesASettingOrAPrice() {
        Staff founder = staff(signUp(FOUNDER));
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF);
        phone(founder, "a"); phone(deputy, "b");
        var settings = new PlatformSettingsAdmin(admin, team, "saspay");
        settings.changeWithdrawalMinimum(founder.person.token, client, founder.adminToken, UUID.randomUUID(), 1_000L);
        clock.advance(60);
        notices.run(now());
        assertNull(told(founder).get("CONTROL_CHANGED"), "his own change is not news to him");
        UUID key = UUID.randomUUID();
        settings.changeWithdrawalMinimum(deputy.person.token, client, deputy.adminToken, key, 500L);
        settings.changeWithdrawalMinimum(deputy.person.token, client, deputy.adminToken, key, 500L);
        clock.advance(60);
        notices.run(now());
        notices.run(now());
        assertEquals(1, told(founder).get("CONTROL_CHANGED"), "told once");
        var line = listed(founder).stream().filter(one -> one.kind().equals("CONTROL_CHANGED")).findFirst().orElseThrow();
        assertEquals("audit", line.section());
        assertEquals("Un réglage ou un prix a été changé par quelqu’un d’autre que toi", line.text());
        assertNull(told(deputy).get("CONTROL_CHANGED"));
        // Turning off « Accès et postes » never turns these off.
        choose(founder, "access", false);
        settings.changeWithdrawalMinimum(deputy.person.token, client, deputy.adminToken, UUID.randomUUID(), 700L);
        clock.advance(60);
        notices.run(now());
        assertEquals(2, told(founder).get("CONTROL_CHANGED"));
        // Independent review of K106: the money of the month decided by somebody else is news to him too.
        var months = new com.waka.finance.MonthlyOffers(sessions, admin, jdbc, manager, "saspay");
        months.decide(deputy.person.token, client, deputy.adminToken, month(1), "refuse");
        months.decide(founder.person.token, client, founder.adminToken, month(2), "refuse");
        clock.advance(60);
        notices.run(now());
        assertEquals(3, told(founder).get("CONTROL_CHANGED"), "the deputy's answer, not his own");
        assertNull(told(deputy).get("CONTROL_CHANGED"));
    }
    /** A budget of the month that waits for an answer. */
    private UUID month(int number) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,budget_xaf,"
                + "spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'monthly',NULL,'Remise du mois','amount',100,100,2,0,1000,0,?,?,"
                + "'pending',?,?,?)", gate, id.toString(), at(), at().plusDays(30), new UUID(0, 0).toString(), at(), at());
        jdbc.update("INSERT INTO monthly_offer_run (gate_hash,month_start,promotion_id,people,offers,rides,earned_xaf,offered_xaf,largest_xaf,share_percent,computed_at) "
                + "VALUES (?,?,?,5,5,10,10000,1000,200,10,?)", gate, java.sql.Date.valueOf(java.time.LocalDate.of(2026, number, 1)), id.toString(), at());
        return id;
    }

    /** « Il peut pas me toucher »: the founder's own driver file waits for him alone, so nobody else is called for it. */
    /** K108: SasPay changes its payments and its withdrawals together: longer than a phone can show, and it leaves all the same. */
    @Test void newFeesReachThePhoneInFiguresHoweverLongTheyAre() {
        Staff founder = staff(signUp(FOUNDER));
        notices.run(now());
        phone(founder, "a");
        phones.sent.clear();
        String effects = "Sur un paiement de 3 000 F par MTN, SasPay prend 205 F au lieu de 190 F : 15 F de perdus pour toi. "
                + "Sur un retrait de 10 000 F par Orange, SasPay prend 470 F au lieu de 370 F : 100 F de perdus pour toi.";
        String summary = effects + " Paiement MTN et Orange : 3 %, plus 100 F au-dessus de 2 000 F devient 3,5 %, plus 100 F au-dessus de 2 000 F. Retrait Orange : 2,7 % + 100 F devient 3,2 % + 150 F.";
        assertTrue(summary.length() > PushSender.MAX_BODY);
        jdbc.update("INSERT INTO provider_rates_notice (gate_hash,id,provider,source,rates,summary,state,open_marker,found_at) "
                + "VALUES (?,?,'saspay','list','3500+100>2000 3500+100>2000 2700+100 3200+150',?,'open',1,?)", gate, UUID.randomUUID().toString(), summary, at());
        assertEquals(1, notices.run(now()).sent());
        assertEquals(List.of("Des frais de paiement différents : à toi de valider", effects), List.of(phones.sent.getFirst().title(), phones.sent.getFirst().body()));
        assertEquals(Map.of("about", "work", "section", "controls"), phones.sent.getFirst().data());
        assertEquals("court", StaffNotices.fits("court"));
        assertEquals(PushSender.MAX_BODY, StaffNotices.fits("x".repeat(400)).length());
    }

    @Test void theFoundersOwnDriverFileIsToldToHimAlone() {
        Staff founder = staff(signUp(FOUNDER));
        Staff deputy = member(founder, CARINE, StaffPost.SUPPLEANT, CHEF), examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, MEMBRE);
        UUID driver = founder.person.account;
        file(driver, "submitted");
        notices.run(now());
        assertEquals(1, told(founder).get("DRIVER_FILE"));
        for (Staff other : List.of(deputy, examiner)) assertNull(told(other).get("DRIVER_FILE"));
        // Later, his video and his car: the same.
        jdbc.update("DELETE FROM driver_application WHERE gate_hash=? AND account_id=?", gate, driver.toString());
        file(driver, "approved");
        video(driver);
        condition(driver);
        notices.run(now());
        for (String kind : List.of("IDENTITY_VIDEO", "VEHICLE_CONDITION")) {
            assertEquals(1, told(founder).get(kind), kind);
            for (Staff other : List.of(deputy, examiner)) assertNull(told(other).get(kind), kind);
        }
    }

    /** Nothing that names somebody, on a locked phone as in the new tables; and the person's closing takes their lines away. */
    @Test void noTextAndNoTableNamesAnybody() {
        Staff founder = staff(signUp(FOUNDER));
        Staff examiner = member(founder, PAUL, StaffPost.EXAMINATEUR, CHEF);
        phone(founder, "a"); phone(examiner, "b");
        everything();
        notices.run(now());
        notices.run(now().plus(Duration.ofMinutes(20)));
        for (var message : phones.sent) {
            String words = message.title() + " " + message.body() + " " + message.data();
            assertFalse(Pattern.compile("@|XAF|FCFA|\\+?237|[0-9]{3,}|[0-9a-f]{8}-").matcher(words).find(), words);
        }
        for (StaffNoticeKind kind : StaffNoticeKind.values()) for (int n : new int[] { 1, 12 }) {
            new PushSender.Message(kind.title(n), n + " " + kind.brief(n), StaffNotices.ORDINARY, Map.of("section", kind.section), null, 60, false);
            assertTrue(Set.of("applications", "assistance", "supportMail", "finance", "promotions", "privacy", "team", "grants", "statistics", "audit", "controls").contains(kind.section));
        }
        assertFalse(PushSender.RINGING.contains(StaffNotices.URGENT), "the apps of the clients and drivers ring for the rides only");
        choose(examiner, "files", false);
        String account = examiner.id();
        assertTrue(rows("staff_notice_recipient", account) > 0 && rows("staff_push_device", account) == 1 && rows("staff_notice_mute", account) == 1);
        team.remove(founder.person.token, client, founder.adminToken, examiner.person.account);
        UUID closing = emails.startDeletion(examiner.person.token, client);
        emails.confirmDeletion(examiner.person.token, client, closing, mailbox.code(), 0);
        for (String table : List.of("staff_notice_recipient", "staff_push_device", "staff_notice_mute")) assertEquals(0, rows(table, account), table);
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        emails.deletions().eraseDue(100);
        assertEquals("DELETED", jdbc.queryForObject("SELECT status FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, account));
    }

    @Test void withoutAKeyForThePhonesTheListWorksAlone() {
        Staff founder = staff(signUp(FOUNDER));
        var quiet = new StaffNotices(admin, manager, vault, noticeMac, null, stopped::get, clock);
        file(signUp(IRENE).account, "submitted");
        assertEquals(new StaffNotices.Round(1, 0, 0, 0, null), quiet.run(now()));
        assertNull(quiet.settings(founder.person.token, client, founder.adminToken).publicKey());
        assertEquals(1, quiet.unread(founder.person.token, client, founder.adminToken).count());
        assertAdmin(AdminException.Code.SERVICE_UNAVAILABLE, () -> quiet.register(founder.person.token, client, founder.adminToken, token("a"), IPHONE, true));
    }

    // ---- What waits ----

    private record Everything(UUID driver, UUID passenger) { }

    /** One thing of every kind, of people outside the team; not the offers, nor the stopped withdrawals. */
    private Everything everything() {
        UUID driver = signUp(IRENE).account, passenger = signUp("jean.abega@gmail.com").account, third = signUp("laure.essomba@gmail.com").account;
        file(passenger, "submitted");
        UUID approved = file(driver, "approved");
        UUID photo = UUID.randomUUID();
        jdbc.update("INSERT INTO vehicle_photo (gate_hash,id,account_id,application_id,photo_view,current_marker,content_type,byte_size,width,height,key_id,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'PH01',1,'image/jpeg',5000,800,600,'cle',?,?,?)", gate, photo.toString(), driver.toString(), approved.toString(), mac(photo), "b".repeat(64), at());
        UUID piece = UUID.randomUUID();
        jdbc.update("INSERT INTO driver_piece_review (gate_hash,id,account_id,application_id,piece_code,photo_id,state,waiting_marker,sent_at) VALUES (?,?,?,?,'PH01',?,'waiting',1,?)",
                gate, piece.toString(), driver.toString(), approved.toString(), photo.toString(), at());
        video(driver);
        condition(driver);
        expiredPaper(driver, now().minus(Duration.ofDays(1)));
        removal(driver, third);
        UUID blocked = voyageOf(driver, approved, now().plus(Duration.ofDays(1)), 10), late = voyageOf(driver, approved, now().minus(Duration.ofDays(2)), 0);
        seat(late, third, "confirmed");
        UUID next = voyageOf(driver, approved, now().plus(Duration.ofDays(2)), 0);
        incident(seat(next, passenger, "confirmed"), passenger, driver, "safety", "open");
        incident(seat(next, third, "confirmed"), third, driver, "safety", "contested");
        UUID next2 = voyageOf(driver, approved, now().plus(Duration.ofDays(3)), 0);
        incident(seat(next2, passenger, "confirmed"), passenger, driver, "behaviour", "open");
        UUID paid = seat(next2, third, "confirmed");
        refund(incident(paid, third, driver, "payment", "decided"), paid, third, driver);
        incident(seat(voyageOf(driver, approved, now().plus(Duration.ofDays(4)), 0), third, "confirmed"), third, driver, "payment", "open");
        UUID bag = seat(voyageOf(driver, approved, now().plus(Duration.ofDays(5)), 0), passenger, "confirmed");
        LocalDateTime asked = StaffNoticeKind.sql(now().minus(Duration.ofMinutes(15)));
        jdbc.update("INSERT INTO lost_item_return (gate_hash,id,incident_id,reservation_kind,voyage_reservation_id,client_account_id,driver_account_id,state,live_marker,created_at,asked_at,changed_at) "
                + "VALUES (?,?,?,'voyage',?,?,?,'asked',1,?,?,?)", gate, UUID.randomUUID().toString(), incident(bag, passenger, driver, "lost_item", "open").toString(), bag.toString(),
                passenger.toString(), driver.toString(), asked, asked, asked);
        payment(third, "review", 1);
        payment(third, "pending", 61);
        payment(third, "pending", 5);
        payment(third, "succeeded", 120);
        UUID withdrawal = UUID.randomUUID();
        jdbc.update("INSERT INTO withdrawal (gate_hash,id,account_id,method,amount_xaf,fee_xaf,state,provider,provider_reference,phone_cipher,key_id,request_mac,created_at) "
                + "VALUES (?,?,?,'cm.mtn',2000,100,'sent','saspay',?,?,'local-1',?,?)", gate, withdrawal.toString(), third.toString(), UUID.randomUUID().toString(), new byte[40],
                mac(withdrawal), StaffNoticeKind.sql(now().minus(Duration.ofMinutes(61))));
        jdbc.update("INSERT INTO provider_gap (gate_hash,id,provider,kind,reference,theirs_xaf,occurred_at,found_at) VALUES (?,?,'saspay','UNKNOWN_IN',?,500,?,?)", gate,
                UUID.randomUUID().toString(), UUID.randomUUID().toString(), at(), at());
        // K108: the provider takes other fees than those counted here.
        jdbc.update("INSERT INTO provider_rates_notice (gate_hash,id,provider,source,incoming,method,amount_xaf,expected_xaf,taken_xaf,summary,state,open_marker,found_at) "
                + "VALUES (?,?,'saspay','payment',0,'cm.orange',10000,370,470,'SasPay prend 470 F au lieu de 370 F.','open',1,?)", gate, UUID.randomUUID().toString(), at());
        UUID request = UUID.randomUUID();
        jdbc.update("INSERT INTO privacy_request (gate_hash,id,account_id,kind,state,open_marker,key_id,received_at,updated_at) VALUES (?,?,?,'access','received',1,'cle',?,?)",
                gate, request.toString(), third.toString(), at(), at());
        jdbc.update("INSERT INTO support_mail_thread (gate_hash,id,reference,correspondent_mac,correspondent_cipher,subject_cipher,key_id,created_at,last_message_at,"
                + "last_direction,message_count,sender_verified) VALUES (?,?,'ABCDEFGJ',?,?,?,'cle',?,?,'in',1,1)", gate, UUID.randomUUID().toString(), "c".repeat(64), new byte[8], new byte[8], at(), at());
        assertNotNull(blocked);
        return new Everything(driver, passenger);
    }
    private UUID file(UUID account, String state) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi',?,1,3,'cle-locale',?,?,?,?)", gate, id.toString(), account.toString(), state, new byte[32], at(), at(), at());
        return id;
    }
    private UUID voyage(UUID driver, Instant departure, int failures) {
        var files = jdbc.queryForList("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?", String.class, gate, driver.toString());
        return voyageOf(driver, files.isEmpty() ? file(driver, "approved") : UUID.fromString(files.getFirst()), departure, failures);
    }
    private UUID voyageOf(UUID driver, UUID file, Instant departure, int failures) {
        UUID voyage = UUID.randomUUID();
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at,boarding_failures) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?,?)", gate, voyage.toString(), driver.toString(), file.toString(), StaffNoticeKind.sql(departure), mac(voyage), "b".repeat(64), at(), failures);
        for (int stop = 0; stop < 2; stop++) jdbc.update("INSERT INTO voyage_stop (gate_hash,voyage_id,stop_index,place,planned_at) VALUES (?,?,?,?,?)", gate, voyage.toString(), stop,
                stop == 0 ? "Yaoundé" : "Douala", StaffNoticeKind.sql(departure.plus(Duration.ofHours(4L * stop))));
        return voyage;
    }
    private UUID seat(UUID voyage, UUID passenger, String state) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,request_mac,payload_mac,"
                + "created_at,hold_expires_at) VALUES (?,?,?,?,0,1,1,5000,5000,?,?,?,?,?)", gate, id.toString(), voyage.toString(), passenger.toString(), state, mac(id), "c".repeat(64), at(), at());
        return id;
    }
    private UUID incident(UUID seat, UUID passenger, UUID driver, String category, String state) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,category,state,"
                + "open_marker,version,request_mac,payload_mac,created_at,updated_at) VALUES (?,?,'voyage',?,?,'client',?,?,?,?,1,1,?,?,?,?)", gate, id.toString(), seat.toString(),
                passenger.toString(), passenger.toString(), driver.toString(), category, state, mac(id), "e".repeat(64), at(), at());
        return id;
    }
    private void refund(UUID incident, UUID seat, UUID passenger, UUID driver) {
        UUID decision = UUID.randomUUID();
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,request_mac,payload_mac,created_at,position) "
                + "VALUES (?,?,?,?,'assistance','decision','refund_review','LATE_DEPARTURE','cle-locale',?,?,?,1)", gate, decision.toString(), incident.toString(), UUID.randomUUID().toString(),
                mac(decision), "e".repeat(64), at());
        jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,voyage_reservation_id,client_account_id,driver_account_id,amount_xaf,fault,state,pending_marker,"
                + "version,decision_message_id,decided_by,decided_reason_code,decided_at) VALUES (?,?,?,'voyage',?,?,?,1500,'driver','pending',1,1,?,?,'LATE_DEPARTURE',?)", gate,
                UUID.randomUUID().toString(), incident.toString(), seat.toString(), passenger.toString(), driver.toString(), decision.toString(), UUID.randomUUID().toString(), at());
    }
    private void payment(UUID account, String state, int minutesAgo) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,provider_reference,request_mac,"
                + "created_at) VALUES (?,?,?,'topup','cm.mtn',500,500,0,0,?,'saspay',?,?,?)", gate, id.toString(), account.toString(), state, UUID.randomUUID().toString(), mac(id),
                StaffNoticeKind.sql(now().minus(Duration.ofMinutes(minutesAgo))));
    }
    private void video(UUID account) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,container,byte_size,duration_ms,width,height,consent_version,key_id,request_mac,payload_mac,"
                + "created_at) VALUES (?,?,?,1,'received','mp4',90000,8000,640,480,'v1','cle',?,?,?)", gate, id.toString(), account.toString(), mac(id), "b".repeat(64), at());
    }
    /** The condition of the car of an approved driver. */
    private void condition(UUID account) {
        if (jdbc.queryForList("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?", String.class, gate, account.toString()).isEmpty()) file(account, "approved");
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,pending_marker,declared_at) VALUES (?,?,?,3,'pending',1,?)", gate, UUID.randomUUID().toString(), account.toString(), at());
    }
    private String expiredPaper(UUID driver, Instant lastDay) {
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO driver_document (gate_hash,id,account_id,document_type,vehicle_key,current_marker,review_state,valid_until,byte_size,key_id,request_mac,payload_mac,created_at,reviewed_at) "
                + "VALUES (?,?,?,'INSURANCE',?,1,'accepted',?,5000,'cle',?,?,?,?)", gate, id, driver.toString(), "e".repeat(64),
                java.time.LocalDate.ofInstant(lastDay, StaffNotices.DOUALA), mac(UUID.fromString(id)), "b".repeat(64), at(), at());
        jdbc.update("INSERT INTO car_paper_reminder (gate_hash,document_id,account_id) VALUES (?,?,?)", gate, id, driver.toString());
        return id;
    }
    private UUID removal(UUID driver, UUID asker) {
        UUID id = UUID.randomUUID();
        var files = jdbc.queryForList("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?", String.class, gate, driver.toString());
        jdbc.update("INSERT INTO driver_withdrawal (gate_hash,id,driver_account_id,application_id,requested_by,reason_code,key_id,details_cipher,request_mac,payload_mac,requested_at,state,"
                + "pending_marker) VALUES (?,?,?,?,?,'PLAINTES_REPETEES','cle',?,?,?,?,'pending',1)", gate, id.toString(), driver.toString(), files.getFirst(), asker.toString(), new byte[20],
                mac(id), "b".repeat(64), at());
        return id;
    }
    private PromotionService.PromotionView offer(Staff by) {
        return offers.create(by.person.token, client, by.adminToken, new PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "Bienvenue sur Ouimoon", "percent", 10, 1000, 1,
                null, 1000, null, now().plus(Duration.ofDays(30))));
    }

    // ---- Helpers ----

    private StaffNotices server() { return new StaffNotices(admin, manager, vault, noticeMac, "cle-publique", phones, stopped::get, clock); }
    private Instant now() { return clock.instant(); }
    private LocalDateTime at() { return StaffNoticeKind.sql(now()); }
    private static String mac(UUID id) { return id.toString().replace("-", "").repeat(2); }
    /** What a member finds in the list, by kind, what was handled included. */
    private Map<String, Integer> told(Staff who) {
        var kinds = new TreeMap<String, Integer>();
        listed(who).forEach(notice -> kinds.merge(notice.kind(), 1, Integer::sum));
        return kinds;
    }
    private static Map<String, Integer> withoutTeam(Map<String, Integer> told) { var kept = new TreeMap<>(told); kept.remove("TEAM_JOINED"); return kept; }
    private Set<String> withoutArrivals(Staff who) { return withoutTeam(told(who)).keySet(); }
    private static Set<String> with(Set<String> kinds, String... more) { var all = new TreeSet<>(kinds); Collections.addAll(all, more); return all; }
    private StaffNotices.Page page(Staff who) { return notices.list(who.person.token, client, who.adminToken); }
    private List<StaffNotices.Notice> listed(Staff who) { return page(who).notices(); }
    private StaffNotices.Unread unread(Staff who) { return notices.unread(who.person.token, client, who.adminToken); }
    private StaffNotices.Settings settings(Staff who) { return notices.settings(who.person.token, client, who.adminToken); }
    private StaffNotices.Settings choose(Staff who, String subject, boolean on) { return notices.choose(who.person.token, client, who.adminToken, subject, on); }
    private UUID phone(Staff who, String name) { return notices.register(who.person.token, client, who.adminToken, token(name), IPHONE, false).id(); }
    private Set<String> titles() { return phones.sent.stream().map(PushSender.Message::title).collect(java.util.stream.Collectors.toSet()); }
    private long count(String table) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + (table.contains("WHERE") ? " AND" : " WHERE") + " gate_hash=?", Long.class, gate);
    }
    private int rows(String table, String account) { return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=? AND account_id=?", Integer.class, gate, account); }
    private int audits(String event, UUID actor) { return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=?", Integer.class, event, actor.toString()); }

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
        Runnable meanwhile;
        @Override public Result send(String token, String title, String body) { throw new AssertionError("ORDINARY_SEND"); }
        @Override public Result deliver(String token, Message message) {
            Runnable first = meanwhile;
            meanwhile = null;
            if (first != null) first.run();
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
