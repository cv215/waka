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
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralBonuses;
import com.waka.referrals.ReferralException;
import com.waka.referrals.ReferralPayouts;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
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

import static org.junit.jupiter.api.Assertions.*;

/**
 * Defect E2 of the simulation of 5 December 2026, on the real MySQL: the referral bonuses promised by R03/R05 are owed at
 * the end of a paid city ride, out of its commission. Founder, 6 December 2026: they are held at the ride's end (nothing
 * posted, the whole commission stays with Ouimoon); then (« Tout le jour versé à 4 h ») a day's bonuses are paid all
 * together the next day at 04:00 in Douala, once every ride of the day is past its payment-dispute deadline, each once,
 * in its own journal. A part without an eligible referrer stays with Ouimoon. The referrer sees only
 * totals (paid, and held from earlier days) and « Bonus de parrainage » lines dated by the payout day.
 * At 3 000 m the place costs 315 F (R04): shared 1 place 315 F (C 41, bonuses 10 and 5), shared 3 places 945 F (C 123,
 * bonuses 30 and 15), VIP 3 938 F (C 513, bonuses 100 and 50).
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ReferralBonusMySqlVerificationTest {
    /** Each person signs in from their own phone (client instance). */
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private static final String AGENT = phone(1);
    @TempDir Path storage;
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
    private PersistentReferralService referrals;
    private PersistentVoyageService voyages;
    private DataSourceTransactionManager manager;
    /** The payout run has its own clock, so the people's sessions keep theirs. */
    private MutableClock payoutClock;
    private ReferralPayouts payouts;
    private String gate, otpGate;
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login agent;
    private char[] adminToken;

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
        keys = new byte[19][32];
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
        referrals = new PersistentReferralService(sessions, jdbc, random, clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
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
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                for (String table : List.of("driver_piece_review", "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
                        "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim",
                        "promotion_code_failure", "promotion", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "withdrawal", "payment", "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
                        "ride_proposal", "ride_search", "quote", "driver_presence", "sponsor_question", "referral_attempt", "referral_link", "referral_code",
                        "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration", "admission_waiver",
                        "admission_document_review", "admission_photo_review", "admission_decision", "driver_document", "vehicle_photo",
                        "driver_application_command", "driver_application", "admin_session", "admin_totp", "admin_grant",
                        "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_session_gate")) {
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

    @Test void bothReferrersAreHeldAtTheEndOfTheRideThenPaidOnceTheNextDayAt4OutOfTheCommission() {
        Login paul = driver(phone(10), "CE 101-AB");          // driver, referred by Chantal
        Login aminata = login(phone(20));                    // client, referred by Brice
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 50_000);

        // VIP at 3 938 F: C = 513 F, of which 100 F owed to the client's referrer and 50 F to the driver's. Founder,
        // 6 December 2026: held at the ride's end, nothing posted to them; the whole commission stays with Ouimoon.
        UUID vip = finished(aminata, paul, Mode.VIP, 1);
        assertEquals(3938, price(vip));
        assertEquals(3425, earnings(paul), "the driver's share is unchanged by the bonuses");
        assertArrayEquals(new int[] { 100, 50 }, bonuses(vip));
        assertEquals("100:HELD", bonus(vip, brice));
        assertEquals("50:HELD", bonus(vip, chantal));
        assertEquals(0, earnings(brice) + earnings(chantal));
        assertEquals(513, revenue(), "the whole commission until the bonuses are paid");
        assertEquals(List.of(Ledger.earnings(paul.account.toString()) + "=3425", Ledger.REVENUE + "=513"), release(vip),
                "the release pays no referrer");
        assertEquals(price(vip), released(vip), "the release equals what the hold received");
        assertEquals(endedAt(vip).plus(Duration.ofHours(4)), disputeUntil(vip), "the window in force at first: 4 hours");
        assertEquals(2, count("SELECT COUNT(*) FROM referral_bonus WHERE gate_hash=? AND ride_id='" + vip + "' AND dispute_until='"
                + LocalDateTime.ofInstant(disputeUntil(vip), ZoneOffset.UTC) + "'"), "each bonus keeps the ride's deadline");

        // Finishing again holds nothing more.
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, vip, "finish", null).state());
        assertEquals(2, release(vip).size());
        assertEquals(2, count("SELECT COUNT(*) FROM referral_bonus WHERE gate_hash=? AND ride_id='" + vip + "'"));
        assertEquals(513, revenue());

        // Shared, 3 places: r = 3, so 30 F and 15 F out of C = 123 F.
        UUID shared = finished(aminata, paul, Mode.SHARED, 3);
        assertEquals(945, price(shared));
        assertArrayEquals(new int[] { 30, 15 }, bonuses(shared));
        assertEquals("30:HELD", bonus(shared, brice));
        assertEquals("15:HELD", bonus(shared, chantal));
        assertEquals(3425 + 822, earnings(paul));
        assertEquals(513 + 123, revenue());

        // A paid ride cancelled before boarding gives no bonus (R05): the client is refunded in full.
        UUID cancelled = paidNotBoarded(aminata, paul);
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(cancelled));
        assertEquals("none", bonus(cancelled, brice));

        // The engine must give back the amounts stored at acceptance; otherwise nothing is settled at all.
        UUID tampered = boarded(aminata, paul, Mode.SHARED, 1);
        jdbc.update("UPDATE ride_reservation SET commission_xaf=commission_xaf+1,driver_xaf=driver_xaf-1 WHERE gate_hash=? AND id=?", gate, tampered.toString());
        rides.presence(paul.token, paul.client, true, THERE);
        rides.driverAction(paul.token, paul.client, tampered, "finish", null);
        assertThrows(SessionException.class, () -> rides.answerArrival(aminata.token, aminata.client, tampered, true));
        assertEquals(1, count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND arrival_held=1 AND arrival_answer IS NULL AND id='" + tampered + "'"),
                "the whole settlement is rolled back");
        assertEquals(315, Ledger.balance(jdbc, gate, Ledger.hold("ride", tampered.toString())));
        assertTrue(release(tampered).isEmpty());
        assertEquals("none", bonus(tampered, brice), "no bonus held either");
        jdbc.update("UPDATE ride_reservation SET commission_xaf=commission_xaf-1,driver_xaf=driver_xaf+1 WHERE gate_hash=? AND id=?", gate, tampered.toString());
        rides.answerArrival(aminata.token, aminata.client, tampered, true);
        assertArrayEquals(new int[] { 10, 5 }, bonuses(tampered));

        // Before the payout nothing is paid, and today's rides are not shown as pending (« visibles tous ensemble à partir
        // de 00 h »): the next payout is tomorrow at 04:00 in Douala (« Tout le jour versé à 4 h »).
        Instant midnight = Instant.parse("2026-10-29T23:00:00Z"), payout = Instant.parse("2026-10-30T03:00:00Z");
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 0, 0, 0, payout, 4),
                referrals.mine(brice.token, brice.client));
        assertTrue(pay.wallet(brice.token, brice.client).lines().isEmpty());
        assertEquals(new ReferralPayouts.Run(Instant.parse("2026-10-29T03:00:00Z"), 0, 0, 0), payAt(midnight),
                "at midnight they are pending, all together; nothing is paid before 04:00");

        // At 04:00 each bonus is paid once, in its own journal, from Ouimoon's revenue to the referrer's earnings.
        assertEquals(new ReferralPayouts.Run(payout, 6, 0, 0), payAt(payout));
        assertEquals("100:PAID", bonus(vip, brice));
        assertEquals(List.of(Ledger.REVENUE + ">" + Ledger.earnings(brice.account.toString()) + "=100"), payout(vip, brice));
        assertEquals(List.of(Ledger.REVENUE + ">" + Ledger.earnings(chantal.account.toString()) + "=50"), payout(vip, chantal));
        assertEquals(140, earnings(brice));
        assertEquals(70, earnings(chantal));
        assertEquals(363 + 78 + 26, revenue(), "W = C - Bclient - Bchauffeur, ride by ride");
        assertEquals(0, payAt(payout.plusSeconds(60)).paid(), "paid once");
        assertEquals(140, earnings(brice));

        // What each one sees: totals and dated lines, nothing about the referee's rides.
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 140, 3, 0, payout, 4), referrals.mine(brice.token, brice.client));
        assertEquals(70, referrals.mine(chantal.token, chantal.client).bonusesXaf());
        assertEquals(3, referrals.mine(chantal.token, chantal.client).bonusCount());
        assertEquals(0, referrals.mine(paul.token, paul.client).bonusesXaf(), "the driver's own shares are not bonuses");
        assertEquals(0, referrals.mine(paul.token, paul.client).bonusCount());
        assertEquals(0, referrals.mine(aminata.token, aminata.client).bonusesXaf());
        var briceLines = pay.wallet(brice.token, brice.client).lines();
        // The rides ended at the same time, so the order of these same-day lines is not significant.
        assertEquals(List.of("earnings:10:referral_bonus", "earnings:30:referral_bonus", "earnings:100:referral_bonus"),
                briceLines.stream().sorted(java.util.Comparator.comparingLong(l -> l.amountXaf()))
                        .map(l -> l.pocket() + ":" + l.amountXaf() + ":" + l.kind()).toList());
        // The payout's day only (30 October 2026 in Douala, its midnight), never the time the referee's ride ended.
        assertTrue(briceLines.stream().allMatch(l -> l.at().equals(midnight)));
        assertEquals(clock.instant(), pay.wallet(paul.token, paul.client).lines().stream().filter(l -> "settlement".equals(l.kind()))
                .findFirst().orElseThrow().at(), "the driver's own line keeps its time");
        assertTrue(pay.wallet(paul.token, paul.client).lines().stream().noneMatch(l -> "referral_bonus".equals(l.kind())));
        assertTrue(pay.wallet(paul.token, paul.client).lines().stream().anyMatch(l -> "settlement".equals(l.kind())));
        assertEquals(140, pay.wallet(brice.token, brice.client).earningsXaf());

        // Every franc: nothing left in a hold, and each release gave out exactly the price.
        for (UUID ride : List.of(vip, shared, tampered)) assertEquals(price(ride), released(ride));
        assertNoMoneyInHolds();
    }

    /**
     * Founder, 15 December 2026: on the grid below Yango a VIP owes 20 F and 10 F. A ride ordered before the change is
     * finished after it with its own price, commission and bonuses of 100 F and 50 F.
     */
    @Test void aVipOfTheGridBelowYangoOwes20And10WhileAnOlderRideKeepsItsTerms() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 50_000);
        UUID older = boarded(aminata, paul, Mode.VIP, 1);
        var before = quotes;
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()),
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), "launch-v3",
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        try {
            rides.presence(paul.token, paul.client, true, THERE);
            rides.driverAction(paul.token, paul.client, older, "finish", null);
            rides.answerArrival(aminata.token, aminata.client, older, true);
            assertEquals(3938, price(older));
            assertArrayEquals(new int[] { 100, 50 }, bonuses(older));
            assertEquals(3425, earnings(paul));

            UUID vip = finished(aminata, paul, Mode.VIP, 3);
            assertEquals(800, price(vip));
            assertArrayEquals(new int[] { 20, 10 }, bonuses(vip));
            assertEquals("20:HELD", bonus(vip, brice));
            assertEquals("10:HELD", bonus(vip, chantal));
            assertEquals(3425 + 697, earnings(paul));
            assertEquals(513 + 103, revenue());
            assertEquals(800, released(vip));
            assertNoMoneyInHolds();
        } finally { quotes = before; }
    }

    /**
     * Founder, 16 December 2026: « 5 F et 2 F » a shared seat, « Garder 20 F et 10 F » in VIP. A ride ordered before the
     * change keeps its 10 F and 5 F a seat.
     */
    @Test void aSharedSeatOwes5And2OnTheLatestGridWhileAnOlderRideKeepsItsTerms() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 50_000);
        var before = quotes;
        java.util.function.Function<String, PersistentQuoteService> selling = version -> new PersistentQuoteService(sessions, jdbc,
                new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()),
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), version,
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        try {
            quotes = selling.apply("launch-v3");
            UUID older = boarded(aminata, paul, Mode.SHARED, 3);
            quotes = selling.apply("launch-v4");
            rides.presence(paul.token, paul.client, true, THERE);
            rides.driverAction(paul.token, paul.client, older, "finish", null);
            rides.answerArrival(aminata.token, aminata.client, older, true);
            assertEquals(960, price(older));
            assertArrayEquals(new int[] { 30, 15 }, bonuses(older));

            UUID shared = finished(aminata, paul, Mode.SHARED, 3);
            assertEquals(960, price(shared), "the same price for the client");
            assertArrayEquals(new int[] { 15, 6 }, bonuses(shared));
            assertEquals("15:HELD", bonus(shared, brice));
            assertEquals("6:HELD", bonus(shared, chantal));
            UUID vip = finished(aminata, paul, Mode.VIP, 3);
            assertEquals(950, price(vip));
            assertArrayEquals(new int[] { 20, 10 }, bonuses(vip));
            assertEquals(836 + 836 + 827, earnings(paul), "the driver's share does not move with the bonuses");
            assertEquals(124 + 124 + 123, revenue());
            assertNoMoneyInHolds();
        } finally { quotes = before; }
    }

    /**
     * Founder, 21 December 2026: « VIP + 10% », « Moitié-moitié » (V97). A whole ride on launch-v7, from the order to the
     * driver's money: 1 050 F, the driver 877 F, Ouimoon 173 F, the VIP bonuses still 20 F and 10 F; a VIP ordered on
     * launch-v6 before the change keeps 950 F, 827 F and 123 F, and settles without a mismatch.
     */
    @Test void aVipOfTheGridPlusTenPercentSettlesHalfTheRiseToEachWhileAnOlderRideKeepsItsTerms() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 50_000);
        var before = quotes;
        java.util.function.Function<String, PersistentQuoteService> selling = version -> new PersistentQuoteService(sessions, jdbc,
                new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()),
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), version,
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        try {
            quotes = selling.apply("launch-v6");
            UUID older = boarded(aminata, paul, Mode.VIP, 3);
            quotes = selling.apply("launch-v7");
            rides.presence(paul.token, paul.client, true, THERE);
            rides.driverAction(paul.token, paul.client, older, "finish", null);
            rides.answerArrival(aminata.token, aminata.client, older, true);
            assertEquals(950, price(older), "a VIP ordered before keeps its price");
            assertEquals(827, earnings(paul));

            UUID vip = finished(aminata, paul, Mode.VIP, 3);
            assertEquals(1_050, price(vip));
            assertArrayEquals(new int[] { 20, 10 }, bonuses(vip));
            assertEquals("20:HELD", bonus(vip, brice));
            assertEquals("10:HELD", bonus(vip, chantal));
            assertEquals(827 + 877, earnings(paul), "half of the 100 F rise to the driver");
            assertEquals(123 + 173, revenue(), "the other half to Ouimoon");
            assertEquals(1_050, released(vip));
            assertNoMoneyInHolds();
        } finally { quotes = before; }
    }

    /**
     * Founder, 25 December 2026: « +25 % », « Moitié-moitié » as before, (V111). Three seats
     * on launch-v8, from the order to the driver's money: 1 440 F, the driver 1 076 F, Ouimoon 364 F, bonuses of 5 F and 2 F a
     * seat; a ride of five people ordered before the change still ends at its price. The same evening (« 85 % partout », V113),
     * the grid on sale gives him 85 %, and a ride ordered on launch-v8 keeps its parts. Founder, 30 December 2026: three shared
     * seats at most, the VIP at 900 F.
     */
    @Test void threeSeatsPlusTwentyFivePercentSettleHalfTheRiseToEachWhileARideOfFiveStillEnds() {
        Login paul = driver(phone(10), "CE 101-AB", 7, 5), aminata = login(phone(20)), brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 50_000);
        var before = quotes;
        java.util.function.Function<String, PersistentQuoteService> selling = version -> new PersistentQuoteService(sessions, jdbc,
                new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()),
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), version,
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        try {
            quotes = selling.apply("launch-v7");
            rides.presence(paul.token, paul.client, true, CENTRE, THERE);
            // The quote the version of 24 December gave to five people (today's refuses it), as it wrote it: searched, accepted,
            // paid, boarded and ended by the new version.
            var quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 3, CENTRE, THERE);
            var five = new com.waka.pricing.domain.PricingEngine().shared(new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc)
                    .findByVersion("launch-v7"), new BigDecimal("4500"), 5, false, false);
            assertEquals(1, jdbc.update("UPDATE quote SET passenger_count=5,total_xaf=? WHERE gate_hash=? AND id=?", five.priceXaf(), gate, quote.quoteId().toString()));
            rides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId());
            UUID older = rides.respond(paul.token, paul.client, rides.proposals(paul.token, paul.client).getFirst().proposalId(), true).reservationId();
            assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", older, "credit", null, null).applied());
            quotes = selling.apply("launch-v8");
            rides.driverAction(paul.token, paul.client, older, "board", rides.ride(aminata.token, aminata.client, older).boardingCode());
            rides.presence(paul.token, paul.client, true, THERE);
            assertEquals("finished", rides.driverAction(paul.token, paul.client, older, "finish", null).state());
            rides.answerArrival(aminata.token, aminata.client, older, true);
            assertEquals(1_900, price(older), "five seats at 380 F");
            long first = earnings(paul), kept = revenue();
            assertEquals(List.of(five.driverXaf(), five.commissionXaf()), List.of(first, kept));

            UUID three = finished(aminata, paul, Mode.SHARED, 3);
            assertEquals(1_440, price(three));
            assertArrayEquals(new int[] { 15, 6 }, bonuses(three));
            assertEquals("15:HELD", bonus(three, brice));
            assertEquals("6:HELD", bonus(three, chantal));
            assertEquals(first + 1_076, earnings(paul), "half of the rise to the driver");
            assertEquals(kept + 364, revenue(), "the other half to Ouimoon");
            assertEquals(1_440, released(three));

            // A price given on launch-v8 just before the installation, accepted, paid and ended just after.
            var given = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
            quotes = selling.apply(com.waka.controls.AppControls.DEFAULT_FARES);
            rides.presence(paul.token, paul.client, true, CENTRE);
            rides.search(aminata.token, aminata.client, UUID.randomUUID(), given.quoteId());
            UUID last = rides.respond(paul.token, paul.client, rides.proposals(paul.token, paul.client).getFirst().proposalId(), true).reservationId();
            assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", last, "credit", null, null).applied());
            rides.driverAction(paul.token, paul.client, last, "board", rides.ride(aminata.token, aminata.client, last).boardingCode());
            first = earnings(paul);
            kept = revenue();
            rides.presence(paul.token, paul.client, true, THERE);
            assertEquals("finished", rides.driverAction(paul.token, paul.client, last, "finish", null).state());
            rides.answerArrival(aminata.token, aminata.client, last, true);
            assertEquals(List.of(first + 359, kept + 121), List.of(earnings(paul), revenue()), "ordered on launch-v8, settled on its parts");
            UUID today = finished(aminata, paul, Mode.SHARED, 3), car = finished(aminata, paul, Mode.VIP, 4);
            assertEquals(List.of(1_740L, 900L), List.of(price(today), price(car)), "three seats at 580 F, the whole car");
            assertEquals(first + 359 + 1_479 + 765, earnings(paul), "85 % to the driver, by the seat and VIP");
            assertEquals(kept + 121 + 261 + 135, revenue(), "15 % to Ouimoon");
            assertArrayEquals(new int[] { 15, 6 }, bonuses(today));
            assertArrayEquals(new int[] { 20, 10 }, bonuses(car));
            assertNoMoneyInHolds();
        } finally { quotes = before; }
    }

    /**
     * « baisser le nombre de place de partagé à 3 places » (30 December 2026): whatever the file says (five seats here), the
     * shared seats of a car in town are three at most, all the groups a driver takes on his way together.
     */
    @Test void aCarInTownNeverCarriesMoreThanThreeSharedSeats() {
        Login paul = driver(phone(10), "CE 101-AB", 7, 5), aminata = login(phone(20)), brice = login(phone(21));
        java.util.function.Function<Integer, Boolean> offered = people -> {
            var quote = quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.SHARED, people, CENTRE, THERE);
            return rides.search(brice.token, brice.client, UUID.randomUUID(), quote.quoteId()).proposalPending();
        };
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        var two = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 2, CENTRE, THERE);
        rides.search(aminata.token, aminata.client, UUID.randomUUID(), two.quoteId());
        rides.respond(paul.token, paul.client, rides.proposals(paul.token, paul.client).getFirst().proposalId(), true);
        assertFalse(offered.apply(2), "two and two make four");
        assertTrue(rides.nearby(paul.token, paul.client).isEmpty(), "nor shown to him");
        assertTrue(offered.apply(1), "two and one make three");
        rides.respond(paul.token, paul.client, rides.proposals(paul.token, paul.client).getFirst().proposalId(), true);
        assertEquals(2, rides.driverRides(paul.token, paul.client).size());
    }

    @Test void aPartWithoutAnEligibleReferrerStaysWithOuimoon() {
        Login joseph = driver(phone(10), "CE 202-CD");        // driver without referrer
        Login clarisse = login(phone(20)), rodrigue = login(phone(21)), mireille = login(phone(22)), ibrahim = login(phone(23));
        Login gaston = login(phone(30)), florence = login(phone(31));
        attach(clarisse, gaston);
        attach(rodrigue, joseph);
        attach(mireille, florence);
        for (Login client : List.of(clarisse, rodrigue, mireille, ibrahim)) fund(client, 10_000);

        // Only the client's referrer: 10 F to Gaston, the driver's 5 F stay with Ouimoon.
        UUID first = finished(clarisse, joseph, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 10, 0 }, bonuses(first));
        assertEquals("10:HELD", bonus(first, gaston));
        assertEquals(41, revenue(), "the whole commission until the payout");
        // The driver is the client's referrer: no part for him on his own ride (team choice against fabricated rides).
        UUID own = finished(rodrigue, joseph, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(own));
        assertEquals(274 * 2, earnings(joseph), "only his share as the driver");
        assertEquals("none", bonus(own, joseph));
        assertEquals(41 + 41, revenue());
        // A closing referrer gets nothing (team choice): the part stays with Ouimoon.
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant().plus(Duration.ofDays(30)), ZoneOffset.UTC), gate, florence.account.toString());
        UUID closing = finished(mireille, joseph, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(closing));
        assertEquals("none", bonus(closing, florence));
        assertEquals(41 * 3, revenue());
        // No referrer at all.
        UUID none = finished(ibrahim, joseph, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(none));
        assertEquals(41 * 4, revenue());
        // At 04:00 the next day only Gaston is paid: 10 F out of the first ride's commission.
        assertEquals(1, payAt(payout()).paid());
        assertEquals(10, earnings(gaston));
        assertEquals(0, earnings(florence));
        assertEquals(31 + 41 + 41 + 41, revenue());
        for (UUID ride : List.of(first, own, closing, none)) assertEquals(315, released(ride));

        // R12: a finished city ride closes the window to attach a referrer, as client and as driver.
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(ibrahim, gaston)), "after a finished ride as client");
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(joseph, gaston)), "after a finished ride as driver");
        assertNoMoneyInHolds();
    }

    @Test void onePersonWhoReferredBothThePayerAndTheDriverReceivesBothButNeverOnHisOwnRide() {
        Login samuel = driver(phone(10), "CE 303-EF");        // driver, referred by Gaston
        Login sandrine = login(phone(20));                   // client, referred by Gaston
        Login gaston = login(phone(30)), florence = login(phone(31));
        attach(samuel, gaston);
        attach(sandrine, gaston);
        attach(gaston, florence);
        fund(sandrine, 10_000);

        UUID vip = finished(sandrine, samuel, Mode.VIP, 1);
        assertArrayEquals(new int[] { 100, 50 }, bonuses(vip));
        assertEquals("150:HELD", bonus(vip, gaston), "both parts, in one bonus");
        assertEquals(List.of(Ledger.earnings(samuel.account.toString()) + "=3425", Ledger.REVENUE + "=513"), release(vip));
        assertEquals(1, payAt(payout()).paid());
        assertEquals(150, earnings(gaston), "both parts");
        assertEquals(List.of(Ledger.REVENUE + ">" + Ledger.earnings(gaston.account.toString()) + "=150"), payout(vip, gaston),
                "in one line of its own journal");
        assertEquals(new PersistentReferralService.ReferralView(code(gaston), true, linkedAt(gaston), 150, 1, 0, next(), 4),
                referrals.mine(gaston.token, gaston.client));
        assertEquals(List.of("earnings:150:referral_bonus"), pay.wallet(gaston.token, gaston.client).lines().stream()
                .map(l -> l.pocket() + ":" + l.amountXaf() + ":" + l.kind()).toList());

        // Gaston rides with the driver he referred: no driver's part for him; his own referrer still gets the client's part.
        fund(gaston, 10_000);
        UUID his = finished(gaston, samuel, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 10, 0 }, bonuses(his));
        assertEquals("none", bonus(his, gaston));
        assertEquals("10:HELD", bonus(his, florence));
        assertEquals(1, payAt(payout()).paid());
        assertEquals(150, earnings(gaston));
        assertEquals(10, earnings(florence));
        assertEquals(363 + 31, revenue());
        assertNoMoneyInHolds();
    }

    /**
     * R05 window: twelve calendar months from the first paid service in Douala. 28 February 2024 at 23:30 UTC is already
     * 29 February at 00:30 in Douala; 2025 has no 29 February, so the window ends on 28 February 2025 at 00:30 in Douala,
     * that is 27 February at 23:30 UTC, and a ride ending exactly then gives nothing.
     */
    @Test void theWindowLastsTwelveCalendarMonthsInDoualaAndEndsOnTheLastValidDay() {
        clock.set(Instant.parse("2025-02-27T21:00:00Z"));
        Login herve = driver(phone(10), "CE 404-GH");         // driver, referred by Chantal
        Login aminata = login(phone(20));                    // client, referred by Brice
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(herve, chantal);
        attach(aminata, brice);
        fund(aminata, 10_000);

        // The first ride opens both windows (the first service of the client and of the driver): both parts are due.
        UUID first = finished(aminata, herve, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 10, 5 }, bonuses(first));
        // Its first service moved 13 months back: both windows are over, both parts stay with Ouimoon.
        move(first, Instant.parse("2024-01-27T21:00:00Z"));
        UUID late = finished(aminata, herve, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(late));
        assertEquals(41 + 41, revenue(), "nothing paid before the payout");

        move(first, Instant.parse("2024-02-28T23:30:00Z"));
        clock.set(Instant.parse("2025-02-27T23:29:59Z"));
        herve = login(phone(10));
        aminata = login(phone(20));
        UUID before = finished(aminata, herve, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 10, 5 }, bonuses(before), "one second before the end of the window");
        clock.advance(1);
        UUID atEnd = finished(aminata, herve, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(atEnd), "exactly at the end of the window: no bonus");
        assertEquals(4, payAt(payout()).paid());
        assertEquals(20, earnings(brice));
        assertEquals(10, earnings(chantal));
        assertEquals(26 + 41 + 26 + 41, revenue());
        assertNoMoneyInHolds();
    }

    /** R12: no bonus on a voyage, but a boarded voyage is a first service, for its client and for its driver. */
    @Test void aBoardedVoyagePaysNoBonusButOpensTheWindowOfItsClientAndOfItsDriver() {
        Login herve = driver(phone(10), "CE 505-JK");         // driver, referred by Chantal
        Login quentin = login(phone(20));                    // client, referred by Brice
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(herve, chantal);
        attach(quentin, brice);
        fund(quentin, 20_000);
        Instant start = clock.instant().plus(Duration.ofHours(3));
        var voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                3, Map.of("0-1", 6000));
        var seat = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        assertTrue(pay.pay(quentin.token, quentin.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        String code = voyages.myReservations(quentin.token, quentin.client).stream().filter(r -> r.reservationId().equals(seat.reservationId()))
                .findFirst().orElseThrow().boardingCode();
        assertEquals("boarded", voyages.board(herve.token, herve.client, voyage.voyageId(), code).state());
        // Founder, 22 December 2026: 30 % of his part at boarding, the rest once the passenger said that he has arrived.
        assertEquals(1620, earnings(herve));
        jdbc.update("UPDATE voyage_stop SET planned_at=TIMESTAMPADD(HOUR,-8,planned_at) WHERE gate_hash=? AND voyage_id=?", gate, voyage.voyageId().toString());
        voyages.confirmArrival(quentin.token, quentin.client, seat.reservationId());
        assertEquals(5400, earnings(herve));
        assertEquals(600, revenue());
        assertEquals(0, earnings(brice), "no bonus on a voyage");
        assertEquals(0, earnings(chantal));

        // The voyage was 13 months ago: both windows started then and are over.
        LocalDateTime then = LocalDateTime.ofInstant(Instant.parse("2025-09-29T10:00:00Z"), ZoneOffset.UTC);
        jdbc.update("UPDATE voyage_reservation SET boarded_at=?,ended_at=? WHERE gate_hash=? AND id=?", then, then, gate, seat.reservationId().toString());
        UUID ride = finished(quentin, herve, Mode.SHARED, 1);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(ride));
        assertEquals(600 + 41, revenue());
        assertEquals(0, earnings(brice) + earnings(chantal));
        assertNoMoneyInHolds();
    }

    /**
     * R05 excludes a course totally free for the client. A 100 % launch offer still leaves 100 F to the client
     * (PromotionService.MIN_TO_PAY_XAF), so its ride is not free and both parts are due; a ride whose offer covers the
     * whole price cannot even be stored (CHECK discount_xaf < price_xaf). The rule itself is proven in ReferralBonusesTest.
     */
    @Test void aHundredPercentOfferStillLeavesTheClient100FToPaySoTheRideIsNotFree() {
        Login paul = driver(phone(10), "CE 606-LM");          // driver, referred by Chantal
        Login aminata = login(phone(20));                    // client, referred by Brice
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 10_000);
        firstRideOffer(100);

        UUID ride = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(315, price(ride));
        assertEquals(215, jdbc.queryForObject("SELECT discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", Integer.class, gate, ride.toString()));
        assertEquals(10_000 - 100, Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString())), "the client paid 100 F himself");
        assertArrayEquals(new int[] { 10, 5 }, bonuses(ride));
        assertEquals(41, revenue());
        assertEquals(2, payAt(payout()).paid());
        assertEquals(26, revenue());
        assertEquals(315, released(ride));
        assertThrows(org.springframework.dao.DataAccessException.class, () -> jdbc.update(
                "UPDATE ride_reservation SET discount_xaf=price_xaf WHERE gate_hash=? AND id=?", gate, ride.toString()),
                "a ride entirely paid by an offer cannot be stored");
        assertNoMoneyInHolds();
    }

    /**
     * K117 (founder, 31 December 2026), 50 F less on the first rides of somebody who gave their sponsor's code: nothing before
     * the team starts it, nothing without a sponsor, and neither the driver nor the sponsor loses anything by it.
     */
    @Test void whoGaveTheirSponsorsCodePays50FLessOnTheirFirstRidesWhileTheOfferRuns() {
        var offers = new PromotionService(sessions, admin, jdbc);
        Login paul = driver(phone(10), "CE 607-LM");
        Login aminata = login(phone(20)), brice = login(phone(30)), sandrine = login(phone(40));
        attach(aminata, brice);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        var none = new PersistentReferralService.AdvantageView(null, null, null, false);
        assertEquals(none, referrals.advantage(aminata.token, aminata.client), "off until the team starts it");
        assertTrue(offers.offers(aminata.token, aminata.client, true).isEmpty());

        UUID offer = referredOffer(50, 2, 1_000);
        Instant until = clock.instant().truncatedTo(java.time.temporal.ChronoUnit.MICROS).plus(Duration.ofDays(30));
        var announced = new PersistentReferralService.AdvantageView(50, 2, until, false);
        assertEquals(announced, referrals.advantage(aminata.token, aminata.client));
        assertEquals(announced, referrals.advantage(sandrine.token, sandrine.client), "announced too to who could still give a code");
        var mine = offers.offers(aminata.token, aminata.client, true);
        assertEquals(List.of("referred:50:2"), mine.stream().map(o -> o.kind() + ":" + o.discountValue() + ":" + o.ridesLeft()).toList());
        assertTrue(offers.offers(aminata.token, aminata.client, false).isEmpty(), "the installed apps refuse a kind they do not know");
        assertTrue(offers.offers(sandrine.token, sandrine.client, true).isEmpty(), "no sponsor, no discount");

        UUID full = finished(sandrine, paul, Mode.SHARED, 1);
        assertEquals(0, discount(full));
        long commission = revenue(), driver = earnings(paul);
        assertEquals(10_000 - 315, Ledger.balance(jdbc, gate, Ledger.account(sandrine.account.toString())));

        UUID first = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(50, discount(first));
        assertEquals(10_000 - 265, Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString())));
        assertEquals(2 * driver, earnings(paul), "the driver earns the same");
        assertEquals(2 * commission, revenue(), "the commission is whole: the offer has its own account");
        assertEquals(-50, Ledger.balance(jdbc, gate, PromotionService.ACCOUNT));
        assertArrayEquals(new int[] { 10, 0 }, bonuses(first), "her sponsor gets his bonus all the same");
        assertEquals(1, offers.offers(aminata.token, aminata.client, true).getFirst().ridesLeft());

        // A ride given up gives its discount back: it counts for nothing.
        UUID givenUp = paidNotBoarded(aminata, paul);
        assertEquals(50, discount(givenUp));
        assertEquals(265L, rides.cancelByClient(aminata.token, aminata.client, givenUp).refundXaf());
        assertEquals(50, spent(offer));
        assertEquals(1, offers.offers(aminata.token, aminata.client, true).getFirst().ridesLeft());

        UUID second = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(50, discount(second));
        assertTrue(offers.offers(aminata.token, aminata.client, true).isEmpty());
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)), "two rides, not one more");
        assertEquals(100, spent(offer));
        assertNoMoneyInHolds();
    }

    /** K119: a sponsor the founder gave is no code the person gave: no discount, and the sponsor's bonus as for anybody. */
    @Test void aSponsorGivenByTheFounderOpensNoDiscountButPaysTheSponsor() {
        var offers = new PromotionService(sessions, admin, jdbc);
        Login paul = driver(phone(10), "CE 609-LM");
        Login aminata = login(phone(20)), brice = login(phone(30));
        attach(aminata, brice);
        jdbc.update("UPDATE referral_link SET source='founder' WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        fund(aminata, 10_000);
        referredOffer(50, 5, 1_000);
        assertTrue(offers.offers(aminata.token, aminata.client, true).isEmpty());
        UUID ride = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(0, discount(ride));
        assertEquals(10_000 - 315, Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString())));
        assertArrayEquals(new int[] { 10, 0 }, bonuses(ride));
        assertNoMoneyInHolds();
    }

    /** « À ton tour »: while the offer runs, after a first ride, and until somebody gave their code. */
    @Test void itIsTimeToShareOnesOwnLinkAfterAFirstRideAndUntilSomebodyGaveIt() {
        Login paul = driver(phone(10), "CE 608-LM");
        Login aminata = login(phone(20)), sandrine = login(phone(40));
        fund(aminata, 10_000);
        UUID went = finished(aminata, paul, Mode.SHARED, 1);
        assertFalse(referrals.advantage(aminata.token, aminata.client).invite(), "nothing while the offer is off");
        UUID offer = referredOffer(50, 5, 1_000);
        assertTrue(referrals.advantage(aminata.token, aminata.client).invite());
        assertFalse(referrals.advantage(sandrine.token, sandrine.client).invite(), "no ride yet");
        // Not after a ride that went wrong: a « Non » on arrival, money still waiting.
        String trouble = "UPDATE ride_reservation SET arrival_asked_at=ended_at,arrival_answer=?,arrival_answered_at=IF(? IS NULL,NULL,ended_at),arrival_held=?,dispute_until=? WHERE gate_hash=? AND client_account_id=?";
        LocalDateTime later = LocalDateTime.ofInstant(clock.instant().plus(Duration.ofHours(4)), ZoneOffset.UTC);
        jdbc.update(trouble, "no", "no", null, later, gate, aminata.account.toString());
        assertFalse(referrals.advantage(aminata.token, aminata.client).invite(), "she said she had not arrived");
        jdbc.update(trouble, null, null, 1, later, gate, aminata.account.toString());
        assertFalse(referrals.advantage(aminata.token, aminata.client).invite(), "nobody knows yet whether she arrived");
        jdbc.update(trouble, "yes", "yes", null, later, gate, aminata.account.toString());
        assertTrue(referrals.advantage(aminata.token, aminata.client).invite());
        String incident = UUID.randomUUID().toString(), mac = "a".repeat(64);
        LocalDateTime at = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,"
                + "category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) VALUES (?,?,'ride',?,?,'client',?,?,'behaviour','open',1,1,?,?,?,?)",
                gate, incident, went.toString(), aminata.account.toString(), aminata.account.toString(), paul.account.toString(), mac, mac, at, at);
        assertFalse(referrals.advantage(aminata.token, aminata.client).invite(), "she reported something on that ride");
        jdbc.update("DELETE FROM incident WHERE gate_hash=? AND id=?", gate, incident);
        assertFalse(referrals.advantage(paul.token, paul.client).invite(), "a driver is not asked for driving");
        attach(sandrine, aminata);
        assertFalse(referrals.advantage(aminata.token, aminata.client).invite(), "she sponsors somebody already");

        // What is left no longer covers one whole person: nobody new is promised it, who has it keeps it while it lasts.
        jdbc.update("UPDATE promotion SET spent_xaf=751 WHERE gate_hash=? AND id=?", gate, offer.toString());
        assertEquals(new PersistentReferralService.AdvantageView(null, null, null, false), referrals.advantage(sandrine.token, sandrine.client));
        fund(sandrine, 10_000);
        assertEquals(50, discount(finished(sandrine, paul, Mode.SHARED, 1)));
        jdbc.update("UPDATE promotion SET spent_xaf=1000 WHERE gate_hash=? AND id=?", gate, offer.toString());
        assertEquals(0, discount(finished(sandrine, paul, Mode.SHARED, 1)), "the budget is never passed");
        jdbc.update("UPDATE promotion SET spent_xaf=0,state='paused' WHERE gate_hash=? AND id=?", gate, offer.toString());
        assertNull(referrals.advantage(sandrine.token, sandrine.client).discountXaf());
        assertEquals(0, discount(finished(sandrine, paul, Mode.SHARED, 1)), "paused, it gives nothing");
    }

    /** A sponsor written straight into the database, an offer too: neither gives a discount once the seals are on. */
    @Test void aSponsorOrAnOfferWrittenByHandGivesNothing() {
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock);
        var offers = new PromotionService(sessions, admin, jdbc);
        Login aminata = login(phone(20)), sandrine = login(phone(40)), brice = login(phone(30));
        referredOffer(5_000, 10, 50_000);
        assertNull(referrals.advantage(aminata.token, aminata.client).discountXaf(), "an offer nobody created in the administration");

        agent = login(AGENT);
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.PROMOTIONS, AdminFunction.HABILITATIONS));
        adminToken = openSession(agent);
        offers.create(agent.token, agent.client, adminToken, new PromotionService.Draft(UUID.randomUUID(), "referred", null, "Offre des filleuls", "amount", 50, 50, 5,
                null, 50_000, null, clock.instant().plus(Duration.ofDays(90))));
        jdbc.update("UPDATE promotion SET state='ended' WHERE gate_hash=? AND discount_value=5000", gate);
        int active = count("SELECT COUNT(*) FROM promotion WHERE gate_hash=? AND state='active'");
        assertEquals(1, active, "the founder's own offer runs at once");
        jdbc.update("INSERT INTO referral_link (gate_hash,account_id,referrer_account_id,linked_at,source) VALUES (?,?,?,?,'self_service')", gate,
                sandrine.account.toString(), brice.account.toString(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        assertTrue(offers.offers(sandrine.token, sandrine.client, true).isEmpty(), "a sponsor nobody gave");
        attach(aminata, brice);
        assertEquals(1, offers.offers(aminata.token, aminata.client, true).size());
        assertEquals(50, referrals.advantage(aminata.token, aminata.client).discountXaf());
    }

    /**
     * Review of 5 December 2026: a code typed during the first ride, once paid, used to pay its referrer at the end of
     * that ride. Now no referrer is attached while the account takes part in a paid service not yet over, as client or
     * driver, ride or voyage; before the payment it still is (R12 counts only completed paid services).
     */
    @Test void noReferrerIsAttachedDuringAPaidServiceNotYetOver() {
        Login joseph = driver(phone(10), "CE 707-NP");
        Login clarisse = login(phone(20)), mireille = login(phone(21));
        Login gaston = login(phone(30)), florence = login(phone(31));
        fund(clarisse, 10_000);

        // K109: the tab and the question are there before the first paid ride only.
        assertEquals(new PersistentReferralService.InvitationView(true, true), referrals.invitation(clarisse.token, clarisse.client));
        assertEquals(new PersistentReferralService.InvitationView(true, true), referrals.invitation(joseph.token, joseph.client));
        UUID ride = paidNotBoarded(clarisse, joseph);
        assertEquals(new PersistentReferralService.InvitationView(false, false), referrals.invitation(clarisse.token, clarisse.client));
        assertEquals(new PersistentReferralService.InvitationView(false, false), referrals.invitation(joseph.token, joseph.client));
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(clarisse, gaston)), "paid, the driver on his way");
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(joseph, gaston)), "the driver of that ride");
        assertEquals("driver_arrived", rides.driverAction(joseph.token, joseph.client, ride, "arrive", null).state());
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(clarisse, gaston)), "the driver has arrived");
        rides.driverAction(joseph.token, joseph.client, ride, "board", rides.ride(clarisse.token, clarisse.client, ride).boardingCode());
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(clarisse, gaston)), "boarded, during her first ride");
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(joseph, gaston)));
        rides.presence(joseph.token, joseph.client, true, THERE);
        assertEquals("finished", rides.driverAction(joseph.token, joseph.client, ride, "finish", null).state());
        rides.answerArrival(clarisse.token, clarisse.client, ride, true);
        assertArrayEquals(new int[] { 0, 0 }, bonuses(ride));
        assertEquals(0, earnings(gaston));
        assertEquals(41, revenue(), "the whole commission stays with Ouimoon");
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(clarisse, gaston)), "after the ride");
        assertEquals(new PersistentReferralService.InvitationView(false, false), referrals.invitation(clarisse.token, clarisse.client));
        assertEquals(new PersistentReferralService.InvitationView(false, false), referrals.invitation(joseph.token, joseph.client));
        assertFalse(referrals.mine(clarisse.token, clarisse.client).referrerAttached());

        // A paid voyage seat not yet boarded closes the window of its client and of the voyage's driver.
        Login herve = driver(phone(11), "CE 708-QR");
        Login quentin = login(phone(22));
        fund(quentin, 20_000);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                3, Map.of("0-1", 6000));
        var seat = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        assertTrue(pay.pay(quentin.token, quentin.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(quentin, florence)), "a paid seat");
        assertEquals(ReferralException.Code.WINDOW_CLOSED, refusal(() -> attach(herve, florence)), "the driver of a paid seat");

        // Accepted but not paid yet: the referrer is attached and the ride, once paid and finished, pays his part.
        fund(mireille, 10_000);
        UUID first = accepted(mireille, joseph, Mode.SHARED, 1);
        attach(mireille, florence);
        assertTrue(referrals.mine(mireille.token, mireille.client).referrerAttached());
        assertTrue(pay.pay(mireille.token, mireille.client, UUID.randomUUID(), "ride", first, "credit", null, null).applied());
        rides.driverAction(joseph.token, joseph.client, first, "board", rides.ride(mireille.token, mireille.client, first).boardingCode());
        rides.presence(joseph.token, joseph.client, true, THERE);
        rides.driverAction(joseph.token, joseph.client, first, "finish", null);
        rides.answerArrival(mireille.token, mireille.client, first, true);
        assertArrayEquals(new int[] { 10, 0 }, bonuses(first));
        assertEquals(6000, Ledger.balance(jdbc, gate, Ledger.hold("voyage", seat.reservationId().toString())),
                "only the voyage seat, paid and not yet boarded, waits in its hold");
    }

    /**
     * Two rides whose referrers are crossed (Brice referred the first client and the second driver, Chantal the first
     * driver and the second client) finish at the same time: both are settled and every part is paid. Authenticated
     * operations also queue on the session gate, so this cannot show a deadlock by itself: the lock order is proven in
     * ReferralBonusesTest.
     */
    @Test void twoRidesWhoseReferrersAreCrossedFinishAtTheSameTime() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        attach(sandrine, chantal);
        attach(samuel, brice);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID one = boarded(aminata, paul, Mode.SHARED, 1);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID two = boarded(sandrine, samuel, Mode.SHARED, 1);

        rides.presence(paul.token, paul.client, true, THERE);
        rides.presence(samuel.token, samuel.client, true, THERE);
        var ready = new java.util.concurrent.CountDownLatch(1);
        var pool = java.util.concurrent.Executors.newFixedThreadPool(2);
        try {
            // The money moves with the answers of the clients (founder, 29 December 2026): these come at the same time.
            assertEquals("finished", rides.driverAction(paul.token, paul.client, one, "finish", null).state());
            assertEquals("finished", rides.driverAction(samuel.token, samuel.client, two, "finish", null).state());
            var first = pool.submit(() -> { ready.await(); return rides.answerArrival(aminata.token, aminata.client, one, true).state(); });
            var second = pool.submit(() -> { ready.await(); return rides.answerArrival(sandrine.token, sandrine.client, two, true).state(); });
            ready.countDown();
            assertEquals("confirmed", first.get(30, java.util.concurrent.TimeUnit.SECONDS));
            assertEquals("confirmed", second.get(30, java.util.concurrent.TimeUnit.SECONDS));
        } finally {
            pool.shutdownNow();
        }
        assertArrayEquals(new int[] { 10, 5 }, bonuses(one));
        assertArrayEquals(new int[] { 10, 5 }, bonuses(two));
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(one, brice), bonus(one, chantal)));
        assertEquals(List.of("10:HELD", "5:HELD"), List.of(bonus(two, chantal), bonus(two, brice)));
        assertEquals(41 + 41, revenue());
        assertEquals(4, payAt(payout()).paid());
        assertEquals(15, earnings(brice));
        assertEquals(15, earnings(chantal));
        assertEquals(26 + 26, revenue());
        assertNoMoneyInHolds();
    }

    /**
     * « Tout le jour versé à 4 h » (founder, 6 December 2026): a ride ending at about 11:00 in Douala is acquired 4 hours
     * later, shown as pending from midnight, and paid with all of its day at 04:00 the next day, not one microsecond
     * before. A server stopped at 04:00 catches up at its next run (here at 06:00, two servers starting at once): each
     * bonus is paid by one run only, and a restart pays nothing twice. The line is dated by the payout day.
     */
    @Test void theBonusesArePaidAt4TheNextDayNotBeforeAndOnceDespiteAConcurrentRunAndARestart() throws Exception {
        Login paul = driver(phone(10), "CE 901-AB");          // driver, referred by Chantal
        Login aminata = login(phone(20));                    // client, referred by Brice
        Login brice = login(phone(30)), chantal = login(phone(31));
        attach(aminata, brice);
        attach(paul, chantal);
        fund(aminata, 10_000);
        UUID ride = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(endedAt(ride).plus(Duration.ofHours(4)), disputeUntil(ride));
        Instant midnight = Instant.parse("2026-10-29T23:00:00Z");   // 30 October, 00:00 in Douala
        Instant payout = Instant.parse("2026-10-30T03:00:00Z");     // 30 October, 04:00 in Douala
        assertEquals(payout, ReferralBonuses.payoutOf(endedAt(ride)));
        assertEquals(payout, ReferralBonuses.nextPayout(endedAt(ride)));

        assertEquals(new ReferralPayouts.Run(Instant.parse("2026-10-29T03:00:00Z"), 0, 0, 0), payAt(midnight),
                "acquired since the afternoon, pending from midnight");
        assertEquals(new ReferralPayouts.Run(Instant.parse("2026-10-29T03:00:00Z"), 0, 0, 0), payAt(payout.minusNanos(1_000)),
                "but paid at 04:00 only");
        assertEquals(10, ReferralBonuses.pending(jdbc, gate, brice.account.toString(), payout.minusNanos(1_000)));
        assertEquals("10:HELD", bonus(ride, brice));
        assertEquals(0, earnings(brice));

        payoutClock.set(payout.plus(Duration.ofHours(2)));
        var other = new ReferralPayouts(jdbc, manager, gate, payoutClock);
        var ready = new java.util.concurrent.CountDownLatch(1);
        var pool = java.util.concurrent.Executors.newFixedThreadPool(2);
        try {
            var first = pool.submit(() -> { ready.await(); return payouts.payDue(); });
            var second = pool.submit(() -> { ready.await(); return other.payDue(); });
            ready.countDown();
            var one = first.get(30, java.util.concurrent.TimeUnit.SECONDS);
            var two = second.get(30, java.util.concurrent.TimeUnit.SECONDS);
            assertEquals(payout, one.boundary(), "caught up for the 04:00 payout missed");
            assertEquals(2, one.paid() + two.paid(), "each bonus by one run only");
            assertEquals(0, one.failed() + two.failed());
        } finally {
            pool.shutdownNow();
        }
        assertEquals("10:PAID", bonus(ride, brice));
        assertEquals("5:PAID", bonus(ride, chantal));
        assertEquals(10, earnings(brice));
        assertEquals(5, earnings(chantal));
        assertEquals(26, revenue());

        // A restart: a new run the same day, then days later, finds nothing to pay (a paid bonus is not even tried).
        assertEquals(new ReferralPayouts.Run(payout, 0, 0, 0), new ReferralPayouts(jdbc, manager, gate, payoutClock).payDue());
        payoutClock.set(payout.plus(Duration.ofDays(3)));
        assertEquals(new ReferralPayouts.Run(payout.plus(Duration.ofDays(3)), 0, 0, 0), new ReferralPayouts(jdbc, manager, gate, payoutClock).payDue());
        assertEquals(List.of(Ledger.REVENUE + ">" + Ledger.earnings(brice.account.toString()) + "=10"), payout(ride, brice));
        assertEquals(2, count("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND journal LIKE '" + ReferralBonuses.PAYOUT_JOURNAL + "%'"));
        assertEquals(1, count("SELECT COUNT(*) FROM referral_bonus WHERE gate_hash=? AND state='PAID' AND payout_midnight='"
                + LocalDateTime.ofInstant(payout, ZoneOffset.UTC) + "' AND beneficiary_account_id='" + brice.account + "'"),
                "the boundary it was paid for");
        assertEquals(List.of(new PaymentService.WalletLine(midnight, "earnings", 10, "referral_bonus")), pay.wallet(brice.token, brice.client).lines(),
                "dated by the payout day only");
        assertEquals(26, revenue());
        assertNoMoneyInHolds();
    }

    /**
     * Review 7, M2, and the founder's decision « Tout le jour versé à 4 h » (6 December 2026): on Monday a referee rides at
     * 10:00 and another at 23:30 in Douala. On Monday neither is shown (rides of today); from Tuesday 00:00 both are pending
     * together, and both are paid together on Tuesday at 04:00, although the first was past its window since 14:00. So
     * neither the pending total nor the payout tells that one of them rode late in the evening.
     */
    @Test void aRideAt10AndOneAt2330OnMondayArePendingTogetherFromMidnightAndPaidTogetherOnTuesdayAt4() {
        clock.set(Instant.parse("2026-11-02T08:50:00Z"));     // Monday 2 November, 09:50 in Douala
        Login paul = driver(phone(10), "CE 902-AB");
        Login aminata = login(phone(20)), sandrine = login(phone(21)), brice = login(phone(30));
        attach(aminata, brice);
        attach(sandrine, brice);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID morning = boarded(aminata, paul, Mode.SHARED, 1);
        clock.set(Instant.parse("2026-11-02T09:00:00Z"));     // 10:00 in Douala
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, morning, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, morning, true);
        assertEquals(Instant.parse("2026-11-02T13:00:00Z"), disputeUntil(morning), "past its window at 14:00 in Douala");

        clock.set(Instant.parse("2026-11-02T22:20:00Z"));     // 23:20 in Douala: the sessions of the morning are over
        paul = login(phone(10));
        sandrine = login(phone(21));
        UUID late = boarded(sandrine, paul, Mode.SHARED, 1);
        clock.set(Instant.parse("2026-11-02T22:30:00Z"));     // 23:30 in Douala
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, late, "finish", null).state());
        rides.answerArrival(sandrine.token, sandrine.client, late, true);
        assertEquals(Instant.parse("2026-11-03T02:30:00Z"), disputeUntil(late), "Tuesday 03:30 in Douala");
        Instant tuesday = Instant.parse("2026-11-02T23:00:00Z"), payout = Instant.parse("2026-11-03T03:00:00Z");
        brice = login(phone(30));
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 0, 0, 0, payout, 4),
                referrals.mine(brice.token, brice.client), "rides of today are never shown");
        // Until the last instant of Monday in Douala they are rides of today; from Tuesday 00:00 both are pending.
        assertEquals(0, ReferralBonuses.pending(jdbc, gate, brice.account.toString(), Instant.parse("2026-11-02T22:59:59.999999Z")));
        assertEquals(20, ReferralBonuses.pending(jdbc, gate, brice.account.toString(), tuesday));

        // Tuesday 00:00, then the last instant before 04:00: nothing is paid, the morning's ride neither.
        assertEquals(0, payAt(tuesday).paid(), "Tuesday 00:00: the payout is at 04:00");
        assertEquals(0, payAt(payout.minusNanos(1_000)).paid(), "one microsecond before 04:00");
        assertEquals(List.of("10:HELD", "10:HELD"), List.of(bonus(morning, brice), bonus(late, brice)));
        clock.set(Instant.parse("2026-11-02T23:10:00Z"));     // Tuesday 00:10
        brice = login(phone(30));
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 0, 0, 20, payout, 4),
                referrals.mine(brice.token, brice.client), "pending from midnight, all together, paid at 04:00");

        // Tuesday 04:00: both together, each in its own journal, dated by the payout day only.
        assertEquals(new ReferralPayouts.Run(payout, 2, 0, 0), payAt(payout));
        assertEquals(List.of("10:PAID", "10:PAID"), List.of(bonus(morning, brice), bonus(late, brice)));
        assertEquals(20, earnings(brice));
        assertEquals(List.of(new PaymentService.WalletLine(tuesday, "earnings", 10, "referral_bonus"),
                new PaymentService.WalletLine(tuesday, "earnings", 10, "referral_bonus")), pay.wallet(brice.token, brice.client).lines());
        clock.set(Instant.parse("2026-11-03T03:10:00Z"));     // Tuesday 04:10
        brice = login(phone(30));
        assertEquals(new PersistentReferralService.ReferralView(code(brice), false, null, 20, 2, 0, payout.plus(Duration.ofDays(1)), 4),
                referrals.mine(brice.token, brice.client), "paid, they leave the pending total for the received one");
        assertNoMoneyInHolds();
    }

    // ---- Rides ----

    /** A paid ride, boarded and not yet finished. */
    private UUID boarded(Login rider, Login driver, Mode mode, int seats) {
        UUID id = accepted(rider, driver, mode, seats);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
    /** A paid shared ride of one place, not boarded yet. */
    private UUID paidNotBoarded(Login rider, Login driver) {
        UUID id = accepted(rider, driver, Mode.SHARED, 1);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        return id;
    }
    private UUID accepted(Login rider, Login driver, Mode mode, int seats) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), mode, seats, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        return rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
    }
    private UUID finished(Login rider, Login driver, Mode mode, int seats) {
        UUID id = boarded(rider, driver, mode, seats);
        rides.presence(driver.token, driver.client, true, THERE);
        assertEquals("finished", rides.driverAction(driver.token, driver.client, id, "finish", null).state());
        rides.answerArrival(rider.token, rider.client, id, true);
        return id;
    }
    /** Test data: the ride is moved back in time, as if it had been carried out then. */
    private void move(UUID ride, Instant at) {
        LocalDateTime then = LocalDateTime.ofInstant(at, ZoneOffset.UTC);
        jdbc.update("UPDATE ride_reservation SET created_at=?,boarded_at=?,ended_at=? WHERE gate_hash=? AND id=?", then, then, then, gate, ride.toString());
    }
    private long price(UUID ride) {
        return jdbc.queryForObject("SELECT price_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", Long.class, gate, ride.toString());
    }
    private int[] bonuses(UUID ride) {
        return jdbc.queryForObject("SELECT client_referrer_bonus_xaf,driver_referrer_bonus_xaf FROM ride_reservation WHERE gate_hash=? AND id=?",
                (rs, n) -> new int[] { rs.getInt(1), rs.getInt(2) }, gate, ride.toString());
    }
    /** {@code amount:STATE} of the bonus the ride owes {@code who}, or none. */
    private String bonus(UUID ride, Login who) {
        var rows = jdbc.query("SELECT CONCAT(amount_xaf,':',state) FROM referral_bonus WHERE gate_hash=? AND ride_id=? AND beneficiary_account_id=?",
                (rs, n) -> rs.getString(1), gate, ride.toString(), who.account.toString());
        return rows.isEmpty() ? "none" : rows.getFirst();
    }
    /** The lines of the journal that paid {@code who} his bonus on the ride. */
    private List<String> payout(UUID ride, Login who) {
        return jdbc.query("SELECT e.debit_account,e.credit_account,e.amount_xaf FROM ledger_entry e JOIN referral_bonus b ON b.gate_hash=e.gate_hash "
                + "AND e.journal=CONCAT('" + ReferralBonuses.PAYOUT_JOURNAL + "',b.id) WHERE b.gate_hash=? AND b.ride_id=? AND b.beneficiary_account_id=? "
                + "ORDER BY e.line_no", (rs, n) -> rs.getString(1) + ">" + rs.getString(2) + "=" + rs.getLong(3), gate, ride.toString(), who.account.toString());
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
    private Instant endedAt(UUID ride) {
        return jdbc.queryForObject("SELECT ended_at FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    private Instant disputeUntil(UUID ride) {
        return jdbc.queryForObject("SELECT dispute_until FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    private int count(String query) { return jdbc.queryForObject(query, Integer.class, gate); }
    private List<String> release(UUID ride) {
        return jdbc.query("SELECT credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no",
                (rs, n) -> rs.getString(1) + "=" + rs.getLong(2), gate, "release:" + Ledger.hold("ride", ride.toString()));
    }
    private long released(UUID ride) {
        return jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND journal=?", Long.class,
                gate, "release:" + Ledger.hold("ride", ride.toString()));
    }
    /** A launch offer on the first ride of every client, paid by Ouimoon (K43), as the administration would create it. */
    private void firstRideOffer(int percent) {
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,"
                + "budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'first_rides',NULL,'Première course offerte',"
                + "'percent',?,50000,1,NULL,100000,0,?,?,'active',?,?,?)", gate, UUID.randomUUID().toString(), percent, now.minusHours(1),
                now.plusDays(30), UUID.randomUUID().toString(), now, now);
    }
    /** The offer of those who gave their sponsor's code (K117), as the administration would create it. */
    private UUID referredOffer(int discount, int ridesEach, long budget) {
        UUID id = UUID.randomUUID();
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,"
                + "budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'referred',NULL,'Offre des filleuls',"
                + "'amount',?,?,?,0,?,0,?,?,'active',?,?,?)", gate, id.toString(), discount, discount, ridesEach, budget, now.minusHours(1),
                now.plusDays(30), UUID.randomUUID().toString(), now, now);
        return id;
    }
    private int discount(UUID ride) {
        return jdbc.queryForObject("SELECT discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", Integer.class, gate, ride.toString());
    }
    private long spent(UUID offer) { return jdbc.queryForObject("SELECT spent_xaf FROM promotion WHERE gate_hash=? AND id=?", Long.class, gate, offer.toString()); }
    private long earnings(Login who) { return Ledger.balance(jdbc, gate, Ledger.earnings(who.account.toString())); }
    private long revenue() { return Ledger.balance(jdbc, gate, Ledger.REVENUE); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }
    private void assertNoMoneyInHolds() {
        assertEquals(0L, jdbc.queryForObject("SELECT COALESCE(SUM(CASE WHEN credit_account LIKE 'hold:%' THEN amount_xaf "
                + "WHEN debit_account LIKE 'hold:%' THEN -amount_xaf ELSE 0 END),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate),
                "no money left in a hold");
    }

    // ---- Referrals ----

    private String code(Login who) { return referrals.mine(who.token, who.client).referralCode(); }
    private void attach(Login who, Login referrer) { referrals.attach(who.token, who.client, code(referrer)); }
    private Instant linkedAt(Login who) { return referrals.mine(who.token, who.client).attachedAt(); }
    private static ReferralException.Code refusal(Runnable action) { return assertThrows(ReferralException.class, action::run).code(); }

    // ---- People ----

    /** An approved taxi driver (missing vehicle pieces waived by the agent, as the founder allows). */
    private Login driver(String phone, String plate) { return driver(phone, plate, 5, 4); }
    private Login driver(String phone, String plate, int total, int seats) {
        Login driver = login(phone);
        UUID app = applications.create(driver.token, driver.client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, driver.client, app, UUID.randomUUID(), 1, new VehicleFields("Toyota", "Corolla", 2020, "Jaune", plate, total, seats, "holder"));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, driver.client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : applications.requirements(driver.token, driver.client, app)) {
            if (requirement.requiredForSubmission()) {
                documents.upload(driver.token, driver.client, app, requirement.code(), UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
            }
        }
        IdentityVideoFixtures.accepted(jdbc, gate, driver.account, clock.instant());
        applications.submit(driver.token, driver.client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        if (agent == null) {
            agent = login(AGENT);
            admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION));
            adminToken = openSession(agent);
        }
        var detail = reviews.detail(agent.token, agent.client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (var r : detail.requirements()) {
            if (r.documentId() == null && "established".equals(r.status())) waivers.add(new AdmissionReviewService.Waiver(r.code(), "TO_PROVIDE_AFTER_START"));
        }
        reviews.decide(agent.token, agent.client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null)
                        .map(r -> EndDates.accepted(r)).toList(), waivers);
        assertEquals("approved", applications.read(driver.token, driver.client, app).state());
        return driver;
    }
    private char[] openSession(Login who) {
        byte[] secret = decode(admin.enroll(who.token, who.client).secret());
        admin.confirmEnrollment(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token();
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
