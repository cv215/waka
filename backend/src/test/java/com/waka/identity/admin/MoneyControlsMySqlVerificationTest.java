package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneyControls;
import com.waka.finance.MoneySeals;
import com.waka.finance.PaymentProvider;
import com.waka.finance.ProviderReconciliation;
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
import java.util.LinkedHashMap;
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
 * Founder, 16 December 2026 (« Alerte, blocage si fraude »), on real MySQL (opt-in): each night Ouimoon's accounts are
 * compared with the provider's list, and the history of the money is read again. Every kind of difference is found once,
 * told to the founder, shown to the finances and closed by him only. The provider is a stand-in in memory; e-mails are
 * captured, never sent; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class MoneyControlsMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com", DENIS = "denis.ngono@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private final String client = UUID.randomUUID().toString();
    private final Map<UUID, String> emailOf = new java.util.HashMap<>();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private Listed saspay;
    private LedgerGuard guard;
    private MoneyControls controls;
    private Supplier<MoneyControls> restarted;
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
        var manager = new DataSourceTransactionManager(source);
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
            byte[] seal = new byte[32];
            random.nextBytes(seal);
            saspay = new Listed();
            saspay.clock = clock;
            restarted = () -> {
                guard = LedgerGuard.open(jdbc, manager, gate, seal, clock);
                return new MoneyControls(sessions, admin, jdbc, guard, new ProviderReconciliation(jdbc, gate, saspay, clock),
                        new FounderNotices(admin, emails, clock), clock);
            };
            controls = restarted.get();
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
                refs.addAll(jdbc.queryForList("SELECT id FROM provider_gap WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("money_seal", "provider_gap", "provider_check", "founder_notice", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal",
                        "ledger_entry", "payment", "withdrawal", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /** Deposits, withdrawals, refusals on both sides, and what is still under way: nothing to say. */
    @Test void accountsThatAgreeSayNothingAndEachNightComparesOnce() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        mailbox.sent.clear();
        for (int i = 0; i < 5; i++) saspay.add(deposit(person, 5_000 + i, "succeeded", 120), true, SUCCEEDED, 5_000L + i, 120);
        saspay.add(deposit(person, 3_000, "failed", 100), true, FAILED, 3_000L, 100);
        saspay.add(withdrawal(person, 1_800, "succeeded", 90), false, SUCCEEDED, 1_800L, 90);
        saspay.add(withdrawal(person, 2_500, "failed", 80), false, FAILED, 2_500L, 80);
        saspay.add(deposit(person, 900, "succeeded", 5), true, SUCCEEDED, 900L, 5); // less than an hour ago: the next comparison
        saspay.add(UUID.randomUUID().toString(), true, PaymentProvider.State.PENDING, 700L, 70);
        saspay.add(UUID.randomUUID().toString(), false, FAILED, 700L, 70);

        assertEquals(new ProviderReconciliation.Result(10, 0, true), controls.compareWithProvider());
        assertTrue(saspay.pages > 1, "read to its last page");
        assertNull(controls.compareWithProvider(), "once a night");
        var view = controls.controls(founder.person.token, client, founder.adminToken);
        assertEquals(clock.instant(), view.comparedAt());
        assertEquals(10, view.comparedOperations());
        assertTrue(view.comparable() && view.gaps().isEmpty() && view.mayDecide() && !view.withdrawalsPaused() && !view.comparisonLate() && !view.running());
        assertTrue(mailbox.sent.isEmpty());

        // The first one goes thirty days back, the next ones three; 03:30 in Douala is 02:30 UTC.
        assertEquals(30, days("ok"));
        clock.until("2026-12-05T02:29:59Z");
        assertNull(controls.compareWithProvider());
        clock.until("2026-12-05T02:30:00Z");
        assertEquals(0, controls.compareWithProvider().gaps());
        assertEquals(3, days("ok"));
        assertNull(controls.compareWithProvider());
        // Nothing for nine days: the next one goes back to a day before the last.
        clock.until("2026-12-14T12:00:00Z");
        assertNotNull(controls.compareWithProvider());
        assertEquals(10, days("ok"));
    }

    @Test void eachKindOfDifferenceIsFoundToldAndClosedByTheFounderOnly() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF), marketing = member(founder, AMINA, StaffPost.MARKETING, CHEF);
        UUID person = signUp(PAUL).account;
        mailbox.sent.clear();
        for (int i = 0; i < 3; i++) saspay.add(deposit(person, 1_000, "succeeded", 200), true, SUCCEEDED, 1_000L, 200);

        String strangeIn = UUID.randomUUID().toString(), strangeOut = UUID.randomUUID().toString();
        saspay.add(strangeIn, true, SUCCEEDED, 10_000L, 100);
        saspay.add(strangeOut, false, SUCCEEDED, 70_000L, 100);
        saspay.unreadable.add(strangeOut); // the list is enough for an operation that is not ours
        String lost = deposit(person, 4_000, "failed", 110), invented = deposit(person, 200_000, "succeeded", 111);
        saspay.add(lost, true, SUCCEEDED, 4_000L, 110);
        String refusedThere = deposit(person, 6_000, "succeeded", 112), less = deposit(person, 5_000, "succeeded", 113);
        saspay.add(refusedThere, true, FAILED, 6_000L, 112);
        saspay.add(less, true, SUCCEEDED, 500L, 113);
        String twice = withdrawal(person, 8_000, "failed", 114), neverSent = withdrawal(person, 9_000, "succeeded", 115), more = withdrawal(person, 2_000, "succeeded", 116);
        saspay.add(twice, false, SUCCEEDED, 8_000L, 114);
        saspay.add(neverSent, false, FAILED, 9_000L, 115);
        saspay.add(more, false, SUCCEEDED, 20_000L, 116);
        // Written straight in the ledger, without any payment.
        String bare = "payment:" + UUID.randomUUID();
        Ledger.post(jdbc, gate, bare, ago(117), List.of(new Ledger.Line("provider:saspay", Ledger.account(person.toString()), 77_000)));

        assertEquals(10, controls.compareWithProvider().gaps());
        var found = new TreeMap<String, String>();
        var view = controls.controls(finances.person.token, client, finances.adminToken);
        for (var gap : view.gaps()) found.put(gap.reference(), gap.kind() + " " + gap.oursXaf() + "/" + gap.theirsXaf());
        assertEquals(new TreeMap<>(Map.of(strangeIn, "UNKNOWN_IN null/10000", strangeOut, "UNKNOWN_OUT null/70000", lost, "RECEIVED_NOT_CREDITED 0/4000",
                invented, "CREDITED_NOT_RECEIVED 200000/null", refusedThere, "CREDITED_NOT_RECEIVED 6000/6000", less, "AMOUNT_DIFFERS 5000/500",
                twice, "SENT_AND_GIVEN_BACK 8000/8000", neverSent, "MARKED_SENT_NOT_SENT 9000/9000", more, "AMOUNT_DIFFERS 2000/20000",
                bare, "LEDGER_WITHOUT_OPERATION 77000/null")), found);
        assertEquals(10, view.openGaps());
        assertFalse(view.mayDecide());
        assertFalse(view.withdrawalsPaused(), "a difference stops nothing");

        // Told once, to the founder, without any name, number or reference.
        assertEquals(1, mailbox.sent.size());
        assertEquals(Set.of(FOUNDER), mailbox.recipients());
        assertEquals("10 écarts avec SasPay à regarder", mailbox.last().subject());
        for (String secret : List.of(strangeIn, lost, "237", "@", "70 000", "70000")) assertFalse(mailbox.last().text().contains(secret), secret);

        // The same differences the next night: neither written nor told again.
        clock.until("2026-12-05T02:31:00Z");
        founder = again(founder);
        Staff boss = founder;
        assertEquals(0, controls.compareWithProvider().gaps());
        assertEquals(1, mailbox.sent.size());

        // Only the super administrator closes one, with a reason; it never comes back.
        Staff accountant = again(finances), seller = again(marketing);
        UUID first = view.gaps().stream().filter(gap -> strangeIn.equals(gap.reference())).findFirst().orElseThrow().id();
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> close(accountant, first, "VERIFIE_SASPAY"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> controls.controls(seller.person.token, client, seller.adminToken));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> controls.ask(seller.person.token, client, seller.adminToken));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> close(boss, first, "pas un code"));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> close(boss, UUID.randomUUID(), "VERIFIE_SASPAY"));
        assertEquals(9, close(boss, first, "VERIFIE_SASPAY").openGaps());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> close(boss, first, "VERIFIE_SASPAY"));
        assertEquals(1, audits("PROVIDER_GAP_CLOSED", boss.person.account, first.toString()));
        controls.ask(accountant.person.token, client, accountant.adminToken);
        assertTrue(controls.controls(accountant.person.token, client, accountant.adminToken).running());
        assertEquals(0, controls.compareWithProvider().gaps(), "asked by hand, without waiting for the night");
        assertNotNull(controls.watchHistory().check());
        assertFalse(controls.controls(accountant.person.token, client, accountant.adminToken).running());
        assertEquals(9, controls.controls(accountant.person.token, client, accountant.adminToken).openGaps());
    }

    /** « À vérifier » written by hand on money already counted, and hundreds of comparisons that never took place. */
    @Test void nothingWrittenByHandHidesADifferenceNorTheLastRealComparison() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 3; i++) saspay.add(deposit(person, 1_000, "succeeded", 200), true, SUCCEEDED, 1_000L, 200);
        assertEquals(0, controls.compareWithProvider().gaps());
        Instant real = controls.controls(founder.person.token, client, founder.adminToken).comparedAt();
        assertNotNull(real);
        for (int i = 0; i < 450; i++) jdbc.update("INSERT INTO provider_check (gate_hash,provider,from_at,to_at,state,operations,new_gaps,finished_at) "
                + "VALUES (?,'saspay','2026-01-01','2100-01-01','ok',9,0,'2100-01-01')", gate);
        assertEquals(real, controls.controls(founder.person.token, client, founder.adminToken).comparedAt());

        String invented = deposit(person, 200_000, "succeeded", 111), waiting = deposit(person, 7_000, "pending", 112);
        change("UPDATE payment SET state='review' WHERE gate_hash=? AND provider_reference=?", gate, invented);
        change("UPDATE payment SET state='review' WHERE gate_hash=? AND provider_reference=?", gate, waiting); // a real one, already in front of finances
        saspay.add(waiting, true, SUCCEEDED, 6_500L, 112);
        clock.until("2026-12-05T02:31:00Z");
        assertEquals(1, controls.compareWithProvider().gaps());
        Staff boss = again(founder);
        var gap = controls.controls(boss.person.token, client, boss.adminToken).gaps().getFirst();
        assertEquals("CREDITED_NOT_RECEIVED " + invented, gap.kind() + " " + gap.reference());
    }

    /** The list is a little late or wrong about one of ours: asked again alone, the provider agrees. */
    @Test void aDifferenceThatIsNoLongerThereWhenAskedAgainIsNotOne() throws Exception {
        UUID person = signUp(PAUL).account;
        for (int i = 0; i < 2; i++) saspay.add(deposit(person, 1_000, "succeeded", 200), true, SUCCEEDED, 1_000L, 200);
        String late = deposit(person, 5_000, "succeeded", 70), missing = deposit(person, 6_000, "succeeded", 100), sent = withdrawal(person, 2_000, "succeeded", 100);
        saspay.add(late, true, PaymentProvider.State.PENDING, 5_000L, 70);
        saspay.truth.put(late, new PaymentProvider.Status(SUCCEEDED, 5_000L, "XAF"));
        saspay.truth.put(missing, new PaymentProvider.Status(SUCCEEDED, 6_000L, "XAF"));
        saspay.truth.put(sent, new PaymentProvider.Status(SUCCEEDED, 2_000L, "XAF"));
        assertEquals(new ProviderReconciliation.Result(3, 0, true), controls.compareWithProvider());
    }

    /** Half a list, or a list of something else, accuses nobody; two nights of silence are told. */
    @Test void aComparisonThatCannotBeMadeWritesNoDifferenceAndIsToldWhenItLasts() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        mailbox.sent.clear();
        for (int i = 0; i < 5; i++) saspay.add(UUID.randomUUID().toString(), true, SUCCEEDED, 1_000L, 200);
        saspay.silentAfter = 1;
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> controls.compareWithProvider());
        assertNull(controls.compareWithProvider(), "not again before fifteen minutes");
        clock.advance(900);
        saspay.silentAfter = Integer.MAX_VALUE;
        String ours = deposit(person, 6_000, "succeeded", 100);
        saspay.truth.put(ours, new PaymentProvider.Status(SUCCEEDED, 6_000L, "XAF"));
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> controls.compareWithProvider(), "the list names other things than our payments");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM provider_gap WHERE gate_hash=?", Integer.class, gate));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM provider_check WHERE gate_hash=? AND state='failed'", Integer.class, gate));
        assertNull(controls.controls(founder.person.token, client, founder.adminToken).comparedAt());

        saspay.silentAfter = 0;
        clock.advance(48 * 3600);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> controls.compareWithProvider());
        assertTrue(mailbox.sent.isEmpty());
        clock.advance(3600);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> controls.compareWithProvider());
        assertNull(controls.compareWithProvider());
        assertEquals(1, mailbox.sent.size());
        assertEquals("La comparaison avec SasPay ne se fait plus", mailbox.last().subject());
        Staff later = again(founder);
        assertTrue(controls.controls(later.person.token, client, later.adminToken).comparisonLate());
    }

    /** A provider that lists nothing (the trial payments of a computer): no comparison, no alarm, and the page says so. */
    @Test void withoutAListThereIsNoComparison() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        mailbox.sent.clear();
        saspay.lists = false;
        assertNull(controls.compareWithProvider());
        clock.advance(10 * 24 * 3600);
        assertNull(controls.compareWithProvider());
        Staff later = again(founder);
        var view = controls.ask(later.person.token, client, later.adminToken);
        assertFalse(view.comparable() || view.comparisonLate());
        assertTrue(view.running(), "the history only");
        controls.watchHistory();
        assertFalse(controls.controls(later.person.token, client, later.adminToken).running());
        assertTrue(mailbox.sent.isEmpty());
    }

    @Test void aHistoryTouchedIsToldEveryThreeHoursAndOnlyTheFounderReopensTheWithdrawals() {
        Staff founder = staff(signUp(FOUNDER));
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF);
        UUID person = signUp(PAUL).account;
        deposit(person, 5_000, "succeeded", 1);
        mailbox.sent.clear();
        var quiet = controls.watchHistory();
        assertEquals(new MoneyControls.History(new LedgerGuard.Check(1, 0, null), false, false), quiet);
        assertNull(controls.watchHistory().check(), "once an hour");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> reopen(founder, "undo", "VERIFIE_FONDATEUR"));

        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,?,?,?,?)", gate,
                "referral:" + UUID.randomUUID(), Ledger.REVENUE, Ledger.account(person.toString()), 900_000, sql(clock.instant()));
        assertFalse(controls.watchHistory().paused());
        clock.advance(3600);
        var alarmed = controls.watchHistory();
        assertTrue(alarmed.paused() && alarmed.told() && alarmed.check().suspicions() == 1);
        assertEquals(Set.of(FOUNDER), mailbox.recipients());
        assertEquals("Alerte : l’historique de l’argent a été modifié", mailbox.last().subject());
        assertTrue(mailbox.last().text().contains("tous les retraits sont arrêtés"));
        assertFalse(mailbox.last().text().contains("900"));
        clock.advance(3 * 3600 - 1);
        assertFalse(controls.watchHistory().told());
        clock.advance(1);
        assertTrue(controls.watchHistory().told(), "every three hours until he has looked");

        Staff boss = again(founder), accountant = again(finances);
        var seen = controls.controls(accountant.person.token, client, accountant.adminToken);
        assertTrue(seen.withdrawalsPaused());
        assertEquals(900_000L, seen.alarms().getFirst().amountXaf());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> reopen(accountant, "keep", "VERIFIE_FINANCES"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> reopen(boss, "erase", "VERIFIE_FONDATEUR"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> reopen(boss, "undo", null));
        for (String read : Arrays.asList(null, "", "-1", "01", "900 000", "9".repeat(19))) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> controls.reopen(boss.person.token, client, boss.adminToken, "undo", read, seen.lastAlarm(),
                    "VERIFIE_FONDATEUR"), read);
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> controls.reopen(boss.person.token, client, boss.adminToken, "undo", "900000", read,
                    "VERIFIE_FONDATEUR"), read);
        }
        assertEquals(900_000L, seen.forgedXaf());
        assertAdmin(AdminException.Code.AMOUNT_CHANGED, () -> controls.reopen(boss.person.token, client, boss.adminToken, "keep", "5", seen.lastAlarm(), "VERIFIE_FONDATEUR"),
                "what they read is no longer what waits");
        assertAdmin(AdminException.Code.AMOUNT_CHANGED, () -> controls.reopen(boss.person.token, client, boss.adminToken, "keep", "900000", "0",
                "VERIFIE_FONDATEUR"), "nor are the alarms");
        assertTrue(guard.paused());
        assertFalse(reopen(boss, "undo", "VERIFIE_FONDATEUR").withdrawalsPaused());
        assertEquals(5_000, Ledger.balance(jdbc, gate, Ledger.account(person.toString())));
        assertEquals(1, audits("WITHDRAWALS_REOPENED", boss.person.account, "UNDO_1"));

        // A new attempt is told at once, without waiting for the three hours of the first one.
        int before = mailbox.sent.size();
        assertFalse(controls.watchHistory().paused());
        jdbc.update("UPDATE ledger_entry SET amount_xaf=6000 WHERE gate_hash=? AND amount_xaf=5000", gate);
        clock.advance(3600);
        assertTrue(controls.watchHistory().told());
        assertEquals(before + 1, mailbox.sent.size());
    }

    /** At 03:30 a checkpoint, once, also after a restart during the night. */
    @Test void eachNightWritesOneCheckpoint() {
        signUp(PAUL);
        for (int i = 0; i < 25; i++) { controls.watchHistory(); clock.advance(30); }
        assertEquals(1, checkpoints());
        clock.until("2026-12-05T02:20:00Z");
        controls.watchHistory();
        clock.until("2026-12-05T02:30:00Z");
        assertEquals(2, controls.watchHistory().check().checkpoint());
        clock.advance(30);
        assertNull(controls.watchHistory().check());
        // The next night the server had just been started again: ten minutes later, once its lines are settled.
        clock.until("2026-12-06T02:30:00Z");
        controls = restarted.get();
        assertNull(controls.watchHistory().check().checkpoint());
        clock.advance(600);
        assertEquals(3, controls.watchHistory().check().checkpoint());
        assertEquals(3, checkpoints());
    }

    // ---- Somebody who holds the access to the database, and nothing else, gives themself the administration ----

    /** Rights written by hand, taken back ones put again, an accomplice's post: none opens anything. */
    @Test void aRightWrittenByHandOpensNothing() {
        Staff founder = staff(signUp(FOUNDER));
        Staff finances = member(founder, BRUNO, StaffPost.FINANCES, CHEF), marketing = member(founder, AMINA, StaffPost.MARKETING, MEMBRE);
        for (String function : List.of("HABILITATIONS", "FINANCE")) {
            change("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,UUID(),?,?,?,'bootstrap','bootstrap')",
                    gate, marketing.person.account.toString(), function, sql(clock.instant()));
        }
        // Their own genuine right, with another function and another person: the seal covers both.
        change("UPDATE admin_grant SET admin_function='HABILITATIONS' WHERE gate_hash=? AND account_id=? AND admin_function='FINANCE'", gate,
                finances.person.account.toString());
        change("UPDATE admin_staff_post SET post='SUPPLEANT',post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, marketing.person.account.toString());
        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,?,?,900000,?)", gate,
                "referral-bonus:" + UUID.randomUUID(), Ledger.REVENUE, Ledger.account(marketing.person.account.toString()), sql(clock.instant()));
        clock.advance(3600);
        assertTrue(controls.watchHistory().paused());
        Staff seller = again(marketing);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> reopen(seller, "keep", "VERIFIE_FONDATEUR"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> controls.controls(seller.person.token, client, seller.adminToken));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> team.invite(seller.person.token, client, seller.adminToken, DENIS, StaffPost.FINANCES, MEMBRE));
        Staff accountant = again(finances);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> reopen(accountant, "keep", "VERIFIE_FONDATEUR"));

        // Removed from the team by the founder, then put back by hand.
        Staff boss = again(founder);
        String chief = finances.person.account.toString();
        var post = jdbc.queryForMap("SELECT * FROM admin_staff_post WHERE gate_hash=? AND account_id=?", gate, chief);
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, chief));
        team.remove(boss.person.token, client, boss.adminToken, finances.person.account);
        change("INSERT INTO admin_staff_post (" + String.join(",", post.keySet()) + ") VALUES (" + String.join(",", java.util.Collections.nCopies(post.size(), "?"))
                + ")", post.values().toArray());
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, chief), "the post they had, exactly as it was");
        assertTrue(jdbc.update("UPDATE admin_grant SET revoked_at=NULL,revoked_by=NULL,revoke_reason=NULL WHERE gate_hash=? AND account_id=?", gate,
                finances.person.account.toString()) > 0);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(accountant.person.token, client));
        assertTrue(guard.paused());
        assertFalse(reopen(boss, "undo", "VERIFIE_FONDATEUR").withdrawalsPaused());
        assertEquals("Les retraits sont rouverts", mailbox.last().subject(), "and the founder is told, whoever did it");
        assertEquals(FOUNDER, mailbox.last().to());
    }

    /** The founder's address, an invitation, the authenticator, a session: each one copied or replaced in the database. */
    @Test void nobodyBecomesTheFounderThroughTheDatabase() {
        Person thief = signUp(PAUL);
        // Before the founder has an account, or after: the address must have been proven to the server.
        String founderMac = admin.sessions().emailLookupHash(FOUNDER);
        String own = jdbc.queryForObject("SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, thief.account.toString());
        change("UPDATE identity_account SET email_lookup_mac=? WHERE gate_hash=? AND id=?", founderMac, gate, thief.account.toString());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(thief.token, client));
        change("UPDATE identity_account SET email_lookup_mac=? WHERE gate_hash=? AND id=?", own, gate, thief.account.toString());

        // An invitation nobody sent, in the name of the founder.
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CARINE, StaffPost.SUPPLEANT, CHEF);
        change("INSERT INTO admin_invitation (gate_hash,id,email_mac,email_cipher,key_id,post,post_level,invited_by,created_at,expires_at,state,open_marker) "
                + "SELECT gate_hash,UUID(),?,email_cipher,key_id,post,post_level,invited_by,created_at,expires_at,state,open_marker FROM admin_invitation WHERE gate_hash=?",
                own, gate);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(thief.token, client));
        // The real one, sent to somebody else.
        change("DELETE FROM admin_invitation WHERE gate_hash=? AND email_mac=?", gate, own);
        change("UPDATE admin_invitation SET email_mac=? WHERE gate_hash=? AND email_mac<>?", own, gate, own);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(thief.token, client));

        // Signed in as the founder, whatever the way (their password can be replaced too): still without the authenticator.
        Staff seller = member(founder, DENIS, StaffPost.MARKETING, MEMBRE);
        change("DELETE FROM admin_totp WHERE gate_hash=? AND account_id=?", gate, founder.person.account.toString());
        assertAdmin(AdminException.Code.ALREADY_ENROLLED, () -> admin.enroll(founder.person.token, client), "no second authenticator without the server");

        // A real administrative session of their own, given to the founder's account.
        assertNotNull(admin.authenticate(seller.person.token, client, seller.adminToken));
        change("UPDATE admin_session s JOIN admin_session f ON f.gate_hash=s.gate_hash AND f.account_id=? AND f.ended_at IS NULL "
                + "SET s.account_id=f.account_id,s.base_session_id=f.base_session_id WHERE s.gate_hash=? AND s.account_id=? AND s.ended_at IS NULL",
                founder.person.account.toString(), gate, seller.person.account.toString());
        assertAdmin(AdminException.Code.INVALID_ADMIN_SESSION, () -> controls.controls(founder.person.token, client, seller.adminToken));

        // The person who holds the server gives a new start: one new authenticator, once.
        admin.resetSecondFactor(founder.person.account);
        clock.advance(31);
        try (SessionGrant grant = emails.signIn(FOUNDER, PASSWORD, client)) {
            Staff back = staff(new Person(grant.token().clone(), grant.accountId()));
            assertNotNull(controls.controls(back.person.token, client, back.adminToken));
            assertAdmin(AdminException.Code.ALREADY_ENROLLED, () -> admin.enroll(back.person.token, client));
        }
    }

    /** The lock of the authenticator erased after each series of wrong codes: thirty an hour, whatever the database says. */
    @Test void wrongCodesAreCountedByTheServerToo() {
        Staff founder = staff(signUp(FOUNDER));
        int tried = 0;
        AdminException.Code answer = AdminException.Code.INVALID_SECOND_FACTOR;
        while (answer == AdminException.Code.INVALID_SECOND_FACTOR && tried < 100) {
            clock.advance(1);
            jdbc.update("UPDATE admin_totp SET failures=0,failure_window_start=NULL,locked_until=NULL,last_step=0 WHERE gate_hash=?", gate);
            answer = assertThrows(AdminException.class, () -> admin.open(founder.person.token, client, "000000")).code();
            tried++;
        }
        assertEquals(AdminException.Code.LOCKED, answer);
        assertEquals(31, tried);
        jdbc.update("UPDATE admin_totp SET failures=0,failure_window_start=NULL,locked_until=NULL,last_step=0 WHERE gate_hash=?", gate);
        assertAdmin(AdminException.Code.LOCKED, () -> admin.open(founder.person.token, client, current(founder.secret)), "not even the right one");
        clock.advance(3600);
        try (var grant = admin.open(founder.person.token, client, current(founder.secret))) { assertNotNull(grant); }
    }

    /** The messages to the founder pushed back to 2100, his rights taken away, a difference closed in advance. */
    @Test void theFounderIsToldWhateverTheDatabaseSays() throws Exception {
        staff(signUp(FOUNDER));
        UUID person = signUp(PAUL).account;
        mailbox.sent.clear();
        for (int i = 0; i < 3; i++) saspay.add(deposit(person, 1_000, "succeeded", 200), true, SUCCEEDED, 1_000L, 200);
        jdbc.update("UPDATE admin_grant SET revoked_at=?,revoked_by='x',revoke_reason='X' WHERE gate_hash=?", sql(clock.instant()), gate);
        for (String kind : List.of("LEDGER_ALARM", "PROVIDER_GAPS")) {
            change("INSERT INTO founder_notice (gate_hash,kind,last_sent_at) VALUES (?,?,'2100-01-01')", gate, kind);
        }
        // Money never received, whose difference is already there and closed; and a comparison said to be done until 2100.
        String invented = deposit(person, 300_000, "succeeded", 100);
        change("INSERT INTO provider_gap (gate_hash,id,provider,kind,reference,item_kind,item_id,ours_xaf,occurred_at,found_at,closed_at,closed_by,close_reason) "
                + "SELECT gate_hash,UUID(),'saspay','CREDITED_NOT_RECEIVED',provider_reference,'payment',id,charged_xaf,created_at,?,?,'x','VU' FROM payment "
                + "WHERE gate_hash=? AND provider_reference=?", sql(clock.instant()), sql(clock.instant()), gate, invented);
        change("INSERT INTO provider_check (gate_hash,provider,from_at,to_at,state,operations,new_gaps,finished_at) VALUES (?,'saspay','2026-01-01','2100-01-01','ok',9,0,'2100-01-01')",
                gate);
        assertNotNull(controls.compareWithProvider(), "the comparison is made all the same");
        assertEquals(1, mailbox.sent.size());
        assertEquals(FOUNDER, mailbox.last().to());
        assertEquals("1 écart avec SasPay à regarder", mailbox.last().subject());

        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,?,?,900000,?)", gate,
                "referral-bonus:" + UUID.randomUUID(), Ledger.REVENUE, Ledger.account(person.toString()), sql(clock.instant()));
        assertTrue(controls.watchHistory().told());
        assertEquals("Alerte : l’historique de l’argent a été modifié", mailbox.last().subject());
    }

    private void change(String sql, Object... arguments) { assertEquals(1, jdbc.update(sql, arguments), sql); }

    // ---- Money ----

    private static final PaymentProvider.State SUCCEEDED = PaymentProvider.State.SUCCEEDED, FAILED = PaymentProvider.State.FAILED;
    private Instant ago(int minutes) { return clock.instant().minusSeconds(minutes * 60L); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    /** A deposit as PaymentService writes it, with its line of the ledger when it succeeded; gives the provider's reference. */
    private String deposit(UUID account, long amount, String state, int minutesAgo) {
        String id = UUID.randomUUID().toString(), reference = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,"
                + "provider_reference,request_mac,created_at) VALUES (?,?,?,'topup','cm.mtn',?,?,0,0,?,'saspay',?,?,?)", gate, id, account.toString(), amount, amount,
                state, reference, (id + id).replace("-", ""), sql(ago(minutesAgo)));
        seal(MoneySeals.Kind.PAYMENT, id);
        seal(MoneySeals.Kind.PAYMENT_REFERENCE, id);
        if ("succeeded".equals(state)) Ledger.post(jdbc, gate, "payment:" + id, ago(minutesAgo - 1),
                List.of(new Ledger.Line("provider:saspay", Ledger.account(account.toString()), amount)));
        return reference;
    }
    private String withdrawal(UUID account, long amount, String state, int minutesAgo) {
        String id = UUID.randomUUID().toString(), reference = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO withdrawal (gate_hash,id,account_id,method,amount_xaf,fee_xaf,state,provider,provider_reference,phone_cipher,key_id,request_mac,"
                + "created_at) VALUES (?,?,?,'cm.mtn',?,100,?,'saspay',?,?,'local-1',?,?)", gate, id, account.toString(), amount, state, reference, new byte[40],
                (id + id).replace("-", ""), sql(ago(minutesAgo)));
        seal(MoneySeals.Kind.WITHDRAWAL_REFERENCE, id);
        return reference;
    }
    private void seal(MoneySeals.Kind kind, String id) { MoneySeals.seal(jdbc, gate, kind, id); }
    private long days(String state) {
        return jdbc.queryForObject("SELECT TIMESTAMPDIFF(DAY,from_at,to_at) FROM provider_check WHERE gate_hash=? AND state=? ORDER BY id DESC LIMIT 1", Long.class, gate, state);
    }
    private int checkpoints() { return jdbc.queryForObject("SELECT COUNT(*) FROM ledger_checkpoint WHERE gate_hash=?", Integer.class, gate); }
    private MoneyControls.Controls close(Staff by, UUID gap, String reason) { return controls.closeGap(by.person.token, client, by.adminToken, gap, reason); }
    private MoneyControls.Controls reopen(Staff by, String lines, String reason) {
        return controls.reopen(by.person.token, client, by.adminToken, lines, String.valueOf(guard.state().forgedXaf()), String.valueOf(guard.state().lastAlarm()), reason);
    }
    /** The same person hours later: signed in again, second factor again. */
    private Staff again(Staff before) {
        String email = emailOf.get(before.person.account);
        clock.advance(31);
        try (SessionGrant grant = emails.signIn(email, PASSWORD, client)) {
            Person person = new Person(grant.token().clone(), grant.accountId());
            return new Staff(person, before.secret, reopen(person, before.secret));
        }
    }
    /** The provider's side, in memory: two operations a page. */
    private static final class Listed implements PaymentProvider {
        final List<Operation> listed = new ArrayList<>();
        final Map<String, Status> truth = new LinkedHashMap<>();
        final Set<String> unreadable = new java.util.HashSet<>();
        boolean lists = true;
        int pages, silentAfter = Integer.MAX_VALUE;
        private MutableClock clock;
        void add(String reference, boolean incoming, State state, Long amount, int minutesAgo) {
            listed.add(new Operation(reference, incoming, state, amount, clock.instant().minusSeconds(minutesAgo * 60L)));
            truth.put(reference, new Status(state, amount, "XAF"));
        }
        @Override public String name() { return "saspay"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) { throw new AssertionError("MONEY"); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) { throw new AssertionError("MONEY"); }
        @Override public Status payment(String reference) throws ProviderUnavailable {
            if (unreadable.contains(reference)) throw new ProviderUnavailable("UNREADABLE");
            return truth.getOrDefault(reference, new Status(State.PENDING, null, null));
        }
        @Override public Status transfer(String reference) throws ProviderUnavailable { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
        @Override public Operations operations(Instant from, Instant to, String next) throws ProviderUnavailable {
            if (!lists) return null;
            int start = next == null ? 0 : Integer.parseInt(next);
            if (start / 2 >= silentAfter) throw new ProviderUnavailable("SILENT");
            pages++;
            var all = listed.stream().filter(one -> !one.createdAt().isBefore(from) && !one.createdAt().isAfter(to)).toList();
            int end = Math.min(start + 2, all.size());
            return new Operations(all.subList(Math.min(start, end), end), end < all.size() ? "" + end : null);
        }
    }

    // ---- People ----

    /** Invited by the founder, accepted, second factor active, session open. */
    private Staff member(Staff founder, String email, StaffPost post, StaffPost.Level level) {
        team.invite(founder.person.token, client, founder.adminToken, email, post, level);
        Person person = signUp(email);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(person.token, client, "123456"));
        return staff(person);
    }
    private int audits(String event, UUID actor, String object) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? AND object_ref=?", Integer.class, event,
                actor.toString(), object);
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) {
            emailOf.put(grant.accountId(), email);
            return new Person(grant.token().clone(), grant.accountId());
        }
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
        void until(String moment) { assertTrue(Instant.parse(moment).isAfter(time.get()), moment); time.set(Instant.parse(moment)); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
