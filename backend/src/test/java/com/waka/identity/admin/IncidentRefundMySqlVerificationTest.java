package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentService;
import com.waka.finance.PromotionService;
import com.waka.geo.GeoPoint;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VehiclePhotoService;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.PersistentIncidentService;
import com.waka.mobility.incident.PersistentIncidentService.IncidentView;
import com.waka.mobility.incident.PersistentIncidentService.RefundItem;
import com.waka.mobility.incident.PersistentIncidentService.RefundOutcome;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralBonuses;
import com.waka.referrals.ReferralPayouts;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.text.Normalizer;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.EnumSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

import static org.junit.jupiter.api.Assertions.*;

/**
 * E1 and E5 (founder, 5 December 2026) on the real MySQL: problems on city rides reported by either party, the four
 * rules of a payment dispute, the global limit, refund decisions bounded by what the client paid, and FINANCE crediting
 * from the driver's earnings up to his share (Ouimoon for the rest) or refusing, once, never by the agent who decided.
 * At 3 000 m (R04): shared 1 place 315 F (driver 274 F), VIP 3 938 F (driver 3 425 F); a voyage seat at 6 000 F gives
 * the driver 5 400 F at boarding.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class IncidentRefundMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private static final String DISPUTE = "Le chauffeur a fait un long détour et la course m'a été comptée deux fois.";
    @TempDir Path storage;
    private final Map<UUID, byte[]> totpSecrets = new ConcurrentHashMap<>();
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private VehiclePhotoService photos;
    private PersistentDriverApplicationService applications;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private PersistentQuoteService quotes;
    private PersistentRideService rides;
    private PaymentService pay;
    private PersistentVoyageService voyages;
    private PersistentIncidentService incidents;
    private PersistentReferralService referrals;
    private DataSourceTransactionManager manager;
    /** The payout run has its own clock, so the people's sessions keep theirs. */
    private MutableClock payoutClock;
    private ReferralPayouts payouts;
    private String gate, otpGate;
    private byte[] jpeg;
    private LocalDate nextYear;
    /** The founder: every function, ASSISTANCE included. */
    private Login odile;
    private char[] odileAdmin;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[21][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "cle-1", random),
                new AdminPolicy(Duration.ofSeconds(900), Duration.ofSeconds(3600), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        var admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "cle-1", random);
        var store = new PrivateFileStore(storage, keys[7], keys[8], "cle-1", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, "launch-v1",
                (a, b) -> new BigDecimal("3000"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, new FakeProvider(), new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        incidents = new PersistentIncidentService(sessions, admin, jdbc, new ProfileCrypto(keys[17], keys[18], "cle-1", random), clock);
        referrals = new PersistentReferralService(sessions, jdbc, random, clock);
        payoutClock = new MutableClock();
        payouts = new ReferralPayouts(jdbc, manager, gate, payoutClock);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                for (String table : List.of("staff_notice", "driver_piece_review", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "refund_request", "incident_message", "incident", "voyage_request_match", "voyage_request",
                        "ride_alert_round", "driver_alert_sent", "driver_alert_area", "driver_alert_setting", "push_device", "notification_preference",
                        "ledger_entry", "promotion_use", "promotion_claim", "promotion_code_failure", "promotion", "withdrawal", "payment",
                        "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence",
                        "referral_attempt", "referral_link", "referral_code", "voyage_reservation", "voyage_price", "voyage_stop", "voyage",
                        "admission_declaration", "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision",
                        "driver_document", "vehicle_photo", "driver_application_command", "driver_application", "platform_setting_change",
                        "platform_setting", "founder_notice", "admin_session", "admin_totp", "admin_grant", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account",
                        "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
            if (jdbc != null && otpGate != null) {
                jdbc.update("DELETE FROM otp_verification WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_rate_event WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_challenge WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_gate WHERE gate_hash=?", otpGate);
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
            if (gateway != null && gateway.code != null) Arrays.fill(gateway.code, '\0');
        }
    }

    // ---- Founder, 6 December 2026: referral bonuses held, paid the next day at 04:00 (« Tout le jour versé à 4 h »),
    // cancelled or taken back after a full refund ----

    /**
     * VIP at 3 000 m: 3 938 F, bonuses 100 F (the client's referrer) and 50 F (the driver's), held at the ride's end and
     * paid the next day at 04:00 in Douala once its dispute is decided without a refund. The client contests and is
     * refunded in full later: each paid bonus goes back to Ouimoon's revenue within what the referrer's earnings hold now.
     * Brice withdrew 70 F of his 100 F, so 30 F come back and Ouimoon loses 70 F, written to the audit journal with its
     * amount; he owes nothing, and his referral screen counts the 70 F he keeps (review 7, L6).
     */
    @Test void aFullRefundAfterThePayoutTakesBackWithinTheEarningsAndOuimoonBearsTheRest() {
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        long creditBeforeRide = credit(aminata), revenueBeforeRide = revenue();
        UUID vip = finished(aminata, jean, Mode.VIP, 1);
        assertEquals(3425, earnings(jean));
        assertEquals(List.of("100:HELD", "50:HELD"), List.of(bonus(vip, brice), bonus(vip, chantal)));
        assertEquals(0, earnings(brice) + earnings(chantal));
        assertEquals(revenueBeforeRide + 513, revenue(), "the whole commission until the bonuses are paid");

        // Disputed then decided without a refund the same day: paid the next day at 04:00, from Ouimoon's revenue.
        IncidentView dispute = report(aminata, "ride", vip, "payment", DISPUTE, true);
        assertEquals(0, payAt(payout()).paid(), "an open dispute holds them");
        noAction(dispute);
        assertEquals(2, payAt(payout()).paid());
        assertEquals(100, earnings(brice));
        assertEquals(50, earnings(chantal));
        assertEquals(revenueBeforeRide + 363, revenue());
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 100, 1, 0, next(), 4),
                referrals.mine(brice.token, brice.client));
        // Test data: Brice already withdrew 70 F (a line out of his earnings, as a withdrawal leaves them).
        Ledger.post(jdbc, gate, "withdrawal:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line(Ledger.earnings(brice.account.toString()), "payout:fake", 70)));

        // She contests; the whole price is refunded, the driver at fault, and FINANCE credits it.
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Le détour n'a pas été pris en compte.");
        decide(dispute, queued(dispute.incidentId()).version(), 3938L, "driver");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        UUID key = UUID.randomUUID();
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, item.refundId(), 1).state());

        String brices = Ledger.earnings(brice.account.toString()), chantals = Ledger.earnings(chantal.account.toString());
        assertEquals(Set.of(brices + ">" + Ledger.REVENUE + "=30", chantals + ">" + Ledger.REVENUE + "=50"),
                Set.copyOf(journal(ReferralBonuses.REVERSAL_JOURNAL + vip)), "one journal, at most what each one's earnings hold");
        assertEquals(0, earnings(brice), "never below zero: he owes nothing");
        assertEquals(0, earnings(chantal));
        assertEquals("30:70", takenBack(vip, brice), "taken back and lost, on the bonus");
        assertEquals("50:0", takenBack(vip, chantal));
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='REFERRAL_TAKE_BACK_SHORT' AND reason_code='UNRECOVERED_70_XAF' "
                + "AND outcome='LOSS' AND actor_scope='FINANCE' AND actor_ref='" + marcelle.account + "' AND object_type='referral_bonus' "
                + "AND object_ref=(SELECT id FROM referral_bonus WHERE gate_hash=? AND ride_id='" + vip + "' AND beneficiary_account_id='" + brice.account + "')"),
                "Ouimoon's loss, with its amount");
        assertEquals(1, shortfalls(), "nothing lost on Chantal's");
        // Every franc: the client got back what she paid, the driver's share and the commission went to it, 80 F came back.
        assertEquals(creditBeforeRide, credit(aminata));
        assertEquals(0, earnings(jean), "his whole share went to the refund");
        assertEquals(revenueBeforeRide - 70, revenue(), "Ouimoon bears what Brice had already withdrawn");
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.hold("ride", vip.toString())));

        // Review 7, L6: the referral screen counts what each one keeps, the paid amount less what came back: Brice keeps
        // 70 F of his bonus, which still counts; Chantal's came back whole. The wallet shows the take-back by the day only.
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 70, 1, 0, next(), 4),
                referrals.mine(brice.token, brice.client));
        assertEquals(0, referrals.mine(chantal.token, chantal.client).bonusesXaf());
        assertEquals(0, referrals.mine(chantal.token, chantal.client).bonusCount());
        var reversal = pay.wallet(brice.token, brice.client).lines().stream().filter(l -> "referral_bonus_reversal".equals(l.kind())).toList();
        assertEquals(List.of(new PaymentService.WalletLine(ReferralBonuses.day(clock.instant()), "earnings", -30, "referral_bonus_reversal")), reversal);
        assertTrue(pay.wallet(jean.token, jean.client).lines().stream().noneMatch(l -> "referral_bonus_reversal".equals(l.kind())));
        assertTrue(pay.wallet(aminata.token, aminata.client).lines().stream().noneMatch(l -> "referral_bonus_reversal".equals(l.kind())));

        // Sent again: the same answer, nothing more taken; nor by a second take-back of the same ride (one journal per ride).
        assertTrue(incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, item.refundId(), 1).idempotentReplay());
        assertTrue(ReferralBonuses.fullRefund(jdbc, gate, vip.toString(), ReferralBonuses.bonusesLocked(jdbc, gate, vip.toString()), clock.instant()).isEmpty());
        var stale = ReferralBonuses.bonusesLocked(jdbc, gate, vip.toString()).stream()
                .map(b -> new ReferralBonuses.Bonus(b.id(), b.beneficiary(), b.amountXaf(), b.state(), false)).toList();
        assertTrue(ReferralBonuses.fullRefund(jdbc, gate, vip.toString(), stale, clock.instant()).isEmpty(), "the ride's journal exists");
        assertEquals(2, journal(ReferralBonuses.REVERSAL_JOURNAL + vip).size());
        assertEquals("30:70", takenBack(vip, brice));
        assertEquals(1, shortfalls());
        assertEquals(0, earnings(brice));
        assertEquals(revenueBeforeRide - 70, revenue());
    }

    /**
     * « Tout le jour versé à 4 h » (founder, 6 December 2026): an open payment dispute holds the ride's bonuses at the
     * 04:00 payout. Ridden on Monday, disputed, decided without a refund on Tuesday at 10:00 in Douala: they wait for
     * Wednesday's 04:00 payout. A payout pays only what was acquired at its own boundary.
     */
    @Test void anOpenDisputeHoldsTheBonusesAndADecisionAfterThePayoutWaitsForTheNextOne() {
        clock.set(Instant.parse("2026-11-02T08:30:00Z"));     // Monday 2 November, 09:30 in Douala
        Login jean = driver(phone(10), "CE 666-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        Instant tuesday = payout();
        assertEquals(Instant.parse("2026-11-03T03:00:00Z"), tuesday, "Tuesday 04:00 in Douala");
        assertEquals(new ReferralPayouts.Run(tuesday, 0, 0, 0), payAt(tuesday), "open at 04:00: held");
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(ride, brice), bonus(ride, chantal)));

        // Tuesday 10:00: the founder signs in again and decides without a refund.
        clock.set(Instant.parse("2026-11-03T09:00:00Z"));
        odile = login(phone(1));
        odileAdmin = openSession(odile);
        assertEquals("decided", noAction(dispute).state());
        assertEquals(0, payAt(Instant.parse("2026-11-03T09:05:00Z")).paid(), "decided after this payout: for the next one");
        assertEquals(0, payAt(Instant.parse("2026-11-04T02:59:59Z")).paid(), "Wednesday, one second before 04:00");
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(ride, brice), bonus(ride, chantal)));
        Instant wednesday = Instant.parse("2026-11-04T03:00:00Z");
        assertEquals(new ReferralPayouts.Run(wednesday, 2, 0, 0), payAt(wednesday));
        assertEquals(List.of("10:PAID", "5:PAID"), List.of(bonus(ride, brice), bonus(ride, chantal)));
        assertEquals(10, earnings(brice));
        assertEquals(5, earnings(chantal));
    }

    /** A refund that leaves something paid cancels nothing: the bonuses wait for FINANCE, then are paid at 04:00. */
    @Test void aPartialRefundCancelsNoBonusWhichIsPaidTheNextDayAt4() {
        Login jean = driver(phone(10), "CE 677-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        decide(dispute, 1, 314L, "none");
        assertEquals(0, payAt(payout()).paid(), "a refund waiting for FINANCE holds them");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1).state());
        assertTrue(journal(ReferralBonuses.REVERSAL_JOURNAL + ride).isEmpty(), "1 F of 315 F still paid: nothing is cancelled");
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(ride, brice), bonus(ride, chantal)));
        assertEquals(2, payAt(payout()).paid());
        assertEquals(10, earnings(brice));
        assertEquals(5, earnings(chantal));
        assertEquals(10, referrals.mine(brice.token, brice.client).bonusesXaf());
        assertEquals(1, referrals.mine(brice.token, brice.client).bonusCount());
        assertTrue(pay.wallet(brice.token, brice.client).lines().stream().noneMatch(l -> "referral_bonus_reversal".equals(l.kind())));
    }

    /**
     * 2 000 F then 1 938 F of 3 938 F: the second approval gives back everything and cancels the bonuses still held, once,
     * with nothing posted (nothing had been paid); they are never paid afterwards.
     */
    @Test void twoRefundsThatTogetherGiveBackEverythingCancelTheHeldBonusesOnce() throws Exception {
        Login jean = driver(phone(10), "CE 688-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2)), thierry = financeAgent(phone(3));
        char[] marcelleAdmin = openSession(marcelle), thierryAdmin = openSession(thierry);
        long creditBeforeRide = credit(aminata), revenueBeforeRide = revenue();
        UUID vip = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", vip, "payment", DISPUTE, true);
        decide(dispute, 1, 2000L, "none");
        RefundItem first = pending(marcelle, marcelleAdmin, dispute.incidentId());
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), first.refundId(), 1);
        assertEquals(List.of("100:HELD", "50:HELD"), List.of(bonus(vip, brice), bonus(vip, chantal)), "1 938 F still paid");

        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Il manque encore le reste du prix.");
        decide(dispute, queued(dispute.incidentId()).version(), 1938L, "none");
        RefundItem second = pending(marcelle, marcelleAdmin, dispute.incidentId());
        List<Object> results = race(
                () -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 1),
                () -> incidents.approve(thierry.token, thierry.client, thierryAdmin, UUID.randomUUID(), second.refundId(), 1));
        assertEquals(1, results.stream().filter(RefundOutcome.class::isInstance).count(), results.toString());
        assertTrue(results.contains(IncidentException.Code.ALREADY_DECIDED), results.toString());

        assertEquals(List.of("100:CANCELLED", "50:CANCELLED"), List.of(bonus(vip, brice), bonus(vip, chantal)));
        assertEquals(2, count("SELECT COUNT(*) FROM referral_bonus WHERE gate_hash=? AND cancel_reason='FULL_REFUND' AND cancelled_at IS NOT NULL"));
        assertTrue(journal(ReferralBonuses.REVERSAL_JOURNAL + vip).isEmpty(), "nothing was paid, nothing to take back");
        assertEquals(0, shortfalls());
        assertEquals(0, payAt(payout()).paid(), "never paid afterwards");
        assertEquals(0, payAt(payout().plus(Duration.ofDays(3))).paid());
        assertEquals(0, earnings(brice));
        assertEquals(0, earnings(chantal));
        assertEquals(3425, earnings(jean), "not at fault: Ouimoon paid both refunds");
        assertEquals(creditBeforeRide, credit(aminata));
        assertEquals(revenueBeforeRide - 3425, revenue(), "513 kept, 3 938 paid back: the driver's share remains Ouimoon's cost");
        var view = referrals.mine(brice.token, brice.client);
        assertEquals(0, view.bonusCount());
        assertEquals(0, view.pendingXaf());
    }

    /**
     * Review 7, M1: a refund decision in progress on the ride holds the dispute's row, then the ride's, until it commits
     * (another connection makes it wait here at its refund request). The 04:00 payout never waits for it: the bonus is
     * tried again at the next run, neither paid nor counted as a failure. Once the decision is committed, the refund
     * waiting for FINANCE holds the bonus.
     */
    @Test void aPayoutNeverWaitsForARefundDecisionInProgressOnTheRide() throws Exception {
        Login jean = driver(phone(10), "CE 711-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        Instant boundary = payout();
        clock.set(boundary.plusSeconds(20));
        odile = login(phone(1));
        odileAdmin = openSession(odile);
        ExecutorService pool = Executors.newSingleThreadExecutor();
        try (Held gap = new Held("SELECT id FROM refund_request WHERE gate_hash=? AND incident_id=? FOR UPDATE", gate, dispute.incidentId().toString())) {
            Future<IncidentView> deciding = pool.submit(() -> decide(dispute, 1, 315L, "none"));
            awaitHeld("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", gate, ride.toString());
            long started = System.nanoTime();
            assertEquals(new ReferralPayouts.Run(boundary, 0, 0, 0), payAt(boundary.plusSeconds(30)), "busy: neither paid nor failed");
            assertTrue(Duration.ofNanos(System.nanoTime() - started).toMillis() < 2_000, "the payout never waits for the decision");
            assertEquals("10:HELD", bonus(ride, brice));
            gap.close();
            assertEquals("decided", deciding.get(10, TimeUnit.SECONDS).state());
        } finally {
            pool.shutdownNow();
        }
        assertEquals(0, payAt(boundary.plusSeconds(60)).paid(), "a refund waiting for FINANCE holds it");
        assertEquals(0, payAt(boundary.plus(Duration.ofDays(1))).paid());
        assertEquals("10:HELD", bonus(ride, brice));
        assertEquals(0, earnings(brice));
    }

    /**
     * Review 7, M1: a decision without a refund holds the dispute's row only (another connection makes it wait at its
     * message). The payout finds the ride free, then the dispute held: it does not wait either. The decision is made after
     * 04:00, so both bonuses are paid at the next boundary.
     */
    @Test void aPayoutNeverWaitsForADecisionInProgressOnTheDisputeAndPaysAtTheNextBoundary() throws Exception {
        Login jean = driver(phone(10), "CE 722-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        Instant boundary = payout();
        clock.set(boundary.plusSeconds(20));
        odile = login(phone(1));
        odileAdmin = openSession(odile);
        ExecutorService pool = Executors.newSingleThreadExecutor();
        try (Held gap = new Held("SELECT id FROM incident_message WHERE gate_hash=? AND incident_id=? FOR UPDATE", gate, dispute.incidentId().toString())) {
            Future<IncidentView> deciding = pool.submit(() -> noAction(dispute));
            awaitHeld("SELECT id FROM incident WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", gate, dispute.incidentId().toString());
            long started = System.nanoTime();
            assertEquals(new ReferralPayouts.Run(boundary, 0, 0, 0), payAt(boundary.plusSeconds(30)), "busy: neither paid nor failed");
            assertTrue(Duration.ofNanos(System.nanoTime() - started).toMillis() < 2_000, "the payout never waits for the decision");
            assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(ride, brice), bonus(ride, chantal)));
            gap.close();
            assertEquals("decided", deciding.get(10, TimeUnit.SECONDS).state());
        } finally {
            pool.shutdownNow();
        }
        assertEquals(0, payAt(boundary.plusSeconds(90)).paid(), "decided after 04:00: for the next payout");
        Instant next = boundary.plus(Duration.ofDays(1));
        assertEquals(new ReferralPayouts.Run(next, 2, 0, 0), payAt(next));
        assertEquals(10, earnings(brice));
        assertEquals(5, earnings(chantal));
    }

    /**
     * Review 7, M1: the payout reads what is committed (READ COMMITTED). Decided without a refund the day of the ride,
     * the bonus is due at 04:00. The payout starts and waits for the bonus's row (another connection holds it here)
     * while the founder decides again, a full refund this time. It then sees the refund waiting for FINANCE and pays
     * nothing, which a snapshot taken at its start would have missed. FINANCE's approval cancels the held bonus:
     * nothing to take back.
     */
    @Test void aPayoutThatWaitedSeesTheRefundDecidedMeanwhileAndPaysNothing() throws Exception {
        Login jean = driver(phone(10), "CE 733-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        noAction(dispute);
        Instant boundary = payout();
        clock.set(boundary.plusSeconds(20));
        odile = login(phone(1));
        odileAdmin = openSession(odile);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        long version = queued(dispute.incidentId()).version();
        ExecutorService pool = Executors.newSingleThreadExecutor();
        try (Held row = new Held("SELECT id FROM referral_bonus WHERE gate_hash=? AND ride_id=? FOR UPDATE", gate, ride.toString())) {
            Future<ReferralPayouts.Run> paying = pool.submit(() -> payAt(boundary.plusSeconds(10)));
            awaitHeld("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", gate, brice.account.toString());
            assertEquals("decided", decide(dispute, version, 315L, "none").state());
            row.close();
            assertEquals(new ReferralPayouts.Run(boundary, 0, 0, 0), paying.get(10, TimeUnit.SECONDS), "the refund decided meanwhile is seen");
        } finally {
            pool.shutdownNow();
        }
        assertEquals("10:HELD", bonus(ride, brice));
        assertEquals(0, earnings(brice));
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1).state());
        assertEquals("10:CANCELLED", bonus(ride, brice));
        assertTrue(journal(ReferralBonuses.REVERSAL_JOURNAL + ride).isEmpty(), "nothing was paid, nothing to take back");
        assertEquals(new ReferralPayouts.Run(boundary.plus(Duration.ofDays(1)), 0, 0, 0), payAt(boundary.plus(Duration.ofDays(1))));
        assertEquals(0, earnings(brice));
    }

    /**
     * Review 7, L2: a ride ends at 23:59:59 in Douala; its client reports at 03:59:59, the last second of her window, and
     * her report is still being written at 04:00 (another connection makes it wait at its insertion, after it took the
     * ride's row). The payout finds the ride busy and does not pay; once committed, the dispute holds the bonus.
     */
    @Test void aReportInProgressAtThePayoutHoldsTheBonus() throws Exception {
        clock.set(Instant.parse("2026-10-29T22:50:00Z"));
        Login jean = driver(phone(10), "CE 744-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = boarded(aminata, jean, Mode.SHARED, 1);
        clock.set(Instant.parse("2026-10-29T22:59:59Z"));
        rides.presence(jean.token, jean.client, true, THERE);
        assertEquals("finished", rides.driverAction(jean.token, jean.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        Instant deadline = disputeUntil(ride), boundary = Instant.parse("2026-10-30T03:00:00Z");
        assertEquals(Instant.parse("2026-10-30T02:59:59Z"), deadline, "03:59:59 in Douala");
        assertEquals(boundary, ReferralBonuses.payoutOf(endedAt(ride)));
        clock.set(deadline);
        Login client = login(phone(20));
        ExecutorService pool = Executors.newSingleThreadExecutor();
        try (Held gap = new Held("SELECT id FROM incident WHERE gate_hash=? AND ride_reservation_id=? FOR UPDATE", gate, ride.toString())) {
            Future<IncidentView> reporting = pool.submit(() -> report(client, "ride", ride, "payment", DISPUTE, true));
            awaitHeld("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", gate, ride.toString());
            long started = System.nanoTime();
            assertEquals(new ReferralPayouts.Run(boundary, 0, 0, 0), payAt(boundary), "the ride is busy: tried at the next run");
            assertTrue(Duration.ofNanos(System.nanoTime() - started).toMillis() < 2_000, "the payout never waits for the report");
            gap.close();
            assertEquals("open", reporting.get(10, TimeUnit.SECONDS).state(), "admitted at the last second of its window");
        } finally {
            pool.shutdownNow();
        }
        assertEquals(0, payAt(boundary.plusSeconds(60)).paid(), "the dispute holds it");
        assertEquals("10:HELD", bonus(ride, brice));
        assertEquals(0, earnings(brice));
    }

    /**
     * Review 7, L2: the same ride; the client reports at 03:59:59 and her report waits for the ride's row, which the 04:00
     * payout holds while it pays (another connection holds it here, as the payout does). Admitted after the payout, it
     * would dispute a bonus already paid: the report reads the time again once it holds the row, and its deadline is
     * over.
     */
    @Test void aReportThatWaitedForThePayoutFindsItsDeadlineOver() throws Exception {
        clock.set(Instant.parse("2026-10-29T22:50:00Z"));
        Login jean = driver(phone(10), "CE 755-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = boarded(aminata, jean, Mode.SHARED, 1);
        clock.set(Instant.parse("2026-10-29T22:59:59Z"));
        rides.presence(jean.token, jean.client, true, THERE);
        assertEquals("finished", rides.driverAction(jean.token, jean.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        Instant deadline = disputeUntil(ride), boundary = Instant.parse("2026-10-30T03:00:00Z");
        clock.set(deadline);
        Login client = login(phone(20));
        ExecutorService pool = Executors.newSingleThreadExecutor();
        try (Held paying = new Held("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR SHARE", gate, ride.toString())) {
            Future<Object> reporting = pool.submit(() -> {
                try { return report(client, "ride", ride, "payment", DISPUTE, true); } catch (IncidentException refused) { return refused.code(); }
            });
            // Her session is read (the time with it) under her account's row, which she then holds while she waits.
            awaitHeld("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", gate, client.account.toString());
            Thread.sleep(300);
            clock.set(boundary);
            paying.close();
            assertEquals(IncidentException.Code.DISPUTE_WINDOW_CLOSED, reporting.get(10, TimeUnit.SECONDS));
        } finally {
            pool.shutdownNow();
        }
        assertEquals(0, count("SELECT COUNT(*) FROM incident WHERE gate_hash=?"));
        assertEquals(new ReferralPayouts.Run(boundary, 1, 0, 0), payAt(boundary.plusSeconds(1)));
        assertEquals(10, earnings(brice));
    }

    /**
     * Review 7, L1: the take-back reads the referrer's earnings as they are now, whatever its transaction's isolation.
     * Here, in repeatable read, its first read sees his 10 F; another connection then takes them out of his earnings
     * before the take-back locks his account. It takes back nothing (Ouimoon bears the 10 F) and never leaves his earnings
     * below zero.
     */
    @Test void theTakeBackReadsTheEarningsAsTheyAreNowNotAsItsTransactionFirstSawThem() throws Exception {
        Login jean = driver(phone(10), "CE 766-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(1, payAt(payout()).paid());
        assertEquals(10, earnings(brice));
        String bonusId = jdbc.queryForObject("SELECT id FROM referral_bonus WHERE gate_hash=? AND ride_id=?", String.class, gate, ride.toString());
        var template = new TransactionTemplate(manager);
        template.setIsolationLevel(TransactionDefinition.ISOLATION_REPEATABLE_READ);
        ExecutorService other = Executors.newSingleThreadExecutor();
        try {
            var taken = template.execute(status -> {
                assertEquals(10, earnings(brice), "the transaction's first read");
                try {
                    other.submit(() -> Ledger.post(jdbc, gate, "withdrawal:" + UUID.randomUUID(), clock.instant(),
                            List.of(new Ledger.Line(Ledger.earnings(brice.account.toString()), "payout:fake", 10)))).get(10, TimeUnit.SECONDS);
                } catch (Exception failure) {
                    throw new IllegalStateException(failure);
                }
                assertEquals(10, earnings(brice), "a plain read still sees the transaction's snapshot");
                return ReferralBonuses.fullRefund(jdbc, gate, ride.toString(), ReferralBonuses.bonusesLocked(jdbc, gate, ride.toString()), clock.instant());
            });
            assertEquals(List.of(new ReferralBonuses.TakenBack(bonusId, brice.account.toString(), 0, 10)), taken);
        } finally {
            other.shutdownNow();
        }
        assertEquals(0, earnings(brice), "never below zero");
        assertEquals("0:10", takenBack(ride, brice));
    }

    /**
     * K49 (founder, 6 December 2026): the window is set by the super administrator; each ride keeps the deadline it got
     * when it ended and a later change never moves it. The history and the referral screen give the window in force.
     */
    @Test void eachRideKeepsTheDeadlineItGotWhenItEndedWhateverTheWindowBecomes() {
        Login jean = driver(phone(10), "CE 699-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        var settings = new PlatformSettingsAdmin(admin, new AdminTeam(admin, message -> { }), "saspay");
        assertEquals(1, settings.changeDisputeWindow(odile.token, odile.client, odileAdmin, UUID.randomUUID(), 1L).window().hours());
        UUID one = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(endedAt(one).plus(Duration.ofHours(1)), disputeUntil(one));
        assertEquals(1, referrals.mine(brice.token, brice.client).validationHours());

        assertEquals(4, settings.changeDisputeWindow(odile.token, odile.client, odileAdmin, UUID.randomUUID(), 4L).window().hours());
        clock.advance(60);
        UUID four = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(endedAt(four).plus(Duration.ofHours(4)), disputeUntil(four));
        assertEquals(endedAt(one).plus(Duration.ofHours(1)), disputeUntil(one), "never moved by a later change");
        assertEquals(4, referrals.mine(brice.token, brice.client).validationHours());
        assertEquals(sql(endedAt(one).plus(Duration.ofHours(1))), jdbc.queryForObject("SELECT dispute_until FROM referral_bonus WHERE gate_hash=? AND ride_id=?",
                LocalDateTime.class, gate, one.toString()), "the bonus keeps the ride's deadline");
        var past = rides.pastRides(aminata.token, aminata.client);
        assertEquals(disputeUntil(one), past.stream().filter(p -> p.reservationId().equals(one)).findFirst().orElseThrow().disputeUntil());
        assertEquals(disputeUntil(four), past.stream().filter(p -> p.reservationId().equals(four)).findFirst().orElseThrow().disputeUntil());

        // One hour and one second after their end: the first is closed, the second still has its 4 hours.
        endedAgo(one, Duration.ofHours(1).plusSeconds(1));
        endedAgo(four, Duration.ofHours(1).plusSeconds(1));
        assertEquals(IncidentException.Code.DISPUTE_WINDOW_CLOSED, refusal(() -> report(aminata, "ride", one, "payment", DISPUTE, true)));
        assertEquals("open", report(aminata, "ride", four, "payment", DISPUTE, true).state());
    }

    /**
     * « Tout le jour versé à 4 h »: a ride belongs to the Douala day it ended in. Ended at 00:20 in Douala with a 1-hour
     * window, its bonus is acquired at 01:20, before that morning's 04:00 payout, which still does not pay it: that payout
     * pays the day before. It is paid with its own day, at 04:00 the next morning, and the pending total shows it from
     * the next midnight only.
     */
    @Test void aRideJustAfterMidnightIsPaidWithItsDayNotAtThe4OfItsOwnMorning() {
        clock.set(Instant.parse("2026-10-29T23:20:00Z"));     // Friday 30 October, 00:20 in Douala
        founder();
        var settings = new PlatformSettingsAdmin(admin, new AdminTeam(admin, message -> { }), "saspay");
        assertEquals(1, settings.changeDisputeWindow(odile.token, odile.client, odileAdmin, UUID.randomUUID(), 1L).window().hours());
        Login jean = driver(phone(10), "CE 767-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        Instant sameMorning = Instant.parse("2026-10-30T03:00:00Z"), nextMorning = Instant.parse("2026-10-31T03:00:00Z");
        assertTrue(!endedAt(ride).isBefore(Instant.parse("2026-10-29T23:00:00Z")), "ended after midnight in Douala");
        assertTrue(disputeUntil(ride).isBefore(sameMorning), "acquired before that morning's payout");
        assertEquals(nextMorning, ReferralBonuses.payoutOf(endedAt(ride)));

        assertEquals(new ReferralPayouts.Run(sameMorning, 0, 0, 0), payAt(sameMorning), "the 04:00 of its own morning pays the day before");
        assertEquals("10:HELD", bonus(ride, brice));
        clock.set(Instant.parse("2026-10-30T23:00:00Z"));     // Saturday 31 October, 00:00 in Douala
        brice = login(phone(30));
        var view = referrals.mine(brice.token, brice.client);
        assertEquals(10, view.pendingXaf(), "shown from the next midnight");
        assertEquals(nextMorning, view.nextPayoutAt());
        assertEquals(new ReferralPayouts.Run(nextMorning, 1, 0, 0), payAt(nextMorning));
        assertEquals("10:PAID", bonus(ride, brice));
        assertEquals(10, earnings(brice));
    }

    /**
     * Founder, 6 December 2026 (« Alertes, puis toi »): a payment dispute is decided within 24 hours of its creation. It
     * waits for a decision while it is open or contested, or while its refund waits for FINANCE; a dispute decided without
     * a refund, or refunded, does not, nor any other report. Each view of a payment dispute says when it is due.
     */
    @Test void aPaymentDisputeIsDueWithin24HoursAndTheFounderCountsThoseWaitingLonger() {
        Login jean = driver(phone(10), "CE 611-CD");
        Login aminata = login(phone(20)), paul = login(phone(21));
        fund(aminata, 50_000);
        fund(paul, 50_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        var watch = new PaymentDisputeWatch(admin, emails(), clock);
        UUID r1 = finished(aminata, jean, Mode.SHARED, 1), r2 = finished(aminata, jean, Mode.SHARED, 1), r3 = finished(aminata, jean, Mode.SHARED, 1);
        UUID r4 = finished(paul, jean, Mode.SHARED, 1), r5 = finished(paul, jean, Mode.SHARED, 1), r6 = finished(paul, jean, Mode.SHARED, 1);

        IncidentView open = report(aminata, "ride", r1, "payment", DISPUTE, true);
        assertEquals(open.createdAt().plus(Duration.ofHours(24)), open.decisionDueAt());
        IncidentView refundWaiting = report(aminata, "ride", r2, "payment", DISPUTE, true);
        IncidentView decided = report(aminata, "ride", r3, "payment", DISPUTE, true);
        IncidentView contested = report(paul, "ride", r4, "payment", DISPUTE, true);
        IncidentView credited = report(paul, "ride", r5, "payment", DISPUTE, true);
        IncidentView late = report(paul, "ride", r6, "delay", "Le chauffeur est arrivé avec quarante minutes de retard.", null);
        assertNull(late.decisionDueAt(), "only a payment dispute is due");
        assertEquals(refundWaiting.createdAt().plus(Duration.ofHours(24)), decide(refundWaiting, 1, 100L, "none").decisionDueAt(),
                "in the answer to a decision too");
        assertNull(noAction(late).decisionDueAt());
        noAction(decided);
        noAction(contested);
        incidents.message(paul.token, paul.client, UUID.randomUUID(), contested.incidentId(), "contest", "Je conteste : j'ai bien payé deux fois.");
        decide(credited, 1, 100L, "none");
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), pending(marcelle, marcelleAdmin, credited.incidentId()).refundId(), 1);
        assertEquals(refundWaiting.createdAt().plus(Duration.ofHours(24)), pending(marcelle, marcelleAdmin, refundWaiting.incidentId()).decisionDueAt());
        assertEquals(contested.createdAt().plus(Duration.ofHours(24)), queued(contested.incidentId()).decisionDueAt());
        assertNull(queued(late.incidentId()).decisionDueAt());
        assertNull(mine(paul, late).decisionDueAt());
        assertEquals(contested.createdAt().plus(Duration.ofHours(24)), mine(paul, contested).decisionDueAt());
        assertEquals(contested.createdAt().plus(Duration.ofHours(24)), mine(jean, contested).decisionDueAt(), "the driver's view too");

        // Created 24 hours ago less a second: none is late yet; exactly 24 hours: three wait for a decision.
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=?", sql(clock.instant().minus(Duration.ofHours(24)).plusSeconds(1)), gate);
        assertEquals(0, watch.overdue(), "not yet 24 hours");
        assertEquals(new PaymentDisputeWatch.Check(0, false), watch.check());
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=?", sql(clock.instant().minus(Duration.ofHours(24))), gate);
        assertEquals(3, watch.overdue(), "open, contested, and a refund waiting for FINANCE");
        assertEquals(clock.instant(), mine(aminata, open).decisionDueAt());
        assertEquals(clock.instant(), queued(open.incidentId()).decisionDueAt());
    }

    /**
     * Founder, 15 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
     * personnes »): a FINANCE agent cannot create money by settling a payment or a withdrawal against what the provider
     * says. What it does not confirm waits for the founder, and the journal keeps every amount.
     */
    @Test void financeNeverSettlesAgainstTheProvider() {
        Login aminata = login(phone(20));
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        var provider = new FakeProvider();
        var money = new PaymentService(sessions, jdbc, manager, provider, new ProfileCrypto(keys[13], keys[14], "cle-1", new SecureRandom()), clock);
        var finance = new com.waka.finance.FinanceAdminService(sessions, admin, jdbc, provider);
        java.util.function.BiFunction<Login, org.junit.jupiter.api.function.Executable, AdminException.Code> refused =
                (who, action) -> assertThrows(AdminException.class, action).code();
        String why = "PROVIDER_DASHBOARD_CHECKED";

        // Never paid: the provider says failed, or says nothing.
        UUID never = money.pay(aminata.token, aminata.client, UUID.randomUUID(), "topup", null, "cm.mtn", phone(20), 200_000).paymentId();
        UUID short_ = money.pay(aminata.token, aminata.client, UUID.randomUUID(), "topup", null, "cm.mtn", phone(20), 5_000).paymentId();
        clock.advance(3_601);
        Login again = login(phone(20));
        char[] financeAdmin = openSession(marcelle = login(phone(2)));
        Login agent = marcelle;
        assertEquals(AdminException.Code.PROVIDER_UNCONFIRMED, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, never, "received", 200_000, why)), "still waiting at the provider");
        assertEquals(AdminException.Code.PROVIDER_UNCONFIRMED, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, never, "not_received", 0, why)), "it may still arrive");
        provider.statuses.put("fk-" + never, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.FAILED, null, "XAF"));
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, never, "received", 200_000, why)));
        Login boss = odile = login(phone(1));
        char[] bossAdmin = odileAdmin = openSession(odile);
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(boss,
                () -> finance.resolvePayment(boss.token, boss.client, bossAdmin, never, "received", 1, why)), "not even the founder");
        assertEquals(0, credit(aminata));

        // Received, but the provider's amount cannot be read: an agent does not choose it.
        provider.statuses.put("fk-" + short_, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED, null, "XAF"));
        assertEquals("review", money.read(again.token, again.client, short_).state());
        assertEquals(AdminException.Code.PROVIDER_UNCONFIRMED, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, short_, "received", 5_000, why)));
        assertEquals(0, credit(aminata));
        // Paid less than asked: only what arrived, and an agent does not close it as never received.
        provider.statuses.put("fk-" + short_, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED, 3_000L, "XAF"));
        assertEquals("review", money.read(again.token, again.client, short_).state());
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, short_, "received", 5_000, why)));
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(agent,
                () -> finance.resolvePayment(agent.token, agent.client, financeAdmin, short_, "not_received", 0, why)));
        assertEquals("succeeded", finance.resolvePayment(agent.token, agent.client, financeAdmin, short_, "received", 3_000, why).state());
        assertEquals(3_000, credit(aminata));
        assertEquals("failed", finance.resolvePayment(agent.token, agent.client, financeAdmin, never, "not_received", 0, why).state());

        // A withdrawal that arrived is never given back; one that failed is never closed as sent.
        fund(aminata, 20_000);
        UUID arrived = money.withdrawTotal(again.token, again.client, UUID.randomUUID(), "credit", 2_000, "cm.mtn", phone(20)).withdrawalId();
        UUID lost = money.withdrawTotal(again.token, again.client, UUID.randomUUID(), "credit", 3_000, "cm.mtn", phone(20)).withdrawalId();
        UUID silent = money.withdrawTotal(again.token, again.client, UUID.randomUUID(), "credit", 4_000, "cm.mtn", phone(20)).withdrawalId();
        assertEquals(14_000, credit(aminata));
        jdbc.update("UPDATE withdrawal SET created_at=? WHERE gate_hash=?", sql(clock.instant().minusSeconds(3_601)), gate);
        provider.statuses.put("fk-" + arrived, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED, null, "XAF"));
        provider.statuses.put("fk-" + lost, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.FAILED, null, "XAF"));
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(agent,
                () -> finance.resolveWithdrawal(agent.token, agent.client, financeAdmin, arrived, "not_sent", why)), "paid twice otherwise");
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(boss,
                () -> finance.resolveWithdrawal(boss.token, boss.client, bossAdmin, arrived, "not_sent", why)));
        assertEquals(AdminException.Code.PROVIDER_DISAGREES, refused.apply(agent,
                () -> finance.resolveWithdrawal(agent.token, agent.client, financeAdmin, lost, "sent", why)));
        assertEquals(AdminException.Code.PROVIDER_UNCONFIRMED, refused.apply(agent,
                () -> finance.resolveWithdrawal(agent.token, agent.client, financeAdmin, silent, "not_sent", why)));
        assertEquals(14_000, credit(aminata), "nothing moved");
        assertEquals("succeeded", finance.resolveWithdrawal(agent.token, agent.client, financeAdmin, arrived, "sent", why).state());
        assertEquals("failed", finance.resolveWithdrawal(agent.token, agent.client, financeAdmin, lost, "not_sent", why).state());
        assertEquals(17_000, credit(aminata), "the whole sum, fee included");
        assertEquals("failed", finance.resolveWithdrawal(boss.token, boss.client, bossAdmin, silent, "not_sent", why).state(), "the founder decides");
        assertEquals(21_000, credit(aminata), "3 000 F paid and 20 000 F, less the 2 000 F that left");
        assertEquals(AdminException.Code.NOT_FOUND, refused.apply(boss,
                () -> finance.resolveWithdrawal(boss.token, boss.client, bossAdmin, silent, "not_sent", why)), "once");
        assertEquals(List.of("NOT_RECEIVED_200000", "NOT_SENT_3000", "NOT_SENT_4000", "RECEIVED_3000", "SENT_2000"), jdbc.queryForList(
                "SELECT outcome FROM audit_event WHERE event_type IN ('PAYMENT_RESOLVED','WITHDRAWAL_RESOLVED') AND correlation_ref IN "
                        + "(SELECT id FROM admin_session WHERE gate_hash=?) ORDER BY outcome", String.class, gate), "every amount in the journal");

        // An agent never settles their own money, whatever the provider says.
        Login self = login(phone(2));
        char[] selfAdmin = openSession(self);
        UUID own = money.pay(self.token, self.client, UUID.randomUUID(), "topup", null, "cm.mtn", phone(2), 1_000).paymentId();
        provider.statuses.put("fk-" + own, new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED, 500L, "XAF"));
        assertEquals("review", money.read(self.token, self.client, own).state());
        assertEquals(AdminException.Code.NOT_FOUND, refused.apply(self,
                () -> finance.resolvePayment(self.token, self.client, selfAdmin, own, "received", 500, why)));
        // Somebody else's payment or withdrawal is unknown to a stranger (IDOR).
        Login brice = login(phone(30));
        assertEquals(com.waka.finance.PaymentException.Code.NOT_FOUND, assertThrows(com.waka.finance.PaymentException.class,
                () -> money.read(brice.token, brice.client, short_)).code());
        assertEquals(com.waka.finance.PaymentException.Code.NOT_FOUND, assertThrows(com.waka.finance.PaymentException.class,
                () -> money.readWithdrawal(brice.token, brice.client, arrived)).code());
    }

    // ---- E1: problems on a city ride ----

    @Test void eitherPartyReportsAProblemOnAPaidRideOnceAndAStrangerIsRefused() {
        Login jean = driver(phone(10), "CE 611-AB");
        Login aminata = login(phone(20)), brice = login(phone(30));
        fund(aminata, 20_000);

        // Accepted but not paid yet: nothing to report on, for either party.
        UUID unpaid = accepted(aminata, jean, Mode.SHARED, 1);
        assertEquals(IncidentException.Code.NOT_REPORTABLE, refusal(() -> report(aminata, "ride", unpaid, "safety", "Le chauffeur conduisait vite.", null)));
        assertEquals(IncidentException.Code.NOT_REPORTABLE, refusal(() -> report(jean, "ride", unpaid, "behaviour", "La cliente ne répondait pas.", null)));
        rides.cancelByClient(aminata.token, aminata.client, unpaid);
        assertEquals(IncidentException.Code.NOT_REPORTABLE, refusal(() -> report(aminata, "ride", unpaid, "other", "Annulée avant le paiement.", null)),
                "a ride cancelled before payment was never paid");

        // Paid: the client reports during the ride, quickly, with no minimum and no acknowledgement.
        UUID ride = paidNotBoarded(aminata, jean);
        UUID key = UUID.randomUUID();
        IncidentView first = incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", "J'ai oublié mon sac.", null);
        assertEquals("ride", first.reservationKind());
        assertEquals(ride, first.reservationId());
        assertEquals("client", first.viewerRole());
        assertEquals("open", first.state());
        assertEquals(Boolean.FALSE, first.existing());
        assertFalse(first.idempotentReplay());
        assertNull(first.paidXaf(), "a party never sees the amounts of ASSISTANCE");
        // The same key again is a replay; another key finds the same incident and says so.
        IncidentView replay = incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", "J'ai oublié mon sac.", null);
        assertEquals(first.incidentId(), replay.incidentId());
        assertTrue(replay.idempotentReplay());
        assertEquals(Boolean.FALSE, replay.existing());
        assertEquals(IncidentException.Code.IDEMPOTENCY_KEY_REUSED,
                refusal(() -> incidents.report(aminata.token, aminata.client, key, "ride", ride, "delay", "J'ai oublié mon sac.", null)));
        IncidentView again = report(aminata, "ride", ride, "lost_item", "Mon sac est noir, avec une fermeture dorée.", null);
        assertEquals(first.incidentId(), again.incidentId(), "one lost item per reservation and reporter");
        assertEquals(Boolean.TRUE, again.existing());
        assertTrue(again.idempotentReplay());

        // The driver reports too, his own incident; a stranger and a wrong kind find nothing.
        IncidentView driverSide = report(jean, "ride", ride, "behaviour", "La cliente a claqué la portière très fort.", null);
        assertNotEquals(first.incidentId(), driverSide.incidentId());
        assertEquals("driver", driverSide.viewerRole());
        assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> report(brice, "ride", ride, "other", "Je ne suis pas dans cette course.", null)));
        assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> report(aminata, "voyage", ride, "other", "Mauvais type de réservation.", null)));

        // Both parties read both incidents, with roles only.
        var seenByDriver = incidents.mine(jean.token, jean.client);
        assertEquals(2, seenByDriver.size());
        assertTrue(seenByDriver.stream().allMatch(v -> "ride".equals(v.reservationKind()) && "driver".equals(v.viewerRole())));
        assertTrue(seenByDriver.stream().allMatch(v -> "client".equals(v.messages().getFirst().authorRole())
                == "[texte réservé à l’assistance]".equals(v.messages().getFirst().text())), "each writes to the assistance alone (31 December 2026)");
        assertTrue(seenByDriver.stream().flatMap(v -> v.messages().stream()).noneMatch(m -> m.text() != null && m.text().contains(aminata.account.toString())));

        // The history gives the end of a ride and its own deadline for a payment dispute: the window in force when it
        // ended (founder, 6 December 2026: 4 hours until the super administrator changes it), frozen on the ride.
        rides.driverAction(jean.token, jean.client, ride, "board", rides.ride(aminata.token, aminata.client, ride).boardingCode());
        clock.advance(600);
        rides.presence(jean.token, jean.client, true, THERE);
        assertEquals("finished", rides.driverAction(jean.token, jean.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        var past = rides.pastRides(aminata.token, aminata.client).stream().filter(p -> p.reservationId().equals(ride)).findFirst().orElseThrow();
        assertEquals(clock.instant(), past.endedAt());
        assertEquals(endedAt(ride), past.endedAt());
        assertEquals(clock.instant().plus(Duration.ofHours(4)), past.disputeUntil());
        assertEquals(disputeUntil(ride), past.disputeUntil());

        // Review R1 (6 December 2026): a payment dispute is another class of incident; it stands beside her problem
        // report, once, and each class finds its own incident again.
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        assertNotEquals(first.incidentId(), dispute.incidentId());
        assertEquals(Boolean.FALSE, dispute.existing());
        IncidentView disputeAgain = report(aminata, "ride", ride, "payment", DISPUTE + " Je le redis.", true);
        assertEquals(dispute.incidentId(), disputeAgain.incidentId());
        assertEquals(Boolean.TRUE, disputeAgain.existing());
        assertEquals(first.incidentId(), report(aminata, "ride", ride, "lost_item", "Toujours ce sac oublié.", null).incidentId());
        assertEquals(2, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND ride_reservation_id='" + ride + "' AND reporter_role='client'"));
        var cancelledUnpaid = rides.pastRides(aminata.token, aminata.client).stream().filter(p -> p.state().equals("cancelled_by_client"))
                .findFirst().orElseThrow();
        assertEquals(unpaid, cancelledUnpaid.reservationId());
        assertNull(cancelledUnpaid.disputeUntil(), "only a finished ride can have its payment disputed");

        // A paid ride cancelled before boarding can be reported (the client was refunded); 30 days after its end, no more.
        UUID cancelled = paidNotBoarded(aminata, jean);
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        assertEquals("ride", report(aminata, "ride", cancelled, "behaviour", "Le chauffeur m'a demandé d'annuler moi-même.", null).reservationKind());
        UUID old = finished(aminata, jean, Mode.SHARED, 1);
        endedAgo(old, Duration.ofDays(30).plusSeconds(1));
        assertEquals(IncidentException.Code.REPORT_WINDOW_CLOSED, refusal(() -> report(aminata, "ride", old, "delay", "Retard d'une demi-heure.", null)));
        endedAgo(old, Duration.ofDays(30));
        assertEquals("open", report(jean, "ride", old, "vehicle", "Rétroviseur cassé par la cliente.", null).state(), "exactly 30 days is still allowed");
    }

    /**
     * Second review L-5 (6 December 2026): a party could write without end in an incident. Each party writes at most
     * twenty messages in it, the report included; ASSISTANCE is not limited, and a repeated request finds its message.
     */
    // Founder, 12 December 2026 (« Assistance seule »): cash and safety reports are read by the reporter and the assistance only.
    @Test void aCashOrSafetyReportIsNeverShownToTheOtherParty() {
        Login jean = driver(phone(11), "CE 612-AB");
        Login aminata = login(phone(21));
        fund(aminata, 20_000);
        UUID ride = paidNotBoarded(aminata, jean);
        IncidentView cash = report(aminata, "ride", ride, "cash_request", "Le chauffeur m'a demandé 1 000 F en espèces.", null);
        assertEquals("client", cash.viewerRole());
        assertEquals(1, incidents.mine(aminata.token, aminata.client).size(), "the reporter reads her own report");
        assertTrue(incidents.mine(jean.token, jean.client).isEmpty(), "the driver never sees it");
        assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> incidents.message(jean.token, jean.client, UUID.randomUUID(),
                cash.incidentId(), "reply", "Je n'ai rien demandé.")), "nor answers it: it does not exist for him");

        // A behaviour report by the driver is his own: he reads it, and she reads it too (not confidential).
        IncidentView his = report(jean, "ride", ride, "behaviour", "La cliente a claqué la portière.", null);
        assertEquals(List.of(his.incidentId()), incidents.mine(jean.token, jean.client).stream().map(IncidentView::incidentId).toList());
        assertEquals(2, incidents.mine(aminata.token, aminata.client).size());

        // The assistance reads and decides it; the decision stays out of the driver's sight too.
        var decided = noAction(cash);
        assertEquals("decided", decided.state());
        assertEquals(List.of(his.incidentId()), incidents.mine(jean.token, jean.client).stream().map(IncidentView::incidentId).toList());
        assertEquals("decided", incidents.mine(aminata.token, aminata.client).stream()
                .filter(v -> v.incidentId().equals(cash.incidentId())).findFirst().orElseThrow().state());

        // A safety report the driver files about the client is hidden from her in the same way.
        Login paul = login(phone(31));
        Login marc = driver(phone(12), "CE 613-AB");
        fund(paul, 20_000);
        UUID other = paidNotBoarded(paul, marc);
        IncidentView safety = report(marc, "ride", other, "safety", "Le client a menacé de me frapper.", null);
        assertTrue(incidents.mine(paul.token, paul.client).isEmpty(), "the client never sees the driver's safety report");
        assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> incidents.message(paul.token, paul.client, UUID.randomUUID(),
                safety.incidentId(), "reply", "Ce n'est pas vrai.")));
        assertTrue(incidents.mine(marc.token, marc.client).stream().anyMatch(v -> v.incidentId().equals(safety.incidentId())));
    }

    @Test void aPartyWritesAtMostTwentyMessagesInAnIncidentAndAssistanceStillAnswers() {
        Login jean = driver(phone(10), "CE 633-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        UUID ride = paidNotBoarded(aminata, jean);
        UUID incident = report(aminata, "ride", ride, "lost_item", "J'ai oublié mon sac.", null).incidentId();
        UUID lastKey = null;
        for (int i = 1; i < PersistentIncidentService.MAX_PARTY_MESSAGES; i++) {
            lastKey = UUID.randomUUID();
            incidents.message(aminata.token, aminata.client, lastKey, incident, "reply", "Le sac est noir, précision " + i + ".");
        }
        UUID replayed = lastKey;
        assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED,
                refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(), incident, "reply", "Encore une précision.")));
        assertTrue(incidents.message(aminata.token, aminata.client, replayed, incident, "reply", "Le sac est noir, précision 19.").idempotentReplay(),
                "a repeated request still finds its message");
        // The driver has his own twenty.
        for (int i = 1; i <= PersistentIncidentService.MAX_PARTY_MESSAGES; i++) {
            incidents.message(jean.token, jean.client, UUID.randomUUID(), incident, "reply", "Je regarde dans le coffre, réponse " + i + ".");
        }
        assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED,
                refusal(() -> incidents.message(jean.token, jean.client, UUID.randomUUID(), incident, "reply", "Toujours rien.")));
        // ASSISTANCE still decides and writes, past the parties' forty messages.
        IncidentView decided = incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), incident, queued(incident).version(),
                "no_action", "ITEM_NOT_FOUND", "Le chauffeur n'a pas trouvé le sac.");
        assertEquals("decided", decided.state());
        assertEquals(41, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + incident + "'"));
        // A contest stays possible past the twenty: each one needs a decision first, and contesting is a right.
        assertEquals("contested", incidents.message(aminata.token, aminata.client, UUID.randomUUID(), incident, "contest",
                "Je conteste : le sac était bien dans le coffre.").state());
        // A reply after the contest is still refused.
        assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED,
                refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(), incident, "reply", "Une précision encore.")));
    }

    /**
     * Review 7, H1 (6 December 2026): an incident holds at most 32 000 bytes of typed text; review 8 (L-1) shares them
     * out, 12 000 for the client, 12 000 for the driver and 8 000 for the team, so that a full share silences no one else.
     * A text typed past its share is refused (a reply, a decision's text, FINANCE's reason); a decision without text,
     * FINANCE's own sentences and a contest are not. ASSISTANCE decides at most 20 times. A text is at most 1 000 characters and 2 000 bytes. The
     * largest answer stays within what the admin and the app accept (IncidentJsonSizeTest). Review 8, M-1 (founder,
     * « 20e décision définitive »): the twentieth decision closes the incident; FINANCE still settles its refund, and a
     * contest after it is refused (DECISION_FINAL) instead of leaving the incident contested with no decision left.
     */
    @Test void anIncidentHolds32000BytesOfTextAndTwentyDecisionsTheLastOneFinal() throws Exception {
        Login jean = driver(phone(10), "CE 644-AB");
        Login aminata = login(phone(20));
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        UUID incident = report(aminata, "ride", ride, "payment", DISPUTE, true).incidentId();
        assertEquals(IncidentException.Code.TEXT_TOO_LONG, refusal(() -> reply(aminata, incident, words(1_001))));
        assertEquals(IncidentException.Code.TEXT_TOO_LONG, refusal(() -> reply(aminata, incident, "é".repeat(999) + "😀")),
                "1 000 characters, but 2 002 bytes");
        assertEquals(1, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + incident + "'"));

        // Review 8 (L-1): each side has its own share, 12 000 + 12 000 + 8 000 = the 32 000 bytes.
        assertEquals(PersistentIncidentService.MAX_INCIDENT_TEXT_BYTES,
                2 * PersistentIncidentService.PARTY_TEXT_BYTES + PersistentIncidentService.TEAM_TEXT_BYTES);
        // The client's report and twelve replies fill his 12 000 bytes exactly; he has written 13 of his 20.
        int report = DISPUTE.getBytes(StandardCharsets.UTF_8).length;
        for (int i = 0; i < 11; i++) reply(aminata, incident, words(1_000));
        reply(aminata, incident, words(1_000 - report));
        assertEquals(PersistentIncidentService.PARTY_TEXT_BYTES, textBytes(incident));
        assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED, refusal(() -> reply(aminata, incident, "Oui.")),
                "the client's share is full");
        // The driver still answers, in his own 12 000 bytes; then his share is full too.
        for (int i = 0; i < 12; i++) reply(jean, incident, words(1_000));
        assertEquals(2 * PersistentIncidentService.PARTY_TEXT_BYTES, textBytes(incident));
        assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED, refusal(() -> reply(jean, incident, "Oui.")),
                "the driver has written 12 of his 20, but his share is full");

        // Twenty decisions, each answered by FINANCE and contested past the 32 000 bytes. The first eight carry 1 000 bytes
        // of text: the team's 8 000 are then full, and a ninth text (ASSISTANCE's or FINANCE's) is refused.
        for (int round = 1; round <= PersistentIncidentService.MAX_DECISIONS; round++) {
            if (round == 9) {
                assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin,
                        UUID.randomUUID(), incident, queued(incident).version(), "refund_review", "LONG_DETOUR", "Un mot.", 1L, "driver")),
                        "the team's share is full");
            }
            incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), incident, queued(incident).version(), "refund_review",
                    "LONG_DETOUR", round <= 8 ? words(1_000) : null, 1L, "driver");
            RefundItem item = pending(marcelle, marcelleAdmin, incident);
            if (round == 9) {
                assertEquals(IncidentException.Code.MESSAGE_LIMIT_REACHED, refusal(() -> incidents.reject(marcelle.token, marcelle.client,
                        marcelleAdmin, UUID.randomUUID(), item.refundId(), item.version(), "NO_EVIDENCE", "Le trajet a bien eu lieu.")),
                        "FINANCE's reason counts");
                assertEquals("rejected", incidents.reject(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(),
                        item.refundId(), item.version(), "NO_EVIDENCE", null).state(), "without a reason, never refused");
            } else {
                assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(),
                        item.refundId(), item.version()).state(), "FINANCE's own sentences are never refused, after a final decision too");
            }
            if (round < PersistentIncidentService.MAX_DECISIONS) {
                assertNull(queued(incident).decisionFinal(), "not final before the twentieth");
                assertEquals("contested", incidents.message(aminata.token, aminata.client, UUID.randomUUID(), incident, "contest",
                        contest()).state(), "a contest is never refused while the incident is not closed");
            }
        }
        // The twentieth decision closed it: the founder's message answers a contest, and nothing else is written.
        assertEquals(Boolean.TRUE, queued(incident).decisionFinal());
        assertEquals(Boolean.TRUE, mine(aminata, queued(incident)).decisionFinal());
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(),
                incident, "contest", contest())), "no contest after the twentieth decision");
        assertEquals("decided", queued(incident).state());
        assertTrue(textBytes(incident) > PersistentIncidentService.MAX_INCIDENT_TEXT_BYTES);
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin,
                UUID.randomUUID(), incident, queued(incident).version(), "no_action", "NOTHING_FOUND", null)), "twenty decisions at most");
        assertEquals(20, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND kind='decision' AND incident_id='" + incident + "'"));
        assertEquals(1 + 12 + 12 + 20 + 1 + 19 * 2 + 19,
                count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + incident + "'"));
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='INCIDENT_CLOSED_FINAL' AND outcome='MAX_DECISIONS' "
                + "AND actor_scope='ASSISTANCE' AND actor_ref='" + odile.account + "' AND object_type='incident' "
                + "AND object_ref=(SELECT id FROM incident WHERE gate_hash=? AND id='" + incident + "')"), "the journal says the twentieth closed it");
        var json = tools.jackson.databind.json.JsonMapper.builder().build();
        assertTrue(json.writeValueAsBytes(queued(incident)).length <= 136_110, "within IncidentJsonSizeTest's worst admin view");
        assertTrue(json.writeValueAsBytes(mine(aminata, queued(incident))).length <= 132_492, "within its worst party view");
    }

    /**
     * Review 8, M-1 (founder, 6 December 2026): « la personne en charge peut clôturer définitivement aussi, même au bout
     * d'une seule ou de 2 ». The agent marks a decision final, with the same rights as any decision (ASSISTANCE, never a
     * party) and the same journal, plus the closing; after it, no contest, reply or decision. The same key with or
     * without the mark is not the same request.
     */
    @Test void theAgentInChargeClosesAnIncidentAtItsFirstOrSecondDecisionAndNothingFollows() {
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        UUID ride = paidNotBoarded(aminata, jean);
        UUID lost = report(aminata, "ride", ride, "lost_item", "J'ai oublié mon sac.", null).incidentId();
        assertNull(queued(lost).decisionFinal(), "an incident not closed never writes the field");

        // A party who is also in ASSISTANCE never closes their own incident; nothing is written.
        admin.grant(odile.token, odile.client, odileAdmin, aminata.account, AdminFunction.ASSISTANCE, "STAFFING");
        char[] aminataAdmin = openSession(aminata);
        assertEquals(IncidentException.Code.CONFLICT_OF_INTEREST, refusal(() -> incidents.decide(aminata.token, aminata.client, aminataAdmin,
                UUID.randomUUID(), lost, queued(lost).version(), "no_action", "ITEM_NOT_FOUND", null, null, null, true)));
        assertEquals("open", queued(lost).state());

        // At the first decision.
        UUID key = UUID.randomUUID();
        long version = queued(lost).version();
        String why = "Le chauffeur n'a pas trouvé le sac.";
        IncidentView closed = incidents.decide(odile.token, odile.client, odileAdmin, key, lost, version, "no_action", "ITEM_NOT_FOUND", why,
                null, null, true);
        assertEquals("decided", closed.state());
        assertEquals(Boolean.TRUE, closed.decisionFinal());
        assertTrue(incidents.decide(odile.token, odile.client, odileAdmin, key, lost, version, "no_action", "ITEM_NOT_FOUND", why, null, null, true)
                .idempotentReplay(), "the same request finds its decision");
        assertEquals(IncidentException.Code.IDEMPOTENCY_KEY_REUSED, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin, key,
                lost, version, "no_action", "ITEM_NOT_FOUND", why)), "the same key without the mark is another request");
        assertEquals(Boolean.TRUE, mine(aminata, closed).decisionFinal());
        assertEquals(Boolean.TRUE, mine(jean, closed).decisionFinal());
        int written = count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + lost + "'");
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(),
                lost, "contest", "Je conteste : le sac était bien dans le coffre.")));
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> reply(jean, lost, "Je l'ai retrouvé sous le siège.")));
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> reply(aminata, lost, "Merci quand même.")));
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin,
                UUID.randomUUID(), lost, queued(lost).version(), "driver_warning", "ITEM_NOT_FOUND", null)));
        assertEquals(written, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + lost + "'"));
        assertEquals("decided", queued(lost).state());
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='INCIDENT_DECIDED' AND outcome='NO_ACTION' "
                + "AND object_type='incident' AND object_ref=(SELECT id FROM incident WHERE gate_hash=? AND id='" + lost + "')"));
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='INCIDENT_CLOSED_FINAL' AND outcome='BY_AGENT' "
                + "AND reason_code='ITEM_NOT_FOUND' AND actor_scope='ASSISTANCE' AND actor_ref='" + odile.account + "' AND object_type='incident' "
                + "AND object_ref=(SELECT id FROM incident WHERE gate_hash=? AND id='" + lost + "')"), "who closed it, and why");

        // At the second: the driver's own report is decided, contested, then closed.
        UUID behaviour = report(jean, "ride", ride, "behaviour", "La cliente a crié pendant tout le trajet.", null).incidentId();
        assertNull(incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), behaviour, queued(behaviour).version(),
                "no_action", "NOTHING_FOUND", null).decisionFinal(), "a decision without the mark does not close");
        assertEquals("contested", incidents.message(jean.token, jean.client, UUID.randomUUID(), behaviour, "contest",
                "Je maintiens ce que j'ai écrit.").state());
        assertEquals(Boolean.TRUE, incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), behaviour,
                queued(behaviour).version(), "account_review", "BEHAVIOUR_CONFIRMED", "Le compte de la cliente sera examiné.", null, null, true)
                .decisionFinal());
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(jean.token, jean.client, UUID.randomUUID(),
                behaviour, "contest", "Je conteste encore.")));
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(),
                behaviour, "contest", "Je n'ai jamais crié.")), "the other party may not contest it either");
        assertEquals("decided", queued(behaviour).state());
    }

    /**
     * Second review of M-1 (6 December 2026): the same key sent twice at once, from two devices. Every authenticated
     * operation first takes the session gate (identity_session_gate, FOR UPDATE), so the second request waits for the
     * first one to commit and finds its message or decision: both get the answer, written once, never a refusal.
     */
    @Test void theSameKeySentTwiceAtOnceIsWrittenOnceAndBothRequestsGetTheAnswer() throws Exception {
        Login jean = driver(phone(10), "CE 699-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        UUID ride = paidNotBoarded(aminata, jean);
        UUID lost = report(aminata, "ride", ride, "lost_item", "J'ai oublié mon parapluie.", null).incidentId();
        clock.advance(60); // a second device asks for its code after the cooldown
        Login aminataPhone = login(phone(20));
        UUID key = UUID.randomUUID();
        String text = "Il est noir, avec un manche en bois.";
        List<Object> replies = race(
                () -> incidents.message(aminata.token, aminata.client, key, lost, "reply", text),
                () -> incidents.message(aminataPhone.token, aminataPhone.client, key, lost, "reply", text));
        assertTrue(replies.stream().allMatch(r -> r instanceof IncidentView), replies.toString());
        assertEquals(1, replies.stream().filter(r -> ((IncidentView) r).idempotentReplay()).count(), replies.toString());
        assertEquals(1, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + lost + "' AND kind='reply'"));

        clock.advance(60);
        Login odileTablet = login(phone(1));
        char[] tabletAdmin = openSession(odileTablet);
        UUID decision = UUID.randomUUID();
        long version = queued(lost).version();
        List<Object> decided = race(
                () -> incidents.decide(odile.token, odile.client, odileAdmin, decision, lost, version, "no_action", "ITEM_NOT_FOUND",
                        null, null, null, true),
                () -> incidents.decide(odileTablet.token, odileTablet.client, tabletAdmin, decision, lost, version, "no_action",
                        "ITEM_NOT_FOUND", null, null, null, true));
        assertTrue(decided.stream().allMatch(r -> r instanceof IncidentView v && Boolean.TRUE.equals(v.decisionFinal())), decided.toString());
        assertEquals(1, decided.stream().filter(r -> ((IncidentView) r).idempotentReplay()).count(), decided.toString());
        assertEquals(1, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + lost + "' AND kind='decision'"));
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='INCIDENT_CLOSED_FINAL' AND object_type='incident' "
                + "AND object_ref=(SELECT id FROM incident WHERE gate_hash=? AND id='" + lost + "')"));
    }

    /**
     * Founder, 6 December 2026 (« Plus d'argent, le reste oui »): once a payment dispute of a ride is closed by a final
     * decision, nobody disputes that payment again, neither the client nor the driver, while every other report stays
     * possible for both. The client still finds her own dispute, closed.
     */
    @Test void afterAFinalDecisionOnItsPaymentNobodyDisputesItAgainButEveryOtherReportStaysPossible() {
        Login paul = driver(phone(10), "CE 712-AB");
        Login amina = login(phone(20));
        fund(amina, 20_000);
        UUID ride = finished(amina, paul, Mode.SHARED, 1);
        IncidentView dispute = report(amina, "ride", ride, "payment", DISPUTE, true);
        assertEquals(Boolean.TRUE, closeFinally(dispute).decisionFinal());

        assertEquals(IncidentException.Code.PAYMENT_DECISION_FINAL, refusal(() -> report(paul, "ride", ride, "payment",
                "La cliente dit avoir payé deux fois, je n'ai reçu qu'une course.", true)), "the driver no longer disputes it");
        IncidentView hers = report(amina, "ride", ride, "payment", DISPUTE, true);
        assertEquals(dispute.incidentId(), hers.incidentId(), "the client finds her own dispute");
        assertEquals(Boolean.TRUE, hers.existing());
        assertEquals(Boolean.TRUE, hers.decisionFinal());
        assertEquals(1, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND category='payment' AND ride_reservation_id='" + ride + "'"));

        // A forgotten item, a behaviour, a safety problem: still reported, by either party.
        assertEquals("open", report(paul, "ride", ride, "behaviour", "La cliente a insulté un autre passager.", null).state());
        assertEquals("open", report(amina, "ride", ride, "lost_item", "J'ai oublié mon téléphone sur la banquette.", null).state());
        assertEquals(3, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND ride_reservation_id='" + ride + "'"));

        // A final decision on another report never closes the payment: it may still be disputed.
        UUID other = finished(amina, paul, Mode.SHARED, 1);
        IncidentView lost = report(amina, "ride", other, "lost_item", "J'ai oublié mon sac dans le coffre.", null);
        closeFinally(lost);
        assertEquals("open", report(amina, "ride", other, "payment", DISPUTE, true).state());
    }

    /**
     * Founder, 6 December 2026 (« Plus d'argent, le reste oui »): when the client's payment dispute is closed by a final
     * decision, the driver's own payment dispute of the same ride ends too. Already decided, it is closed with it (never
     * contested); still open, its next decision is final whatever the agent ticks. Both closings are in the journal.
     */
    @Test void theOtherPaymentDisputeOfTheRideEndsWithTheFinalDecision() {
        Login paul = driver(phone(10), "CE 713-AB");
        Login amina = login(phone(20)), chantal = login(phone(30));
        fund(amina, 20_000);
        fund(chantal, 20_000);
        String his = "La cliente dit avoir payé deux fois, je n'ai reçu qu'une course.";

        // Already decided: closed at once with the client's.
        UUID ride = finished(amina, paul, Mode.SHARED, 1);
        IncidentView hers = report(amina, "ride", ride, "payment", DISPUTE, true);
        IncidentView driverDispute = report(paul, "ride", ride, "payment", his, true);
        assertNull(noAction(driverDispute).decisionFinal());
        closeFinally(hers);
        assertEquals(Boolean.TRUE, mine(paul, driverDispute).decisionFinal());
        assertEquals(Boolean.TRUE, mine(amina, driverDispute).decisionFinal());
        assertEquals("decided", queued(driverDispute.incidentId()).state());
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(paul.token, paul.client, UUID.randomUUID(),
                driverDispute.incidentId(), "contest", "Je conteste : je n'ai pas reçu le paiement de cette course.")));
        assertEquals(1, closings(driverDispute, "PAYMENT_FINAL"));
        assertEquals(1, closings(hers, "BY_AGENT"));
        // A closed incident says so, even to an agent who read an older version of it.
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin,
                UUID.randomUUID(), driverDispute.incidentId(), 1, "no_action", "NOTHING_FOUND", null)));

        // Still open: its next decision is final, without the mark, and gives no money back.
        UUID next = finished(chantal, paul, Mode.SHARED, 1);
        IncidentView client = report(chantal, "ride", next, "payment", DISPUTE, true);
        IncidentView open = report(paul, "ride", next, "payment", his, true);
        closeFinally(client);
        assertNull(queued(open.incidentId()).decisionFinal(), "an incident not yet decided is not closed");
        assertEquals("open", queued(open.incidentId()).state());
        assertEquals("open", reply(paul, open.incidentId(), "Le paiement a bien été reçu, je le vois sur mon relevé.").state(),
                "a reply still reaches the agent before the last decision");
        long version = queued(open.incidentId()).version();
        assertEquals(IncidentException.Code.PAYMENT_DECISION_FINAL, refusal(() -> decide(open, version, 100L, "none")),
                "no refund once the payment of the ride is closed");
        assertEquals(IncidentException.Code.PAYMENT_DECISION_FINAL, refusal(() -> decide(open, version, 100L, "driver")));
        assertEquals(0, count("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id='" + open.incidentId() + "' AND kind='decision'"),
                "nothing is written");
        assertEquals(0, count("SELECT COUNT(*) FROM refund_request WHERE gate_hash=? AND ride_reservation_id='" + next + "'"));
        assertEquals(version, queued(open.incidentId()).version());
        assertEquals(Boolean.TRUE, noAction(open).decisionFinal());
        assertEquals(1, closings(open, "PAYMENT_FINAL"));
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> incidents.message(paul.token, paul.client, UUID.randomUUID(),
                open.incidentId(), "contest", "Je conteste encore cette décision.")));
    }

    /** Founder, 6 December 2026 (« Plus d'argent, le reste oui »): the same for a seat of a voyage. */
    @Test void afterAFinalDecisionOnASeatsPaymentTheDriverNoLongerDisputesItButStillReportsTheRest() {
        founder();
        Login joseph = login(phone(10)), paul = login(phone(20));
        UUID seat = seat(syntheticVoyage(joseph.account), paul.account, "confirmed");
        LocalDateTime at = sql(clock.instant().minus(Duration.ofHours(1)));
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=?,refund_xaf=0,driver_xaf=4500,waka_xaf=500,fee_percent=0 "
                + "WHERE gate_hash=? AND id=?", at, at, gate, seat.toString());
        IncidentView dispute = report(paul, "voyage", seat, "payment", DISPUTE, true);
        assertEquals(Boolean.TRUE, closeFinally(dispute).decisionFinal());

        assertEquals(IncidentException.Code.PAYMENT_DECISION_FINAL, refusal(() -> report(joseph, "voyage", seat, "payment",
                "Le passager dit avoir payé deux fois sa place, je n'en vois qu'une.", true)));
        assertEquals(Boolean.TRUE, report(paul, "voyage", seat, "payment", DISPUTE, true).existing(), "the client finds his own dispute");
        assertEquals("open", report(joseph, "voyage", seat, "behaviour", "Le passager a fumé dans le véhicule malgré la consigne.", null).state());
        // Founder, 9 December 2026: no cash; a passenger reports a driver who asked for it (migration V61).
        assertEquals("open", report(paul, "voyage", seat, "cash_request", "Le chauffeur m'a demandé 2 000 F en espèces en plus.", null).state());
        assertEquals(1, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND category='cash_request' AND voyage_reservation_id='" + seat + "'"));
        assertEquals(1, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND category='payment' AND voyage_reservation_id='" + seat + "'"));
    }

    // ---- E5: payment disputes ----

    @Test void aPaymentDisputeFollowsItsFourRulesAndTheMonthlyLimitSaysWhenToTryAgain() {
        Login jean = driver(phone(10), "CE 622-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        String tooShort = "   J'ai payé deux fois la course   ", justEnough = "J'ai payé deux fois la course.";
        assertEquals(29, Normalizer.normalize(tooShort.strip(), Normalizer.Form.NFC).codePointCount(0, tooShort.strip().length()));
        assertEquals(30, justEnough.codePointCount(0, justEnough.length()));

        // A ride under way cannot be disputed: only a finished one.
        UUID a = boarded(aminata, jean, Mode.SHARED, 1);
        assertEquals(IncidentException.Code.NOT_DISPUTABLE, refusal(() -> report(aminata, "ride", a, "payment", DISPUTE, true)));
        rides.presence(jean.token, jean.client, true, THERE);
        rides.driverAction(jean.token, jean.client, a, "finish", null);
        rides.answerArrival(aminata.token, aminata.client, a, true);
        assertEquals(IncidentException.Code.TEXT_TOO_SHORT, refusal(() -> report(aminata, "ride", a, "payment", tooShort, true)));
        assertEquals(IncidentException.Code.ACKNOWLEDGEMENT_REQUIRED, refusal(() -> report(aminata, "ride", a, "payment", justEnough, false)));
        assertEquals(IncidentException.Code.ACKNOWLEDGEMENT_REQUIRED, refusal(() -> report(aminata, "ride", a, "payment", justEnough, null)));
        assertEquals("payment", report(aminata, "ride", a, "payment", justEnough, true).category());

        // Founder, 6 December 2026: the window in force when the ride ended, 4 hours at first; after it, no more, and its
        // very end is still in time.
        UUID b = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(endedAt(b).plus(Duration.ofHours(4)), disputeUntil(b));
        endedAgo(b, Duration.ofHours(4).plusSeconds(1));
        assertEquals(IncidentException.Code.DISPUTE_WINDOW_CLOSED, refusal(() -> report(aminata, "ride", b, "payment", DISPUTE, true)));
        endedAgo(b, Duration.ofHours(4));
        assertEquals("open", report(aminata, "ride", b, "payment", DISPUTE, true).state());

        // A cancelled ride (refunded at once) is not disputable either.
        UUID cancelled = paidNotBoarded(aminata, jean);
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        assertEquals(IncidentException.Code.NOT_DISPUTABLE, refusal(() -> report(aminata, "ride", cancelled, "payment", DISPUTE, true)));

        // Three disputes over 30 rolling days; the fourth is refused with the wait until the oldest leaves the period.
        UUID c = finished(aminata, jean, Mode.SHARED, 1);
        report(aminata, "ride", c, "payment", DISPUTE, true);
        UUID d = finished(aminata, jean, Mode.SHARED, 1);
        clock.advance(100);
        var limit = assertThrows(IncidentException.class, () -> report(aminata, "ride", d, "payment", DISPUTE, true));
        assertEquals(IncidentException.Code.TOO_MANY_DISPUTES, limit.code());
        assertEquals(Duration.ofDays(30).toSeconds() - 100, limit.retryAfterSeconds());
        // Other problems stay quick: the limit is for payment disputes only.
        assertEquals("delay", report(aminata, "ride", d, "delay", "Vingt minutes d'attente.", null).category());
        UUID e = finished(aminata, jean, Mode.SHARED, 1);
        String oldest = jdbc.queryForObject("SELECT id FROM incident WHERE gate_hash=? AND category='payment' ORDER BY created_at,id LIMIT 1", String.class, gate);
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=? AND id=?", sql(clock.instant().minus(Duration.ofDays(30))), gate, oldest);
        assertEquals("payment", report(aminata, "ride", e, "payment", DISPUTE, true).category(), "the oldest dispute left the 30 days");
        assertEquals(4, count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND category='payment'"));
    }

    @Test void tenReportsADayAllCategoriesAndVoyageSeatsFollowTheSameRules() {
        Login joseph = login(phone(10));
        Login paul = login(phone(20));
        UUID voyage = syntheticVoyage(joseph.account);
        List<UUID> seats = new ArrayList<>();
        for (int i = 0; i < 12; i++) seats.add(seat(voyage, paul.account, "confirmed"));

        // A paid seat not boarded yet: problems yes, a payment dispute no.
        assertEquals(IncidentException.Code.NOT_DISPUTABLE, refusal(() -> report(paul, "voyage", seats.get(0), "payment", DISPUTE, true)));
        for (int i = 0; i < 10; i++) {
            assertEquals("voyage", report(paul, "voyage", seats.get(i), i % 2 == 0 ? "safety" : "no_show_dispute",
                    "Le car est parti sans attendre les passagers de Mvan.", null).reservationKind());
        }
        clock.advance(60);
        var limit = assertThrows(IncidentException.class, () -> report(paul, "voyage", seats.get(10), "other", "Climatisation en panne.", null));
        assertEquals(IncidentException.Code.TOO_MANY_REPORTS, limit.code());
        assertEquals(Duration.ofHours(24).toSeconds() - 60, limit.retryAfterSeconds());
        // The driver of these seats has his own count.
        assertEquals("driver", report(joseph, "voyage", seats.get(10), "behaviour", "Le passager a refusé de montrer son code.", null).viewerRole());
        String oldest = jdbc.queryForObject("SELECT id FROM incident WHERE gate_hash=? AND reporter_account_id=? ORDER BY created_at,id LIMIT 1",
                String.class, gate, paul.account.toString());
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=? AND id=?", sql(clock.instant().minus(Duration.ofHours(24))), gate, oldest);
        assertEquals("open", report(paul, "voyage", seats.get(10), "other", "Climatisation en panne.", null).state());

        // A boarded seat is disputable for 48 hours after boarding; an unpaid one cannot even be reported.
        UUID boarded = seats.get(11);
        LocalDateTime at = sql(clock.instant().minus(Duration.ofHours(48)).minusSeconds(1));
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=?,refund_xaf=0,driver_xaf=4500,waka_xaf=500,fee_percent=0 "
                + "WHERE gate_hash=? AND id=?", at, at, gate, boarded.toString());
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=? AND reporter_account_id=?", sql(clock.instant().minus(Duration.ofDays(2))),
                gate, paul.account.toString());
        assertEquals(IncidentException.Code.DISPUTE_WINDOW_CLOSED, refusal(() -> report(paul, "voyage", boarded, "payment", DISPUTE, true)));
        LocalDateTime inTime = sql(clock.instant().minus(Duration.ofHours(47)));
        jdbc.update("UPDATE voyage_reservation SET boarded_at=?,ended_at=? WHERE gate_hash=? AND id=?", inTime, inTime, gate, boarded.toString());
        assertEquals("payment", report(paul, "voyage", boarded, "payment", DISPUTE, true).category());
        UUID unpaid = seat(voyage, paul.account, "awaiting_payment");
        assertEquals(IncidentException.Code.NOT_REPORTABLE, refusal(() -> report(paul, "voyage", unpaid, "safety", "Siège réservé mais pas payé.", null)));
    }

    // ---- E5: refunds ----

    @Test void aRefundIsBoundedWaitsForFinanceAndIsTakenFromTheDriverAtFault() {
        Login jean = driver(phone(10), "CE 633-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2)), thierry = financeAgent(phone(3));
        char[] marcelleAdmin = openSession(marcelle), thierryAdmin = openSession(thierry);
        UUID vip = finished(aminata, jean, Mode.VIP, 1);
        assertEquals(3425, earnings(jean));
        long creditBefore = credit(aminata), revenueBefore = revenue();
        IncidentView dispute = report(aminata, "ride", vip, "payment", DISPUTE, true);

        // ASSISTANCE sees what the client paid; a refund above it, or without who is at fault, is refused.
        IncidentView queued = queued(dispute.incidentId());
        assertEquals("ride", queued.reservationKind());
        assertEquals(3938L, queued.paidXaf());
        assertEquals(0L, queued.alreadyRefundedXaf());
        assertNull(queued.existing());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 3939L, "driver")));
        assertEquals(IncidentException.Code.INVALID_REQUEST, refusal(() -> decide(dispute, 1, 3000L, null)));
        assertEquals(IncidentException.Code.INVALID_REQUEST, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(),
                dispute.incidentId(), 1, "no_action", "NOTHING_FOUND", null, 3000L, "driver")), "an amount belongs to a refund only");
        IncidentView decided = decide(dispute, 1, 3000L, "driver");
        assertEquals("decided", decided.state());
        assertEquals(credit(aminata), creditBefore, "a decision moves no money");
        assertEquals(3425, earnings(jean));

        // FINANCE sees amounts and codes only.
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals(new RefundItem(item.refundId(), dispute.incidentId(), "ride", vip, 3000, "driver", "pending", item.decidedAt(),
                "LONG_DETOUR", 3938, 0, 3425, 1, null, dispute.createdAt().plus(Duration.ofHours(24))), item);
        assertEquals(clock.instant(), item.decidedAt());

        // The agent who decided never credits; a stale version is refused.
        assertEquals(IncidentException.Code.CONFLICT_OF_INTEREST,
                refusal(() -> incidents.approve(odile.token, odile.client, odileAdmin, UUID.randomUUID(), item.refundId(), 1)));
        assertEquals(IncidentException.Code.VERSION_CONFLICT,
                refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 2)));

        UUID key = UUID.randomUUID();
        RefundOutcome approved = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, item.refundId(), 1);
        assertEquals(new RefundOutcome(item.refundId(), "approved", 3000, 3000, 0, 2, false), approved);
        assertEquals(creditBefore + 3000, credit(aminata));
        assertEquals(425, earnings(jean), "his share of the ride covers the whole amount");
        assertEquals(revenueBefore, revenue());
        assertEquals(List.of(Ledger.earnings(jean.account.toString()) + ">" + Ledger.account(aminata.account.toString()) + "=3000"),
                journal("refund:ride:" + vip + ":" + item.refundId()), "one journal, a line per payer");

        // Sent again: the same answer, nothing more. Another agent: already decided.
        RefundOutcome again = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, item.refundId(), 1);
        assertTrue(again.idempotentReplay());
        assertEquals("approved", again.state());
        assertEquals(IncidentException.Code.ALREADY_DECIDED,
                refusal(() -> incidents.approve(thierry.token, thierry.client, thierryAdmin, UUID.randomUUID(), item.refundId(), 2)));
        assertEquals(IncidentException.Code.ALREADY_DECIDED,
                refusal(() -> incidents.reject(thierry.token, thierry.client, thierryAdmin, UUID.randomUUID(), item.refundId(), 2, "NO_EVIDENCE", null)));
        assertEquals(creditBefore + 3000, credit(aminata));
        assertEquals(425, earnings(jean));
        assertEquals(1, audits("REFUND_APPROVED", item.refundId()));
        assertEquals(1, audits("REFUND_REQUESTED", item.refundId()));

        // Each party reads the message meant for them, from FINANCE.
        var clientView = incidents.mine(aminata.token, aminata.client).getFirst();
        var granted = clientView.messages().getLast();
        assertEquals("finance", granted.authorRole());
        assertEquals("refund_granted", granted.kind());
        assertEquals("Remboursement accordé : 3 000 F ajoutés à ton crédit Ouimoon.", granted.text());
        assertTrue(clientView.messages().stream().noneMatch(m -> "refund_charged".equals(m.kind())));
        var driverView = incidents.mine(jean.token, jean.client).getFirst();
        assertEquals("3 000 F repris sur tes gains pour ce litige.", driverView.messages().getLast().text());
        assertTrue(driverView.messages().stream().noneMatch(m -> "refund_granted".equals(m.kind())));
        assertEquals(3000L, queued(dispute.incidentId()).alreadyRefundedXaf());
        assertEquals(List.of(item.refundId()), incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "approved").stream()
                .map(RefundItem::refundId).toList());
        assertTrue(incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "pending").isEmpty());

        // Nothing is left to refund on this ride: a new decision above 938 F is refused.
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Il manque encore le reste du prix.");
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, queued(dispute.incidentId()).version(), 939L, "none")));
    }

    @Test void theDriverPaysUpToHisShareOuimoonTheRestAndTheBoundIsCheckedAgainWhenCrediting() {
        Login jean = driver(phone(10), "CE 644-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(274, earnings(jean));
        long creditBefore = credit(aminata), revenueBefore = revenue();
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        IncidentView problem = report(jean, "ride", ride, "behaviour", "La cliente a refusé de payer le péage.", null);

        // A request waiting is replaced by a new decision on its incident (after a contest).
        decide(dispute, 1, 200L, "driver");
        RefundItem replaced = pending(marcelle, marcelleAdmin, dispute.incidentId());
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Le détour a coûté plus que ça.");
        decide(dispute, queued(dispute.incidentId()).version(), 300L, "driver");
        assertEquals("rejected", refundState(replaced.refundId()));
        assertEquals("SUPERSEDED", jdbc.queryForObject("SELECT settled_reason_code FROM refund_request WHERE gate_hash=? AND id=?", String.class,
                gate, replaced.refundId().toString()));
        assertEquals(1, audits("REFUND_SUPERSEDED", replaced.refundId()));
        // FINANCE reads why a request was refused; SUPERSEDED is the server's own reason, never typed (6 December 2026).
        assertEquals("SUPERSEDED", incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "rejected").stream()
                .filter(r -> r.refundId().equals(replaced.refundId())).findFirst().orElseThrow().settledReasonCode());
        assertNull(pending(marcelle, marcelleAdmin, dispute.incidentId()).settledReasonCode());
        assertEquals(IncidentException.Code.REASON_RESERVED, refusal(() -> incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(),
                dispute.incidentId(), queued(dispute.incidentId()).version(), "no_action", "SUPERSEDED", null, null, null)));

        // Review R1: a problem report never leads to a refund.
        assertEquals(IncidentException.Code.REFUND_NOT_ALLOWED, refusal(() -> decide(problem, 1, 100L, "none")));
        // The driver disputes the payment too, beside his report: two requests on the same ride wait together. Since
        // review R3 the second is bounded by what the first still asks: 315 F - 300 F = 15 F.
        IncidentView driverDispute = report(jean, "ride", ride, "payment", "La cliente dit avoir payé deux fois, je n'ai reçu qu'une course.", true);
        assertNotEquals(problem.incidentId(), driverDispute.incidentId());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(driverDispute, 1, 16L, "none")));
        decide(driverDispute, 1, 15L, "none");
        var waiting = incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "pending");
        assertEquals(2, waiting.size());
        RefundItem toTheClient = waiting.stream().filter(r -> r.incidentId().equals(dispute.incidentId())).findFirst().orElseThrow();
        RefundItem second = waiting.stream().filter(r -> r.incidentId().equals(driverDispute.incidentId())).findFirst().orElseThrow();
        assertEquals(274, toTheClient.driverShareXaf());
        // Test data: a request recorded before review R3, when the bound did not count the other waiting requests.
        jdbc.update("UPDATE refund_request SET amount_xaf=100 WHERE gate_hash=? AND id=?", gate, second.refundId().toString());

        RefundOutcome approved = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), toTheClient.refundId(), 1);
        assertEquals(274, approved.driverTakenXaf(), "never more than his share of this ride");
        assertEquals(26, approved.revenueTakenXaf());
        assertEquals(0, earnings(jean));
        assertEquals(revenueBefore - 26, revenue());
        assertEquals(creditBefore + 300, credit(aminata));
        assertEquals(0, (credit(aminata) - creditBefore) + (earnings(jean) - 274) + (revenue() - revenueBefore), "every franc comes from someone");

        // 315 F paid, 300 F given back: the older request (100 F) no longer fits and is refused when crediting.
        assertEquals(15, pending(marcelle, marcelleAdmin, driverDispute.incidentId()).paidXaf()
                - pending(marcelle, marcelleAdmin, driverDispute.incidentId()).alreadyRefundedXaf());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH,
                refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 1)));
        assertEquals("pending", refundState(second.refundId()));
        assertEquals(creditBefore + 300, credit(aminata));
        assertEquals(IncidentException.Code.REASON_RESERVED, refusal(() -> incidents.reject(marcelle.token, marcelle.client, marcelleAdmin,
                UUID.randomUUID(), second.refundId(), 1, "SUPERSEDED", null)), "a refusal never borrows the server's reason");
        assertEquals("pending", refundState(second.refundId()));

        // Refused with a reason both parties read.
        RefundOutcome refused = incidents.reject(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 1,
                "ALREADY_REFUNDED", "Le prix de la course a déjà été rendu.");
        assertEquals("rejected", refused.state());
        assertEquals(0, refused.driverTakenXaf() + refused.revenueTakenXaf());
        assertEquals(1, audits("REFUND_REJECTED", second.refundId()));
        assertEquals("ALREADY_REFUNDED", incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "rejected").stream()
                .filter(r -> r.refundId().equals(second.refundId())).findFirst().orElseThrow().settledReasonCode());
        assertNull(incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "approved").getFirst().settledReasonCode());
        String sentence = "Remboursement refusé par la finance. Le prix de la course a déjà été rendu.";
        for (Login party : List.of(aminata, jean)) {
            var view = incidents.mine(party.token, party.client).stream().filter(v -> v.incidentId().equals(driverDispute.incidentId())).findFirst().orElseThrow();
            assertEquals(sentence, view.messages().getLast().text());
            assertEquals("ALREADY_REFUNDED", view.messages().getLast().reasonCode());
        }
        assertEquals(IncidentException.Code.ALREADY_DECIDED,
                refusal(() -> incidents.reject(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 2, "OTHER", null)));
        assertEquals(creditBefore + 300, credit(aminata));
        assertEquals(0, earnings(jean));
    }

    /** Founder, 13 December 2026: a seat held before the driver's withdrawal is no longer paid; the credit stays. */
    @Test void aSeatHeldWithAWithdrawnDriverIsNotPaidAndTheCreditStays() {
        Login herve = driver(phone(10), "CE 655-AB");
        Login quentin = login(phone(20));
        fund(quentin, 20_000);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                3, Map.of("0-1", 6000));
        var seat = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        long before = credit(quentin);
        // The withdrawal accepted by the chief examiner closes the driver's file, as DriverWithdrawals does.
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND account_id=?",
                gate, herve.account.toString());
        var refused = assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(quentin.token, quentin.client, UUID.randomUUID(),
                "voyage", seat.reservationId(), "credit", null, null));
        assertEquals(com.waka.finance.PaymentException.Code.NOT_PAYABLE, refused.code());
        assertEquals(before, credit(quentin));
        assertEquals("awaiting_payment", jdbc.queryForObject("SELECT state FROM voyage_reservation WHERE gate_hash=? AND id=?",
                String.class, gate, seat.reservationId().toString()));
    }

    @Test void aVoyageRefundComesFromOuimoonOrFromTheDriverAndAPartyNeverCreditsHimself() {
        Login herve = driver(phone(10), "CE 655-AB");
        Login quentin = login(phone(20));
        fund(quentin, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        Instant start = clock.instant().plus(Duration.ofHours(3));
        var voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                3, Map.of("0-1", 6000));
        var seat = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        assertTrue(pay.pay(quentin.token, quentin.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        // Not boarded yet: a problem report, which never leads to a refund (review R1, 6 December 2026).
        IncidentView early = report(herve, "voyage", seat.reservationId(), "behaviour", "Le passager a changé trois fois l'heure du rendez-vous.", null);
        assertEquals(IncidentException.Code.REFUND_NOT_ALLOWED, refusal(() -> decide(early, 1, 1000L, "none")));
        String code = voyages.myReservations(quentin.token, quentin.client).stream().filter(r -> r.reservationId().equals(seat.reservationId()))
                .findFirst().orElseThrow().boardingCode();
        assertEquals("boarded", voyages.board(herve.token, herve.client, voyage.voyageId(), code).state());
        // Founder, 22 December 2026: 30 % of his part at boarding, the rest once the passenger said that he has arrived.
        assertEquals(1620, earnings(herve));
        jdbc.update("UPDATE voyage_stop SET planned_at=TIMESTAMPADD(HOUR,-8,planned_at) WHERE gate_hash=? AND voyage_id=?", gate, voyage.voyageId().toString());
        voyages.confirmArrival(quentin.token, quentin.client, seat.reservationId());
        assertEquals(5400, earnings(herve));
        long creditBefore = credit(quentin), revenueBefore = revenue();

        // Nobody at fault (a breakdown): Ouimoon pays.
        IncidentView dispute = report(quentin, "voyage", seat.reservationId(), "payment", DISPUTE, true);
        assertEquals(6000L, queued(dispute.incidentId()).paidXaf());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 6001L, "none")));
        decide(dispute, 1, 2000L, "none");
        RefundItem first = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals(5400, first.driverShareXaf());
        RefundOutcome none = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), first.refundId(), 1);
        assertEquals(0, none.driverTakenXaf());
        assertEquals(revenueBefore - 2000, revenue());
        assertEquals(5400, earnings(herve));
        assertEquals(creditBefore + 2000, credit(quentin));
        assertTrue(incidents.mine(herve.token, herve.client).stream().flatMap(v -> v.messages().stream())
                .noneMatch(m -> "finance".equals(m.authorRole())), "nothing is taken from the driver, nothing is said to him");

        // The driver contests; a second decision puts the fault on him, up to his 90 %.
        incidents.message(herve.token, herve.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Je n'étais pas en retard au départ.");
        decide(dispute, queued(dispute.incidentId()).version(), 1000L, "driver");
        RefundItem second = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals(2000, second.alreadyRefundedXaf());

        // A party who is also in FINANCE never sees nor credits their own refund.
        admin.grant(odile.token, odile.client, odileAdmin, quentin.account, AdminFunction.FINANCE, "STAFFING");
        char[] quentinAdmin = openSession(quentin);
        assertTrue(incidents.refunds(quentin.token, quentin.client, quentinAdmin, "pending").isEmpty());
        assertEquals(IncidentException.Code.CONFLICT_OF_INTEREST,
                refusal(() -> incidents.approve(quentin.token, quentin.client, quentinAdmin, UUID.randomUUID(), second.refundId(), 1)));
        RefundOutcome charged = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 1);
        assertEquals(1000, charged.driverTakenXaf());
        assertEquals(4400, earnings(herve));
        assertEquals(creditBefore + 3000, credit(quentin));
        assertEquals(revenueBefore - 2000, revenue());
        var driverView = incidents.mine(herve.token, herve.client).stream().filter(v -> v.incidentId().equals(dispute.incidentId())).findFirst().orElseThrow();
        assertEquals("1 000 F repris sur tes gains pour ce litige.", driverView.messages().getLast().text());
        var clientView = incidents.mine(quentin.token, quentin.client).stream().filter(v -> v.incidentId().equals(dispute.incidentId())).findFirst().orElseThrow();
        assertEquals(List.of("Remboursement accordé : 2 000 F ajoutés à ton crédit Ouimoon.", "Remboursement accordé : 1 000 F ajoutés à ton crédit Ouimoon."),
                clientView.messages().stream().filter(m -> "finance".equals(m.authorRole())).map(PersistentIncidentService.Message::text).toList());
    }

    /**
     * Audit of 21 December 2026: a passenger declared absent although he was there had no way back to his 30 %. He contests
     * it like any payment; what the driver received is taken back from him, Ouimoon gives back its own part.
     */
    @Test void aPassengerDeclaredAbsentContestsAndIsGivenBackEverything() {
        Login herve = driver(phone(10), "CE 657-AB");
        Login quentin = login(phone(20));
        fund(quentin, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        UUID voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                3, Map.of("0-1", 6000)).voyageId();
        var seat = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage, 0, 1, 1);
        assertTrue(pay.pay(quentin.token, quentin.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        long creditBefore = credit(quentin), revenueBefore = revenue();
        assertEquals(IncidentException.Code.NOT_DISPUTABLE, refusal(() -> report(quentin, "voyage", seat.reservationId(), "payment", DISPUTE, true)),
                "nothing was taken from him yet");
        // The hour of the departure is moved into the past, and the car was seen waiting there.
        jdbc.update("UPDATE voyage_stop SET planned_at=?,waited_from=?,waited_until=? WHERE gate_hash=? AND voyage_id=? AND stop_index=0",
                sql(clock.instant().minusSeconds(660)), sql(clock.instant().minusSeconds(660)), sql(clock.instant()), gate, voyage.toString());
        jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?)", gate, voyage.toString(), sql(clock.instant().minusSeconds(660)));
        assertEquals("no_show", voyages.markNoShow(herve.token, herve.client, voyage, seat.reservationId()).state());
        assertEquals(900, earnings(herve), "at once: his money does not wait for the 48 hours");
        assertEquals(creditBefore + 4200, credit(quentin));
        assertEquals(revenueBefore + 900, revenue());

        IncidentView dispute = report(quentin, "voyage", seat.reservationId(), "payment", DISPUTE, true);
        assertEquals(6000L, queued(dispute.incidentId()).paidXaf());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 1801L, "driver")), "what he lost, never more");
        decide(dispute, 1, 1800L, "driver");
        assertEquals(creditBefore + 4200, credit(quentin), "nothing moves before the finance agent");
        RefundItem refund = pending(marcelle, marcelleAdmin, dispute.incidentId());
        RefundOutcome given = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), refund.refundId(), 1);
        assertEquals(900, given.driverTakenXaf());
        assertEquals(0, earnings(herve));
        assertEquals(creditBefore + 6000, credit(quentin), "all he had paid");
        assertEquals(revenueBefore, revenue());

        // Forty-eight hours, as for a seat counted as travelled.
        jdbc.update("UPDATE incident SET created_at=? WHERE gate_hash=?", sql(clock.instant().minus(Duration.ofDays(31))), gate);
        UUID older = seat(voyage, quentin.account, "no_show");
        jdbc.update("UPDATE voyage_reservation SET ended_at=?,refund_xaf=3500,driver_xaf=750,waka_xaf=750,fee_percent=30 WHERE gate_hash=? AND id=?",
                sql(clock.instant().minus(Duration.ofHours(48)).minusSeconds(1)), gate, older.toString());
        assertEquals(IncidentException.Code.DISPUTE_WINDOW_CLOSED, refusal(() -> report(quentin, "voyage", older, "payment", DISPUTE, true)));
        jdbc.update("UPDATE voyage_reservation SET state='cancelled_by_client',ended_at=? WHERE gate_hash=? AND id=?", sql(clock.instant()), gate, older.toString());
        assertEquals(IncidentException.Code.NOT_DISPUTABLE, refusal(() -> report(quentin, "voyage", older, "payment", DISPUTE, true)),
                "his own cancellation is not contested here");
    }

    @Test void twoAgentsCreditingAtOnceAndTheSameKeySentTwiceAtOncePayOnce() throws Exception {
        Login jean = driver(phone(10), "CE 666-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2)), thierry = financeAgent(phone(3));
        char[] marcelleAdmin = openSession(marcelle), thierryAdmin = openSession(thierry);
        UUID vip = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", vip, "payment", DISPUTE, true);
        // Only a payment dispute leads to a refund (review R1, 6 December 2026): the second request is about another ride.
        UUID otherVip = finished(aminata, jean, Mode.VIP, 1);
        IncidentView problem = report(aminata, "ride", otherVip, "payment", DISPUTE, true);
        decide(dispute, 1, 1000L, "driver");
        decide(problem, 1, 500L, "none");
        long creditBefore = credit(aminata), earningsBefore = earnings(jean), revenueBefore = revenue();

        // Two agents, two keys, the same request: one credits, the other is told it is already decided.
        UUID refund = pending(marcelle, marcelleAdmin, dispute.incidentId()).refundId();
        List<Object> results = race(
                () -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), refund, 1),
                () -> incidents.approve(thierry.token, thierry.client, thierryAdmin, UUID.randomUUID(), refund, 1));
        assertEquals(1, results.stream().filter(r -> r instanceof RefundOutcome o && "approved".equals(o.state())).count(), results.toString());
        assertEquals(1, results.stream().filter(r -> r == IncidentException.Code.ALREADY_DECIDED).count(), results.toString());
        assertEquals(creditBefore + 1000, credit(aminata));
        assertEquals(earningsBefore - 1000, earnings(jean));

        // One agent, one key sent twice at once from two devices (one session would serialize them): the same answer
        // twice, paid once. The second waits for the first one's locks, then finds its settlement.
        Login marcelleTablet = login(phone(2));
        char[] tabletAdmin = openSession(marcelleTablet);
        UUID other = pending(marcelle, marcelleAdmin, problem.incidentId()).refundId();
        UUID key = UUID.randomUUID();
        List<Object> twice = race(
                () -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, other, 1),
                () -> incidents.approve(marcelleTablet.token, marcelleTablet.client, tabletAdmin, key, other, 1));
        assertTrue(twice.stream().allMatch(r -> r instanceof RefundOutcome o && "approved".equals(o.state())), twice.toString());
        assertEquals(1, twice.stream().filter(r -> ((RefundOutcome) r).idempotentReplay()).count());
        assertEquals(creditBefore + 1500, credit(aminata));
        assertEquals(revenueBefore - 500, revenue());
        assertEquals(2, count("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND journal LIKE 'refund:%'"));
    }

    /** Second review of E1/E5 (6 December 2026, R2): no refund decided or credited while an account it moves is not ACTIVE. */
    @Test void noRefundIsDecidedOrCreditedWhileTheClientOrTheDriverAtFaultIsNoLongerActive() {
        Login jean = driver(phone(10), "CE 677-AB");
        Login aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        long creditBefore = credit(aminata), earningsBefore = earnings(jean);

        // Test data: the client closed her account while her dispute was open. No refund; a decision without money, yes.
        status(aminata, "CLOSING");
        assertEquals(IncidentException.Code.ACCOUNT_NOT_ACTIVE, refusal(() -> decide(dispute, 1, 100L, "none")));
        assertEquals("decided", incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), dispute.incidentId(), 1,
                "no_action", "ACCOUNT_CLOSED", null).state());
        status(aminata, "ACTIVE");
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Je suis revenue, je conteste.");
        long version = queued(dispute.incidentId()).version();

        // Test data: the driver suspended by the team. Nothing is taken from him; a refund Ouimoon pays stays possible.
        status(jean, "DISABLED");
        assertEquals(IncidentException.Code.DRIVER_NOT_ACTIVE, refusal(() -> decide(dispute, version, 100L, "driver")));
        status(jean, "ACTIVE");
        decide(dispute, version, 100L, "driver");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());

        // FINANCE cannot credit either while one of them is not ACTIVE; the request waits, nothing moves.
        status(jean, "DISABLED");
        assertEquals(IncidentException.Code.DRIVER_NOT_ACTIVE,
                refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1)));
        status(jean, "ACTIVE");
        status(aminata, "DISABLED");
        assertEquals(IncidentException.Code.ACCOUNT_NOT_ACTIVE,
                refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1)));
        assertEquals("pending", refundState(item.refundId()));
        assertEquals(creditBefore, credit(aminata));
        assertEquals(earningsBefore, earnings(jean));
        status(aminata, "ACTIVE");
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1).state());
        assertEquals(creditBefore + 100, credit(aminata));
        assertEquals(earningsBefore - 100, earnings(jean));
    }

    /** Review R4 (6 December 2026): never more than what the client's payment put in the reservation's hold. */
    @Test void aRefundNeverExceedsWhatTheClientsPaymentPutInTheHold() {
        founder();
        Login joseph = login(phone(10)), paul = login(phone(20));
        UUID seat = seat(syntheticVoyage(joseph.account), paul.account, "confirmed");
        LocalDateTime at = sql(clock.instant().minus(Duration.ofHours(1)));
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=?,refund_xaf=0,driver_xaf=4500,waka_xaf=500,fee_percent=0 "
                + "WHERE gate_hash=? AND id=?", at, at, gate, seat.toString());
        IncidentView dispute = report(paul, "voyage", seat, "payment", DISPUTE, true);
        // Test data: the seat says 5 000 F, but no payment ever reached its hold.
        assertEquals(0L, queued(dispute.incidentId()).paidXaf());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 1L, "none")));
        // 3 000 F from the client, 2 000 F from Ouimoon's promotion account: 3 000 F at most go back to him.
        String hold = Ledger.hold("voyage", seat.toString());
        Ledger.post(jdbc, gate, "apply:" + UUID.randomUUID(), clock.instant(), List.of(
                new Ledger.Line(Ledger.account(paul.account.toString()), hold, 3000), new Ledger.Line(PromotionService.ACCOUNT, hold, 2000)));
        assertEquals(IncidentException.Code.RESERVATION_NOT_ENDED, refusal(() -> decide(dispute, 1, 1L, "none")), "its money has not been shared out");
        Ledger.post(jdbc, gate, "release:" + UUID.randomUUID(), clock.instant(), List.of(
                new Ledger.Line(hold, Ledger.earnings(joseph.account.toString()), 4500), new Ledger.Line(hold, "waka:revenue", 500)));
        assertEquals(3000L, queued(dispute.incidentId()).paidXaf());
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 3001L, "none")));
        assertEquals("decided", decide(dispute, 1, 3000L, "none").state());
    }

    // ---- Helpers: incidents ----

    /** Test data: an account's status, as a closure (CLOSING, with its date) or a suspension by the team (DISABLED) sets it. */
    /** K86 (founder, 22 December 2026: « que tout ce qui est sur l'application ait de vrais rôles »): who is told, and what. */
    private List<String> toldFrom(PersistentIncidentService service) {
        var told = new java.util.ArrayList<String>();
        service.useAnswerAlerts(new PersistentIncidentService.AnswerAlerts() {
            @Override public void reportAnswered(UUID reporter) { told.add("answered " + reporter); }
            @Override public void reportDecided(UUID otherParty) { told.add("decided " + otherParty); }
            @Override public void lostItem(UUID otherParty, boolean toDriver) { told.add("lost " + otherParty + (toDriver ? " driver" : " client")); }
            @Override public void refundGranted(UUID client, long refundXaf) { told.add("granted " + client + " " + refundXaf); }
            @Override public void refundRefused(UUID client) { told.add("refused " + client); }
            @Override public void shareTakenBack(UUID driver, long takenXaf) { told.add("taken " + driver + " " + takenXaf); }
        });
        return told;
    }

    /** Founder, 31 December 2026: once the two can no longer reach each other, the report itself reaches the driver, at once. */
    @Test void aLostItemReachesTheOtherPhoneAtOnceAndNoOtherReportDoes() {
        var told = toldFrom(incidents);
        Login jean = driver(phone(11), "CE 642-AB");
        Login aminata = login(phone(21));
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.VIP, 1), key = UUID.randomUUID();
        for (int i = 0; i < 2; i++) incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", "Un sac noir, sur la banquette.", null);
        report(aminata, "ride", ride, "lost_item", "Encore le sac.", null);
        assertEquals(List.of("lost " + jean.account + " driver"), told, "once");
        told.clear();
        report(jean, "ride", ride, "lost_item", "J'ai trouvé un sac.", null);
        assertEquals(List.of("lost " + aminata.account + " client"), told);
        told.clear();
        UUID other = finished(aminata, jean, Mode.VIP, 1);
        report(aminata, "ride", other, "safety", "Il conduisait trop vite.", null);
        report(jean, "ride", other, "behaviour", "Porte claquée.", null);
        assertEquals(List.of(), told, "a danger least of all");
    }

    /** Second review of 31 December 2026: a bag, a danger or another problem never hides one another, whatever came first. */
    @Test void aLostItemADangerAndAnotherProblemEachReachTheAssistance() {
        Login jean = driver(phone(11), "CE 643-AB");
        Login aminata = login(phone(21));
        fund(aminata, 30_000);
        for (List<String> order : List.of(List.of("lost_item", "safety", "behaviour"), List.of("behaviour", "lost_item", "safety"), List.of("safety", "behaviour", "lost_item"))) {
            UUID ride = finished(aminata, jean, Mode.VIP, 1);
            Set<UUID> sent = new java.util.HashSet<>();
            for (String category : order) {
                IncidentView one = report(aminata, "ride", ride, category, "Voici ce qui s'est passé.", null);
                assertEquals(Boolean.FALSE, one.existing(), category + " in " + order);
                assertEquals(category, one.category());
                sent.add(one.incidentId());
            }
            assertEquals(3, sent.size());
            for (String category : List.of("lost_item", "safety")) assertEquals(Boolean.TRUE, report(aminata, "ride", ride, category, "Encore.", null).existing(), category);
            assertEquals("behaviour", report(aminata, "ride", ride, "vehicle", "Encore.", null).category(), "any other problem is one report");
        }
    }

    /**
     * Second review of 31 December 2026: « Objet trouvé ? » sent by the one who was reported rang the phone of the one who
     * asked for help. The assistance alone receives it, and nothing tells its author.
     */
    @Test void afterADangerNothingLostOrFoundReachesTheOneWhoReportedIt() {
        var told = toldFrom(incidents);
        Login jean = driver(phone(11), "CE 644-AB");
        Login aminata = login(phone(21));
        fund(aminata, 100_000);
        for (boolean byClient : new boolean[] {true, false}) for (boolean before : new boolean[] {true, false}) {
            Login hurt = byClient ? aminata : jean, other = byClient ? jean : aminata;
            UUID plain = finished(aminata, jean, Mode.VIP, 1), ride = finished(aminata, jean, Mode.VIP, 1);
            IncidentView usual = report(other, "ride", plain, "lost_item", "Un sac noir.", null);
            assertNull(queued(usual.incidentId()).unseenByOther(), "without a danger, the other one reads it");
            if (!before) report(hurt, "ride", ride, "safety", "Il conduisait trop vite.", null);
            told.clear();
            IncidentView found = report(other, "ride", ride, "lost_item", "Un sac noir.", null);
            if (before) {
                assertEquals(1, told.size());
                report(hurt, "ride", ride, "safety", "Il conduisait trop vite.", null);
                told.clear();
            }
            assertEquals(List.of(), told, "her phone stays silent");
            assertEquals(List.of(usual.state(), usual.version(), usual.messages().size(), usual.existing()),
                    List.of(found.state(), found.version(), found.messages().size(), found.existing()), "and nothing tells the one who sent it");
            assertNull(found.unseenByOther());
            var hers = incidents.mine(hurt.token, hurt.client).stream().filter(v -> v.reservationId().equals(ride)).toList();
            assertEquals(List.of("safety"), hers.stream().map(IncidentView::category).toList());
            assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> reply(hurt, found.incidentId(), "Laisse-moi.")));
            assertEquals(Boolean.TRUE, queued(found.incidentId()).unseenByOther(), "the assistance knows where to write to her");
            told.clear();
            noAction(found);
            assertEquals(List.of("answered " + other.account), told, "the answer goes to its author alone");
            // She must still be able to defend herself against a complaint about her.
            report(other, "ride", ride, "behaviour", "Porte claquée.", null);
            assertEquals(Set.of("safety", "behaviour"), incidents.mine(hurt.token, hurt.client).stream().filter(v -> v.reservationId().equals(ride))
                    .map(IncidentView::category).collect(java.util.stream.Collectors.toSet()));
        }
    }

    /**
     * Second review of 31 December 2026: the assistance is the only way left, so what is written to it after its answer comes
     * back to it. A payment dispute does not move: there, « Contester » asks for another decision.
     */
    @Test void whatIsWrittenAfterADecisionComesBackToTheAssistance() {
        Login jean = driver(phone(11), "CE 645-AB");
        Login aminata = login(phone(21));
        fund(aminata, 30_000);
        UUID ride = finished(aminata, jean, Mode.VIP, 1);
        IncidentView bag = report(aminata, "ride", ride, "lost_item", "Un sac noir.", null);
        listed(bag);
        reply(aminata, bag.incidentId(), "Avec une fermeture dorée.");
        assertTrue(waits(bag), "she completes her own words: the team has them on its list already");
        reply(jean, bag.incidentId(), "Je l'ai.");
        assertFalse(waits(bag), "his answer is news: the team is told again");
        noAction(bag);
        assertEquals("decided", queued(bag.incidentId()).state());
        listed(bag);
        assertEquals("open", reply(aminata, bag.incidentId(), "Demain matin me convient.").state());
        assertFalse(waits(bag));
        assertEquals(IncidentException.Code.NOT_DECIDED, refusal(() -> incidents.message(aminata.token, aminata.client, UUID.randomUUID(), bag.incidentId(), "contest", "Non.")));
        noAction(bag);
        assertEquals("open", reply(jean, bag.incidentId(), "Je passe à neuf heures.").state(), "either of them");
        closeFinally(bag);
        assertEquals(IncidentException.Code.DECISION_FINAL, refusal(() -> reply(aminata, bag.incidentId(), "Merci.")));

        IncidentView dispute = report(aminata, "ride", finished(aminata, jean, Mode.VIP, 1), "payment", DISPUTE, true);
        noAction(dispute);
        assertEquals("decided", reply(aminata, dispute.incidentId(), "Je ne suis pas d'accord.").state(), "money moves only on a decision or a contest");
    }
    /** The team was told of this report, as {@code StaffNotices} writes it. */
    private void listed(IncidentView incident) {
        jdbc.update("INSERT INTO staff_notice (gate_hash,id,kind,subject_ref,open_marker,waiting_since,created_at) VALUES (?,?,'REPORT',?,1,?,?)", gate, UUID.randomUUID().toString(),
                incident.incidentId().toString(), sql(clock.instant()), sql(clock.instant()));
    }
    /** That line still stands: nothing new would ring. */
    private boolean waits(IncidentView incident) {
        return count("SELECT COUNT(*) FROM staff_notice WHERE gate_hash=? AND kind='REPORT' AND open_marker=1 AND subject_ref='" + incident.incidentId() + "'") == 1;
    }

    @Test void aPersonIsToldWhenTheAssistanceAnswersAndWhenTheirMoneyMoves() {
        var told = toldFrom(incidents);
        Login jean = driver(phone(11), "CE 641-AB");
        Login aminata = login(phone(21));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        UUID vip = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", vip, "payment", DISPUTE, true);
        assertTrue(told.isEmpty(), "a report alone tells nobody here");
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH, refusal(() -> decide(dispute, 1, 3939L, "driver")));
        assertTrue(told.isEmpty(), "a refused decision tells nobody");

        UUID key = UUID.randomUUID();
        Runnable decision = () -> incidents.decide(odile.token, odile.client, odileAdmin, key, dispute.incidentId(), 1, "refund_review",
                "LONG_DETOUR", "Le trajet enregistré montre un détour.", 3000L, "driver");
        decision.run();
        assertEquals(List.of("answered " + aminata.account, "decided " + jean.account), told, "her answer, and the decision about his ride");
        decision.run();
        assertEquals(2, told.size(), "the same decision sent again tells nobody twice");

        told.clear();
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        UUID settle = UUID.randomUUID();
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, settle, item.refundId(), 1);
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, settle, item.refundId(), 1);
        assertEquals(List.of("granted " + aminata.account + " 3000", "taken " + jean.account + " 3000"), told, "once, each their own amount");

        // Refused by FINANCE: the client alone is told, without any amount; nothing was taken from the driver.
        told.clear();
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Il manque encore le reste du prix.");
        decide(dispute, queued(dispute.incidentId()).version(), 900L, "none");
        told.clear();
        RefundItem second = pending(marcelle, marcelleAdmin, dispute.incidentId());
        incidents.reject(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), second.refundId(), 1, "NO_EVIDENCE", null);
        assertEquals(List.of("refused " + aminata.account), told);
    }

    @Test void theAnswerToACashOrSafetyReportIsToldToItsAuthorOnly() {
        var told = toldFrom(incidents);
        Login jean = driver(phone(11), "CE 642-AB");
        Login aminata = login(phone(21));
        fund(aminata, 20_000);
        UUID ride = paidNotBoarded(aminata, jean);
        noAction(report(aminata, "ride", ride, "cash_request", "Le chauffeur m'a demandé 1 000 F en espèces.", null));
        noAction(report(aminata, "ride", ride, "safety", "Le chauffeur roulait beaucoup trop vite.", null));
        assertEquals(List.of("answered " + aminata.account, "answered " + aminata.account), told, "the driver must not learn that she reported him");
        told.clear();
        noAction(report(jean, "ride", ride, "behaviour", "La cliente a claqué la portière.", null));
        assertEquals(List.of("answered " + jean.account, "decided " + aminata.account), told);

        // An alert that fails never undoes the decision.
        incidents.useAnswerAlerts(new PersistentIncidentService.AnswerAlerts() {
            @Override public void reportAnswered(UUID reporter) { throw new IllegalStateException("NO_PUSH"); }
        });
        assertEquals("decided", noAction(report(aminata, "ride", ride, "vehicle", "La ceinture arrière ne marche pas.", null)).state());
    }

    private void status(Login who, String status) {
        jdbc.update("UPDATE identity_account SET status=?,deletion_due_at=? WHERE gate_hash=? AND id=?", status,
                "CLOSING".equals(status) ? sql(clock.instant().plus(Duration.ofDays(30))) : null, gate, who.account.toString());
    }

    private IncidentView report(Login who, String kind, UUID reservation, String category, String text, Boolean acknowledged) {
        return incidents.report(who.token, who.client, UUID.randomUUID(), kind, reservation, category, text, acknowledged);
    }
    private IncidentView decide(IncidentView incident, long version, Long refundXaf, String fault) {
        return incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), incident.incidentId(), version, "refund_review",
                "LONG_DETOUR", "Le trajet enregistré montre un détour.", refundXaf, fault);
    }
    private IncidentView noAction(IncidentView incident) {
        return incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), incident.incidentId(), queued(incident.incidentId()).version(),
                "no_action", "NOTHING_FOUND", null);
    }
    /** A final decision by the agent in charge, without refund (review 8, M-1). */
    private IncidentView closeFinally(IncidentView incident) {
        return incidents.decide(odile.token, odile.client, odileAdmin, UUID.randomUUID(), incident.incidentId(),
                queued(incident.incidentId()).version(), "no_action", "PRICE_CONFIRMED", null, null, null, true);
    }
    /** The INCIDENT_CLOSED_FINAL lines of the journal for this incident with this outcome. */
    private int closings(IncidentView incident, String outcome) {
        return count("SELECT COUNT(*) FROM audit_event WHERE event_type='INCIDENT_CLOSED_FINAL' AND outcome='" + outcome + "' "
                + "AND object_type='incident' AND object_ref=(SELECT id FROM incident WHERE gate_hash=? AND id='" + incident.incidentId() + "')");
    }
    /** The incident as one of its parties reads it. */
    private IncidentView mine(Login party, IncidentView incident) {
        return incidents.mine(party.token, party.client).stream().filter(v -> v.incidentId().equals(incident.incidentId())).findFirst().orElseThrow();
    }
    private IncidentView reply(Login party, UUID incident, String text) {
        return incidents.message(party.token, party.client, UUID.randomUUID(), incident, "reply", text);
    }
    /** {@code bytes} ASCII bytes of plain sentences, no space at either end. */
    private static String words(int bytes) {
        String sentences = "Le trajet a pris plus longtemps que prevu et le prix affiche ne correspond pas. ".repeat(1 + bytes / 80);
        return sentences.substring(0, bytes - 1) + ".";
    }
    /** A contest of 1 000 characters, accents included. */
    private static String contest() {
        String sentences = "Je conteste la décision : le détour était réel. ".repeat(25);
        return sentences.substring(0, 999) + ".";
    }
    /** The UTF-8 bytes of the incident's texts, read back from the messages themselves. */
    private int textBytes(UUID incident) {
        return queued(incident).messages().stream().filter(m -> m.text() != null).mapToInt(m -> m.text().getBytes(StandardCharsets.UTF_8).length).sum();
    }
    private IncidentView queued(UUID incident) {
        return incidents.queue(odile.token, odile.client, odileAdmin).stream().filter(v -> v.incidentId().equals(incident)).findFirst().orElseThrow();
    }
    private RefundItem pending(Login agent, char[] agentAdmin, UUID incident) {
        return incidents.refunds(agent.token, agent.client, agentAdmin, "pending").stream().filter(r -> r.incidentId().equals(incident))
                .findFirst().orElseThrow();
    }
    private String refundState(UUID refund) {
        return jdbc.queryForObject("SELECT state FROM refund_request WHERE gate_hash=? AND id=?", String.class, gate, refund.toString());
    }
    private int audits(String event, UUID refund) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND object_type='refund_request' AND object_ref=?",
                Integer.class, event, refund.toString());
    }
    private int count(String sql) { return jdbc.queryForObject(sql, Integer.class, gate); }
    private static IncidentException.Code refusal(Runnable action) { return assertThrows(IncidentException.class, action::run).code(); }
    /** Both start together; each gives its answer or its refusal code. */
    private static List<Object> race(Callable<Object> a, Callable<Object> b) throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(2);
        try {
            CountDownLatch go = new CountDownLatch(1);
            List<Future<Object>> futures = new ArrayList<>();
            for (Callable<Object> task : List.of(a, b)) {
                futures.add(pool.submit(() -> {
                    go.await();
                    try { return task.call(); } catch (IncidentException refused) { return refused.code(); }
                }));
            }
            go.countDown();
            List<Object> results = new ArrayList<>();
            for (Future<Object> future : futures) results.add(future.get(30, TimeUnit.SECONDS));
            return results;
        } finally { pool.shutdownNow(); }
    }

    /**
     * Founder, 7 December 2026: « le partage de position des chauffeurs est obligatoire ». The server checks it: no going
     * online without a position, no proposal to a driver whose position is more than a minute old, and no ride accepted
     * with such a position either, even on a proposal sent while it was fresh.
     */
    @Test void aDriverWithoutARecentPositionIsNeitherOnlineNorGivenARide() {
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20));
        assertEquals(com.waka.mobility.ride.RideException.Code.INVALID_REQUEST, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.presence(jean.token, jean.client, true, null)).code(), "online without a position is refused");
        rides.presence(jean.token, jean.client, true, CENTRE);
        clock.advance(61);
        var quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        var search = rides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId());
        assertEquals(List.of(), rides.proposals(jean.token, jean.client), "a position more than a minute old: no proposal");
        rides.presence(jean.token, jean.client, true, CENTRE);
        clock.advance(50);
        rides.readSearch(aminata.token, aminata.client, search.searchId());
        var proposal = rides.proposals(jean.token, jean.client).getFirst();
        clock.advance(15);
        assertEquals(com.waka.mobility.ride.RideException.Code.PROPOSAL_EXPIRED, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.respond(jean.token, jean.client, proposal.proposalId(), true)).code(),
                "sent with a fresh position, the proposal cannot be accepted once the position is 65 seconds old");
        rides.presence(jean.token, jean.client, true, CENTRE);
        assertNotNull(rides.respond(jean.token, jean.client, proposal.proposalId(), true).reservationId(), "a fresh position again: accepted");
    }

    /** Road reports (10 December 2026) are bound to the driver's own fresh position, read here from his presence. */
    @Test void roadReportsReadTheDriversOwnFreshPosition() {
        Login jean = driver(phone(11), "CE 656-AB");
        Duration fresh = Duration.ofSeconds(120);
        assertNull(rides.freshDriverPositionLocked(jean.account, clock.instant(), fresh), "never online");
        rides.presence(jean.token, jean.client, true, CENTRE);
        var position = rides.freshDriverPositionLocked(jean.account, clock.instant(), fresh);
        assertEquals(0, CENTRE.latitude().compareTo(position.latitude()));
        assertEquals(0, CENTRE.longitude().compareTo(position.longitude()));
        clock.advance(121);
        assertNull(rides.freshDriverPositionLocked(jean.account, clock.instant(), fresh), "more than two minutes old");
        rides.presence(jean.token, jean.client, true, CENTRE);
        assertNotNull(rides.freshDriverPositionLocked(jean.account, clock.instant(), fresh));
        rides.presence(jean.token, jean.client, false, null);
        assertNull(rides.freshDriverPositionLocked(jean.account, clock.instant(), fresh), "offline");
        assertNull(rides.freshDriverPositionLocked(UUID.randomUUID(), clock.instant(), fresh), "someone else");
    }

    // ---- Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres »): somebody who holds
    // the access to the database, and nothing else, writes the figures the server is going to pay from ----

    /** From here the server seals what it writes, as when it starts on ouimoon.com. */
    private com.waka.finance.LedgerGuard watch() {
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        var guard = com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock);
        pay.guardedBy(guard);
        return guard;
    }
    private void change(String sql, Object... arguments) { assertEquals(1, jdbc.update(sql, arguments), sql); }
    private long worth(String account) { return Ledger.spendable(jdbc, gate, account); }
    private long worthEarned(Login who) { return worth(Ledger.earnings(who.account.toString())); }

    @Test void aReferralBonusWrittenByHandIsWorthNothing() {
        var guard = watch();
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(40)), thief = login(phone(50));
        attach(aminata, brice);
        attach(jean, chantal);
        fund(aminata, 20_000);
        UUID ride = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(ride, brice), bonus(ride, chantal)));
        assertFalse(guard.paused());
        // One added on a real ride, one whose amount is raised, and a person made the referrer of a passenger.
        change("INSERT INTO referral_bonus (gate_hash,id,ride_id,beneficiary_account_id,amount_xaf,state,ride_ended_at,dispute_until,held_at) "
                + "SELECT gate_hash,?,ride_id,?,150,state,ride_ended_at,dispute_until,held_at FROM referral_bonus WHERE gate_hash=? AND ride_id=? AND "
                + "beneficiary_account_id=?", UUID.randomUUID().toString(), thief.account.toString(), gate, ride.toString(), brice.account.toString());
        change("UPDATE referral_bonus SET amount_xaf=140 WHERE gate_hash=? AND ride_id=? AND beneficiary_account_id=?", gate, ride.toString(), chantal.account.toString());
        change("UPDATE referral_link SET referrer_account_id=? WHERE gate_hash=? AND account_id=?", thief.account.toString(), gate, aminata.account.toString());
        var told = guard.look().told();
        assertTrue(told.contains("BONUS lignes=3 sans_sceau=2 montant_xaf=290"), told::toString);
        assertTrue(told.stream().anyMatch(line -> line.startsWith("BONUS sans_sceau ") && line.endsWith(" " + thief.account.toString().substring(0, 8) + " 150")),
                told::toString);
        UUID next = finished(aminata, jean, Mode.SHARED, 1);
        assertEquals("none", bonus(next, thief), "a referrer put by hand is owed nothing");
        assertEquals("none", bonus(next, brice));

        payAt(payout());
        assertEquals(10, worthEarned(brice), "the real one is paid");
        assertEquals(0, worthEarned(thief));
        assertEquals(5, worthEarned(chantal), "the second ride's, as it should be; nobody can tell any more what the first one was");
        assertEquals(com.waka.finance.PaymentException.Code.WITHDRAWALS_PAUSED, assertThrows(com.waka.finance.PaymentException.class, () -> pay.withdrawTotal(aminata.token, aminata.client,
                UUID.randomUUID(), "credit", 2_000, "cm.mtn", phone(20))).code(), "seen at once: nobody withdraws before the founder has looked");
        clock.advance(200);
        guard.check(false);
        assertEquals(1 + 1, guard.state().forgedPockets());
        assertEquals(com.waka.finance.LedgerGuard.Reopening.DONE, guard.reopen(UUID.randomUUID().toString(), true, guard.state().forgedXaf(), guard.state().lastAlarm(),
                count -> assertTrue(count >= 2)));
        assertEquals(List.of(0L, 5L, 10L), List.of(earnings(thief), earnings(chantal), earnings(brice)));
    }

    @Test void aRideGivenToAnotherDriverOrPricedByHandPaysNobody() {
        var guard = watch();
        Login jean = driver(phone(10), "CE 655-AB"), thief = driver(phone(11), "CE 656-AB");
        Login aminata = login(phone(20)), paul = login(phone(21));
        fund(aminata, 20_000);
        fund(paul, 20_000);
        // Paid by the client, then given to somebody else in the database.
        UUID stolen = boarded(aminata, jean, Mode.SHARED, 1);
        assertEquals(20_000 - credit(aminata), pay.held(aminata.token, aminata.client).totalXaf(), "what she paid, as the sealed ledger says");
        change("UPDATE ride_reservation SET driver_account_id=? WHERE gate_hash=? AND id=?", thief.account.toString(), gate, stolen.toString());
        rides.presence(thief.token, thief.client, true, THERE);
        assertEquals("finished", rides.driverAction(thief.token, thief.client, stolen, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, stolen, true);
        rides.presence(thief.token, thief.client, false, null); // the next ride is for Jean
        assertEquals(274, earnings(thief), "the line is there, for the founder to see");
        assertEquals(0, worthEarned(thief));
        assertTrue(guard.paused());

        // A price lowered, or a discount nobody gave, before the payment: nothing to pay.
        UUID cheap = accepted(paul, jean, Mode.VIP, 1);
        change("UPDATE ride_reservation SET discount_xaf=price_xaf-1 WHERE gate_hash=? AND id=?", gate, cheap.toString());
        long before = credit(paul);
        assertEquals(com.waka.finance.PaymentException.Code.NOT_PAYABLE, assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(paul.token, paul.client, UUID.randomUUID(), "ride", cheap,
                "credit", null, null)).code());
        assertEquals(before, credit(paul));
        assertEquals("awaiting_payment", rides.ride(paul.token, paul.client, cheap).state());
    }

    /** The money of a service put in its hold by hand, then taken out by the server: at the boarding, or by a cancellation. */
    @Test void aPlaceOrItsMoneyAddedByHandIsNeverRefundedNorPaid() {
        var guard = watch();
        Login thief = driver(phone(11), "CE 656-AB"), accomplice = login(phone(21));
        Instant start = clock.instant().plus(Duration.ofDays(2));
        UUID voyage = voyages.publish(thief.token, thief.client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 6_000)).voyageId();
        // Really booked, never paid; the payment is written by hand, twenty times over.
        var booked = voyages.reserve(accomplice.token, accomplice.client, UUID.randomUUID(), voyage, 0, 1, 1);
        String hold = Ledger.hold("voyage", booked.reservationId().toString());
        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,?,?,?,?)", gate,
                "apply:" + UUID.randomUUID(), "provider:fake", hold, 6_000, sql(clock.instant()));
        change("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, booked.reservationId().toString());
        assertEquals(new PaymentService.HeldView(0, List.of()), pay.held(accomplice.token, accomplice.client), "never paid: nothing is kept");
        voyages.cancelReservation(accomplice.token, accomplice.client, booked.reservationId());
        assertEquals(0, worth(Ledger.account(accomplice.account.toString())));
        assertEquals(0, worthEarned(thief));
        assertTrue(guard.paused());

        // A whole place added by hand.
        UUID added = seat(voyage, accomplice.account, "awaiting_payment");
        fund(accomplice, 5_000);
        assertEquals(com.waka.finance.PaymentException.Code.NOT_PAYABLE, assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(accomplice.token, accomplice.client, UUID.randomUUID(),
                "voyage", added, "credit", null, null)).code());
    }

    /** FINANCE approves only what the assistance asked for, within what the client really paid. */
    @Test void aRefundAskedByHandIsRefusedToFinance() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20)), thief = login(phone(50));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        var guard = watch();
        UUID ride = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        decide(dispute, 1, 500L, "none");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        change("UPDATE refund_request SET amount_xaf=3000,client_account_id=? WHERE gate_hash=? AND id=?", thief.account.toString(), gate, item.refundId().toString());
        assertEquals(IncidentException.Code.NOT_FOUND, refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1)));
        assertEquals(0, credit(thief));
        change("UPDATE refund_request SET amount_xaf=500,client_account_id=? WHERE gate_hash=? AND id=?", aminata.account.toString(), gate, item.refundId().toString());
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1).state());
        assertFalse(guard.paused());
    }

    /** A refund already given, then hidden: its amount lowered, its whole row erased. The ledger remembers it. */
    @Test void aRefundGivenThenHiddenByHandIsNotGivenAgain() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        var guard = watch();
        UUID ride = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        long before = credit(aminata);
        decide(dispute, 1, 3000L, "driver");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals("approved", incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1).state());
        assertEquals(before + 3000, credit(aminata));
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), dispute.incidentId(), "contest", "Le détour a coûté plus que ça.");
        for (String hidden : List.of("UPDATE refund_request SET amount_xaf=1,driver_taken_xaf=0,revenue_taken_xaf=1 WHERE gate_hash=? AND id=?",
                "DELETE FROM refund_request WHERE gate_hash=? AND id=?")) {
            change(hidden, gate, item.refundId().toString());
            assertEquals(3000L, queued(dispute.incidentId()).alreadyRefundedXaf(), hidden);
            assertEquals(IncidentException.Code.REFUND_TOO_HIGH,
                    refusal(() -> decide(dispute, queued(dispute.incidentId()).version(), 939L, "driver")), hidden);
        }
        // What is left may still be given, and the driver gives back no more than he received.
        decide(dispute, queued(dispute.incidentId()).version(), 938L, "driver");
        RefundItem rest = pending(marcelle, marcelleAdmin, dispute.incidentId());
        assertEquals(425, rest.driverShareXaf());
        RefundOutcome last = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), rest.refundId(), 1);
        assertEquals(List.of(425L, 513L), List.of(last.driverTakenXaf(), last.revenueTakenXaf()));
        assertEquals(0, earnings(jean));
        assertEquals(before + 3938, credit(aminata));
        assertFalse(guard.paused());
    }

    /**
     * The price is still held, and the rows say the ride, or the place, is over: a refund now and a cancellation afterwards
     * would give the price back twice.
     */
    @Test void aReservationMarkedEndedByHandIsNotRefundedWhileItsMoneyIsHeld() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        var guard = watch();
        UUID ride = boarded(aminata, jean, Mode.VIP, 1);
        long before = credit(aminata);
        change("UPDATE ride_reservation SET state='finished',ended_at=created_at WHERE gate_hash=? AND id=?", gate, ride.toString());
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        assertEquals(IncidentException.Code.RESERVATION_NOT_ENDED, refusal(() -> decide(dispute, 1, 3000L, "driver")));
        assertEquals(IncidentException.Code.RESERVATION_NOT_ENDED, refusal(() -> decide(dispute, 1, 1L, "none")));
        assertEquals(before, credit(aminata));
        assertEquals(0, earnings(jean));
        assertFalse(guard.paused());

        // The money of the ride « shared out » by hand too: what the server did not write does not empty the hold.
        String hold = Ledger.hold("ride", ride.toString());
        long held = Ledger.balance(jdbc, gate, hold);
        assertTrue(held > 0);
        change("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,?,?,?,?)",
                gate, "release:" + UUID.randomUUID(), hold, Ledger.earnings(jean.account.toString()), held,
                java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC));
        assertEquals(0, Ledger.balance(jdbc, gate, hold));
        assertEquals(IncidentException.Code.RESERVATION_NOT_ENDED, refusal(() -> decide(dispute, 1, 3000L, "none")));
        assertEquals(1, guard.check(false).suspicions());
        var state = guard.state();
        assertEquals(com.waka.finance.LedgerGuard.Reopening.DONE,
                guard.reopen(UUID.randomUUID().toString(), true, state.forgedXaf(), state.lastAlarm(), count -> { }));
        assertEquals(IncidentException.Code.RESERVATION_NOT_ENDED, refusal(() -> decide(dispute, 1, 3000L, "none")));
        assertEquals(before, credit(aminata));
    }

    /** A refund credited before 16 December 2026, under its own number only: it counts like the others. */
    @Test void aRefundGivenByTheFormerVersionCountsToo() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 20_000);
        Login marcelle = financeAgent(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        watch();
        UUID ride = finished(aminata, jean, Mode.VIP, 1);
        IncidentView dispute = report(aminata, "ride", ride, "payment", DISPUTE, true);
        decide(dispute, 1, 3000L, "driver");
        RefundItem item = pending(marcelle, marcelleAdmin, dispute.incidentId());
        Ledger.post(jdbc, gate, "refund:" + item.refundId(), clock.instant(),
                List.of(new Ledger.Line(Ledger.earnings(jean.account.toString()), Ledger.account(aminata.account.toString()), 3000)));
        assertEquals(3000L, queued(dispute.incidentId()).alreadyRefundedXaf());
        long before = credit(aminata);
        assertEquals(IncidentException.Code.REFUND_TOO_HIGH,
                refusal(() -> incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), item.refundId(), 1)));
        assertEquals(before, credit(aminata));
    }

    /** An offer for one ride, its use erased after the ride: what Ouimoon paid is in the ledger. */
    @Test void anOfferUsedThenErasedByHandIsNotUsedAgain() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 20_000);
        watch();
        String offer = UUID.randomUUID().toString(), author = UUID.randomUUID().toString();
        LocalDateTime now = sql(clock.instant());
        change("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,budget_xaf,starts_at,ends_at,"
                + "state,created_by,created_at,updated_at) VALUES (?,?,'code','LANCEMENT','Bienvenue sur Ouimoon','percent',50,500,1,50000,?,?,'active',?,?,?)",
                gate, offer, now.minusDays(1), now.plusDays(30), author, now, now);
        change("INSERT INTO promotion_claim (gate_hash,promotion_id,account_id,claimed_at) VALUES (?,?,?,?)", gate, offer, aminata.account.toString(), now);
        com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.OFFER, offer);
        // Paid then cancelled: the offer comes back, as always.
        UUID cancelled = accepted(aminata, jean, Mode.VIP, 1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", cancelled, "credit", null, null).applied());
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        UUID first = finished(aminata, jean, Mode.VIP, 1);
        assertEquals(List.of(500, 500), List.of(discount(cancelled), discount(first)));

        change("DELETE FROM promotion_use WHERE gate_hash=? AND ride_id=?", gate, first.toString());
        change("UPDATE promotion SET spent_xaf=0 WHERE gate_hash=? AND id=?", gate, offer);
        UUID second = accepted(aminata, jean, Mode.VIP, 1);
        assertEquals(500, discount(second), "its counters say it was never used");
        long before = credit(aminata);
        assertEquals(com.waka.finance.PaymentException.Code.NOT_PAYABLE, assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(aminata.token,
                aminata.client, UUID.randomUUID(), "ride", second, "credit", null, null)).code());
        assertEquals(before, credit(aminata));
        assertEquals(-500, Ledger.balance(jdbc, gate, PromotionService.ACCOUNT));
    }
    private int discount(UUID ride) {
        return jdbc.queryForObject("SELECT discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", Integer.class, gate, ride.toString());
    }

    // ---- Helpers: rides, voyages, money ----

    private UUID accepted(Login rider, Login driver, Mode mode, int seats) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), mode, seats, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        return rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
    }
    private UUID paidNotBoarded(Login rider, Login driver) {
        UUID id = accepted(rider, driver, Mode.SHARED, 1);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        return id;
    }
    private UUID boarded(Login rider, Login driver, Mode mode, int seats) {
        UUID id = accepted(rider, driver, mode, seats);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
    private UUID finished(Login rider, Login driver, Mode mode, int seats) {
        UUID id = boarded(rider, driver, mode, seats);
        rides.presence(driver.token, driver.client, true, THERE);
        assertEquals("finished", rides.driverAction(driver.token, driver.client, id, "finish", null).state());
        rides.answerArrival(rider.token, rider.client, id, true);
        return id;
    }
    /** Test data: the ride is said to have ended that long ago; its dispute deadline moves with it, as long after its end. */
    private void endedAgo(UUID ride, Duration ago) {
        LocalDateTime then = sql(clock.instant().minus(ago));
        // MySQL assigns from left to right: the deadline is moved from the old end first.
        jdbc.update("UPDATE ride_reservation SET dispute_until=TIMESTAMPADD(MICROSECOND,TIMESTAMPDIFF(MICROSECOND,ended_at,dispute_until),?),ended_at=? "
                + "WHERE gate_hash=? AND id=?", then, then, gate, ride.toString());
    }
    private Instant disputeUntil(UUID ride) {
        return jdbc.queryForObject("SELECT dispute_until FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    private Instant endedAt(UUID ride) {
        return jdbc.queryForObject("SELECT ended_at FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    /** A published voyage in synthetic data (its driver file is never read by the services under test). */
    private UUID syntheticVoyage(UUID driver) {
        UUID application = UUID.randomUUID(), voyage = UUID.randomUUID();
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','approved',1,3,'cle-1',?,?,?,?)", gate, application.toString(), driver.toString(), new byte[32], now, now, now);
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, voyage.toString(), driver.toString(), application.toString(),
                now.plusDays(1), voyage.toString().replace("-", "").repeat(2), "b".repeat(64), now);
        return voyage;
    }
    private UUID seat(UUID voyage, UUID passenger, String state) {
        UUID id = UUID.randomUUID();
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at) VALUES (?,?,?,?,0,1,1,5000,5000,?,?,?,?,?)", gate, id.toString(), voyage.toString(),
                passenger.toString(), state, id.toString().replace("-", "").repeat(2), "c".repeat(64), now, now.plusMinutes(3));
        return id;
    }
    private List<String> journal(String name) {
        return jdbc.query("SELECT debit_account,credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no",
                (rs, n) -> rs.getString(1) + ">" + rs.getString(2) + "=" + rs.getLong(3), gate, name);
    }
    private long earnings(Login who) { return Ledger.balance(jdbc, gate, Ledger.earnings(who.account.toString())); }
    /** {@code amount:STATE} of the bonus the ride owes {@code who}, or none. */
    private String bonus(UUID ride, Login who) {
        var rows = jdbc.query("SELECT CONCAT(amount_xaf,':',state) FROM referral_bonus WHERE gate_hash=? AND ride_id=? AND beneficiary_account_id=?",
                (rs, n) -> rs.getString(1), gate, ride.toString(), who.account.toString());
        return rows.isEmpty() ? "none" : rows.getFirst();
    }
    /** {@code taken:unrecovered} of a paid bonus taken back. */
    private String takenBack(UUID ride, Login who) {
        return jdbc.queryForObject("SELECT CONCAT(taken_back_xaf,':',unrecovered_xaf) FROM referral_bonus WHERE gate_hash=? AND ride_id=? "
                + "AND beneficiary_account_id=?", String.class, gate, ride.toString(), who.account.toString());
    }
    /** The losses written to the audit journal on the bonuses of this namespace. */
    private int shortfalls() {
        return count("SELECT COUNT(*) FROM audit_event WHERE event_type='REFERRAL_TAKE_BACK_SHORT' AND object_type='referral_bonus' "
                + "AND object_ref IN (SELECT id FROM referral_bonus WHERE gate_hash=?)");
    }
    /** The payout run at {@code at}, on its own clock (the people's sessions keep theirs). */
    private ReferralPayouts.Run payAt(Instant at) {
        payoutClock.set(at);
        return payouts.payDue();
    }
    /** The payout of a ride ending now on the people's clock: 04:00 the next day in Douala. */
    private Instant payout() { return ReferralBonuses.payoutOf(clock.instant()); }
    /** The next payout after the people's clock, as {@code nextPayoutAt} shows it. */
    private Instant next() { return ReferralBonuses.nextPayout(clock.instant()); }
    /**
     * Another connection, in repeatable read, holds the locks {@code sql} takes until it is closed: the rows it reads, and
     * the gaps where a row it would read could be inserted. It stands for a transaction of another server in progress.
     */
    private final class Held implements AutoCloseable {
        private final CountDownLatch release = new CountDownLatch(1);
        private final ExecutorService thread = Executors.newSingleThreadExecutor();
        private final Future<Object> done;

        Held(String sql, Object... args) throws Exception {
            CountDownLatch held = new CountDownLatch(1);
            var template = new TransactionTemplate(manager);
            template.setIsolationLevel(TransactionDefinition.ISOLATION_REPEATABLE_READ);
            done = thread.submit(() -> template.execute(status -> {
                jdbc.queryForList(sql, args);
                held.countDown();
                try { release.await(15, TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
                return null;
            }));
            try {
                if (!held.await(5, TimeUnit.SECONDS)) {
                    done.get(1, TimeUnit.SECONDS);
                    throw new IllegalStateException("NOT_HELD");
                }
            } catch (Exception failure) {
                thread.shutdownNow();
                throw failure;
            }
        }
        @Override public void close() throws Exception {
            release.countDown();
            try { done.get(10, TimeUnit.SECONDS); } finally { thread.shutdownNow(); }
        }
    }
    /** Waits until another transaction holds the row {@code sql} reads: that read, made without waiting, is refused. */
    private void awaitHeld(String sql, Object... args) throws InterruptedException {
        long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(4);
        while (System.nanoTime() < until) {
            try {
                jdbc.queryForList(sql, args);
            } catch (RuntimeException refused) {
                if (refusedAtOnce(refused)) return;
                throw refused;
            }
            Thread.sleep(10);
        }
        fail("NEVER_HELD: " + sql);
    }
    /** A lock refused without waiting (MySQL 3572). */
    private static boolean refusedAtOnce(Throwable failure) {
        for (Throwable cause = failure; cause != null; cause = cause.getCause()) {
            if (cause instanceof java.sql.SQLException refusal && refusal.getErrorCode() == 3572) return true;
            if (cause instanceof org.springframework.dao.PessimisticLockingFailureException) return true;
        }
        return false;
    }
    /** The founder's summary reads the e-mail accounts (none here has an address: the count is what is checked). */
    private EmailAccounts emails() {
        SecureRandom random = new SecureRandom();
        return new EmailAccounts(sessions, new ProfileCrypto(keys[19], keys[20], "email-local", random), new PasswordHasher(1_000, random),
                message -> { }, EmailAccounts.Policy.standard(), random, EmailBudget.standard(clock::millis));
    }
    private String code(Login who) { return referrals.mine(who.token, who.client).referralCode(); }
    private void attach(Login who, Login referrer) { referrals.attach(who.token, who.client, code(referrer)); }
    private long credit(Login who) { return Ledger.balance(jdbc, gate, Ledger.account(who.account.toString())); }
    private long revenue() { return Ledger.balance(jdbc, gate, Ledger.REVENUE); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }

    // ---- Helpers: people ----

    /** An approved taxi driver (missing vehicle pieces waived by the founder, as he allows). */
    private Login driver(String phone, String plate) {
        Login driver = login(phone);
        UUID app = applications.create(driver.token, driver.client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, driver.client, app, UUID.randomUUID(), 1, new VehicleFields("Toyota", "Corolla", 2020, "Jaune", plate, 5, 4, "holder"));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, driver.client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : applications.requirements(driver.token, driver.client, app)) {
            if (requirement.requiredForSubmission()) {
                documents.upload(driver.token, driver.client, app, requirement.code(), UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
            }
        }
        IdentityVideoFixtures.accepted(jdbc, gate, driver.account, clock.instant());
        applications.submit(driver.token, driver.client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        founder();
        var detail = reviews.detail(odile.token, odile.client, odileAdmin, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (var r : detail.requirements()) {
            if (r.documentId() == null && "established".equals(r.status())) waivers.add(new AdmissionReviewService.Waiver(r.code(), "TO_PROVIDE_AFTER_START"));
        }
        reviews.decide(odile.token, odile.client, odileAdmin, app, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null)
                        .map(r -> EndDates.accepted(r)).toList(), waivers);
        assertEquals("approved", applications.read(driver.token, driver.client, app).state());
        return driver;
    }
    private void founder() {
        if (odile != null) return;
        odile = login(phone(1));
        admin.bootstrapFounder(odile.account, EnumSet.allOf(AdminFunction.class));
        odileAdmin = openSession(odile);
    }
    /** A team member given FINANCE by the founder. */
    private Login financeAgent(String phone) {
        founder();
        Login agent = login(phone);
        admin.grant(odile.token, odile.client, odileAdmin, agent.account, AdminFunction.FINANCE, "STAFFING");
        return agent;
    }
    /** A second device of the same person reuses the code generator enrolled by the first. */
    private char[] openSession(Login who) {
        byte[] secret = totpSecrets.get(who.account);
        if (secret == null) {
            secret = decode(admin.enroll(who.token, who.client).secret());
            admin.confirmEnrollment(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
            totpSecrets.put(who.account, secret);
        }
        clock.advance(30);
        try (var grant = admin.open(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token().clone();
        }
    }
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
    private Login login(String phone) {
        String client = UUID.randomUUID().toString();
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId(), client); }
    }
    private static String phone(int n) { return "+23767" + String.format("%07d", 1_000_000 + n); }
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class FakeProvider implements com.waka.finance.PaymentProvider {
        private final Map<String, Status> statuses = new ConcurrentHashMap<>();
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) { return new Started("fk-" + reference); }
        @Override public Status payment(String reference) { return statuses.getOrDefault(reference, new Status(State.PENDING, null, null)); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) { return new Started("fk-" + reference); }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
    }
    private static final class CapturingGateway implements SmsGateway {
        private char[] code;
        @Override public Submission send(SmsMessage message) {
            if (code != null) Arrays.fill(code, '\0');
            code = message.code(); return Submission.ACCEPTED;
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-10-29T10:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
        /** Before anything is stored, or forward only: sessions refuse a clock going back. */
        void set(Instant at) { time.set(at); }
    }
}
