package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneySeals;
import com.waka.finance.MonthlyOffers;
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
 * K88 (founder, 22 December 2026: « en fonction de leur bilan d'activité sur le mois, leur proposer une offre sur mesure »,
 * then « Bilan et offre, avec accord »), on the real MySQL: nothing without the person's agreement, only their own rides, at
 * most 20 % of what they earned Ouimoon in the month, nothing before the founder accepts the budget, and nothing from a
 * figure written by hand. On the grid of 21 December 2026 at 4.5 km: a seat 380 F (C 71), a VIP 1 050 F.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class MonthlyOffersMySqlVerificationTest {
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
    private PromotionService offers;
    private MonthlyOffers monthly;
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
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, "launch-v7",
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, new FakeProvider(), new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        referrals = new PersistentReferralService(sessions, jdbc, random, clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        offers = new PromotionService(sessions, admin, jdbc);
        monthly = new MonthlyOffers(sessions, admin, jdbc, manager, "saspay");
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
                        "promotion_code_failure", "monthly_offer", "monthly_offer_run", "personal_offer_consent", "promotion", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal",
                        "refund_request", "incident_message", "incident", "withdrawal", "payment", "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
                        "ride_proposal", "ride_search", "quote", "driver_presence", "referral_attempt", "referral_link", "referral_code",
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

    private static final Instant NOVEMBER = Instant.parse("2026-11-01T05:00:00Z"), OCTOBER = Instant.parse("2026-10-01T05:00:00Z"),
            SEPTEMBER = Instant.parse("2026-09-12T16:00:00Z"), END = Instant.parse("2026-10-31T23:00:00Z");

    @Test void withoutTheAgreementNothingIsReadComputedNorOffered() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        fund(aminata, 50_000);
        for (int i = 0; i < 6; i++) move(finished(aminata, paul, Mode.SHARED, 1), SEPTEMBER);

        assertEquals(new MonthlyOffers.View(false, null, List.of(), null, NOVEMBER), monthly.mine(aminata.token, aminata.client));
        assertEquals(new MonthlyOffers.Prepared(true, 0, 0), monthly.prepare(clock.instant()));
        assertEquals(0, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"));
        assertEquals(0, count("SELECT COUNT(*) FROM promotion WHERE gate_hash=?"));
        var seen = overview(founder()).months().getFirst();
        assertEquals("2026-10", seen.month());
        assertEquals("2026-09", seen.basedOn());
        assertEquals("none", seen.state());
        assertNull(seen.id());
        assertEquals(0, seen.people());

        // Turned on after the month's calculation: the summary at once, the first offer with the next calculation.
        var on = monthly.agree(aminata.token, aminata.client, true);
        assertTrue(on.active());
        assertEquals(clock.instant(), on.since());
        assertEquals(List.of(new MonthlyOffers.Month("2026-10", 0, 0, 0, 0, null), new MonthlyOffers.Month("2026-09", 6, 0, 2280, 0, "shared")), on.months());
        assertNull(on.offer());
        assertEquals(on, monthly.agree(aminata.token, aminata.client, true), "asked again, nothing changes");
        assertFalse(monthly.prepare(clock.instant()).done(), "once a month");
        assertNull(monthly.mine(aminata.token, aminata.client).offer());

        // Off again: the agreement and its end stay written, the summary goes.
        assertEquals(new MonthlyOffers.View(false, null, List.of(), null, NOVEMBER), monthly.agree(aminata.token, aminata.client, false));
        assertEquals(1, count("SELECT COUNT(*) FROM personal_offer_consent WHERE gate_hash=? AND active=0 AND agreed_at IS NOT NULL AND stopped_at IS NOT NULL"));
        assertEquals(new MonthlyOffers.View(false, null, List.of(), null, NOVEMBER), stop(login(phone(40))),
                "off for somebody who never said yes writes nothing");
        assertEquals(1, count("SELECT COUNT(*) FROM personal_offer_consent WHERE gate_hash=?"));
    }

    @Test void theOfferFollowsTheMonthWaitsForTheFounderThenLowersTheNextRidesAndNothingElse() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), brice = login(phone(30));
        fund(aminata, 50_000);
        fund(brice, 50_000);
        // Twenty seats at 380 F: 71 F each for Ouimoon less 12 F of SasPay, 1 180 F in all, so 236 F at most: a quarter of
        // 380 F is 95 F, 100 F on two rides. Brice, three VIP at 1 050 F: 173 F each less 32 F, 423 F in all, so 84 F at most,
        // less than a quarter of 1 050 F: one ride at 50 F.
        for (int i = 0; i < 20; i++) move(finished(aminata, paul, Mode.SHARED, 1), SEPTEMBER);
        for (int i = 0; i < 3; i++) move(finished(brice, paul, Mode.VIP, 1), SEPTEMBER);
        // One of this month and one of August never count.
        move(finished(aminata, paul, Mode.VIP, 1), Instant.parse("2026-08-31T22:59:59Z"));
        move(finished(aminata, paul, Mode.VIP, 1), Instant.parse("2026-09-30T23:00:00Z"));
        monthly.agree(aminata.token, aminata.client, true);
        monthly.agree(brice.token, brice.client, true);

        assertFalse(monthly.prepare(OCTOBER.minusSeconds(1)).done(), "not before 6:00 in Douala: the disputes of the last evening are over then");
        assertEquals(new MonthlyOffers.Prepared(true, 2, 250), monthly.prepare(OCTOBER));

        // Nothing for anybody yet: the founder first.
        assertNull(monthly.mine(aminata.token, aminata.client).offer());
        Login founder = founder();
        var waiting = overview(founder).months().getFirst();
        assertEquals("pending", waiting.state());
        assertEquals(2, waiting.people());
        assertEquals(2, waiting.offers());
        assertEquals(3, waiting.rides());
        assertEquals(1180 + 423, waiting.earnedXaf());
        assertEquals(20, waiting.sharePercent());
        assertEquals(250, waiting.offeredXaf());
        assertEquals(200, waiting.largestXaf());
        assertEquals(END, waiting.endsAt());
        assertTrue(waiting.mayDecide());

        // Neither the marketing, nor the chief of finances, nor a passenger decides it, whatever the route.
        Staff marketing = staff(phone(50), AdminFunction.PROMOTIONS), finances = staff(phone(51), AdminFunction.PROMOTION_APPROVAL, AdminFunction.FINANCE),
                examiner = staff(phone(52), AdminFunction.ADMISSION);
        assertFalse(overview(marketing).months().getFirst().mayDecide());
        assertFalse(overview(finances).months().getFirst().mayDecide());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> overview(examiner));
        for (Staff somebody : List.of(marketing, finances)) {
            assertAdmin(AdminException.Code.SUPER_ADMIN_ONLY, () -> monthly.decide(somebody.who.token, somebody.who.client, somebody.adminToken, waiting.id(), "accept"));
        }
        assertAdmin(AdminException.Code.NOT_FOUND, () -> offers.decide(finances.who.token, finances.who.client, finances.adminToken, waiting.id(), true));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> offers.change(marketing.who.token, marketing.who.client, marketing.adminToken, waiting.id(), "end"));
        assertTrue(offers.list(marketing.who.token, marketing.who.client, marketing.adminToken).isEmpty(), "never among the launch offers");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> monthly.decide(founder.token, founder.client, adminToken, UUID.randomUUID(), "accept"));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> monthly.decide(founder.token, founder.client, adminToken, waiting.id(), "stop"));
        assertNull(monthly.mine(aminata.token, aminata.client).offer());

        // K106: whoever the founder gave the reserved decisions to may answer in his place.
        Staff deputy = staff(phone(53), AdminFunction.PROMOTIONS, AdminFunction.DIRECTION);
        assertTrue(overview(deputy).months().getFirst().mayDecide());
        assertEquals("active", monthly.decide(deputy.who.token, deputy.who.client, deputy.adminToken, waiting.id(), "accept").state());
        assertEquals("active", decide(founder, waiting.id(), "accept").state(), "the same answer again changes nothing");
        assertEquals(List.of(deputy.who.account + "|DIRECTION"), jdbc.queryForList("SELECT CONCAT(actor_ref,'|',actor_scope) FROM audit_event "
                + "WHERE event_type='MONTHLY_OFFER_ACCEPTED' AND object_ref=?", String.class, waiting.id().toString()));
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> monthly.decide(founder.token, founder.client, adminToken, waiting.id(), "refuse"));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='MONTHLY_OFFER_ACCEPTED' AND object_ref=?", Integer.class,
                waiting.id().toString()));

        assertEquals(new MonthlyOffers.Offer(100, 2, 2, END), monthly.mine(aminata.token, aminata.client).offer());
        assertEquals(new MonthlyOffers.Offer(50, 1, 1, END), monthly.mine(brice.token, brice.client).offer(), "each their own");
        assertTrue(offers.offers(aminata.token, aminata.client, false).isEmpty(), "the installed apps refuse a kind they do not know");

        // Two rides at -100 F; the driver and the commission are those of a ride without an offer; the third costs its price.
        long before = earnings(paul), revenue = revenue(), credit = Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString()));
        UUID first = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(100, discount(first));
        assertEquals(1, monthly.mine(aminata.token, aminata.client).offer().ridesLeft());
        UUID second = finished(aminata, paul, Mode.SHARED, 1), third = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(100, discount(second));
        assertEquals(0, discount(third));
        assertEquals(before + 3 * 309, earnings(paul));
        assertEquals(revenue + 3 * 71, revenue());
        assertEquals(credit - 280 - 280 - 380, Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString())));
        assertEquals(-200, Ledger.balance(jdbc, gate, PromotionService.ACCOUNT));
        assertNull(monthly.mine(aminata.token, aminata.client).offer(), "used up");
        var month = monthly.mine(aminata.token, aminata.client).months().getFirst();
        assertEquals(200, month.savedXaf());
        assertEquals(1050 + 280 + 280 + 380, month.spentXaf());
        assertEquals("shared", month.favorite());
        var after = overview(founder).months().getFirst();
        assertEquals(200, after.spentXaf());
        assertEquals(2, after.uses());
        assertNoMoneyInHolds();
    }

    @Test void aRideCancelledGivesTheOfferBackAndAStopKeepsTheRideUnderWayButNothingMore() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        Login founder = offered(aminata, paul);

        UUID cancelled = accepted(aminata, paul, Mode.SHARED, 1);
        assertEquals(100, discount(cancelled));
        assertEquals(1, monthly.mine(aminata.token, aminata.client).offer().ridesLeft());
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        assertEquals(2, monthly.mine(aminata.token, aminata.client).offer().ridesLeft());

        // Accepted at the lower price, then the person stops: this ride keeps its price and can be paid, the next one has none.
        UUID under = accepted(aminata, paul, Mode.SHARED, 1);
        assertNull(monthly.agree(aminata.token, aminata.client, false).offer());
        monthly.sweep(clock.instant().plus(Duration.ofHours(2)));
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", under, "credit", null, null).applied());
        rides.driverAction(paul.token, paul.client, under, "board", rides.ride(aminata.token, aminata.client, under).boardingCode());
        rides.presence(paul.token, paul.client, true, THERE);
        rides.driverAction(paul.token, paul.client, under, "finish", null);
        rides.answerArrival(aminata.token, aminata.client, under, true);
        assertEquals(100, discount(under));
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)));

        // Back on within the month: the offer withdrawn stays withdrawn.
        assertNull(monthly.agree(aminata.token, aminata.client, true).offer());
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)));

        // The founder stops the month's offer for everybody; asked twice, nothing more.
        UUID id = overview(founder).months().getFirst().id();
        assertEquals("ended", decide(founder, id, "stop").state());
        assertEquals("ended", decide(founder, id, "stop").state());
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> monthly.decide(founder.token, founder.client, adminToken, id, "accept"));
        assertNoMoneyInHolds();
    }

    @Test void refusedItReachesNobodyAndTheUnusedRowsGo() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        Login founder = prepared(aminata, paul);
        UUID id = overview(founder).months().getFirst().id();
        assertEquals("refused", decide(founder, id, "refuse").state());
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> monthly.decide(founder.token, founder.client, adminToken, id, "accept"));
        assertNull(monthly.mine(aminata.token, aminata.client).offer());
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)));
        assertEquals(1, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"));
        monthly.sweep(clock.instant().plus(Duration.ofHours(2)));
        assertEquals(0, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"));
        assertEquals("refused", overview(founder).months().getFirst().state());
    }

    @Test void leftWithoutAnAnswerItEndsWithTheMonthAndAUsedOneKeepsItsRow() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        Login founder = prepared(aminata, paul);
        UUID id = overview(founder).months().getFirst().id();
        monthly.sweep(END.minusSeconds(1));
        assertEquals("pending", overview(founder).months().getFirst().state());
        monthly.sweep(END);
        assertEquals("ended", overview(founder).months().getFirst().state());
        assertNull(overview(founder).months().getFirst().decidedAt(), "nobody answered");
        assertAdmin(AdminException.Code.ALREADY_DECIDED, () -> monthly.decide(founder.token, founder.client, adminToken, id, "accept"));
        monthly.sweep(END.plus(Duration.ofHours(2)));
        assertEquals(0, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"));
    }

    @Test void aUsedOfferStaysWithTheHistoryOfTheMoneyAndTheNextMonthIsOnlyItsOwn() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        offered(aminata, paul);
        UUID used = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(100, discount(used));
        monthly.sweep(END.plus(Duration.ofHours(2)));
        assertEquals(1, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"), "a discount given stays with the money");
        // October: one seat at 71 F, less 12 F of SasPay, less the 100 F already given: nothing earned, nothing offered.
        assertEquals(new MonthlyOffers.Prepared(true, 0, 0), monthly.prepare(NOVEMBER));
        assertEquals("none", overview(founder()).months().getFirst().state());
        assertEquals(0, overview(founder()).months().getFirst().people(), "only those who earned something are counted");
        assertEquals("2026-10", overview(founder()).months().getFirst().basedOn());
    }

    @Test void aRideRefundedOrStillReportedNeverCounts() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        fund(aminata, 50_000);
        List<UUID> done = new ArrayList<>();
        for (int i = 0; i < 20; i++) done.add(finished(aminata, paul, Mode.SHARED, 1));
        for (UUID ride : done) move(ride, SEPTEMBER);
        // Without these six rides: 14 x 59 = 826 F, so 165 F at most, one ride at 100 F.
        for (int i = 0; i < 6; i++) report(done.get(i), aminata, paul, i < 3 ? "open" : "decided", i < 3 ? null : i < 5 ? "pending" : "approved");
        // An answer without any money given back counts again.
        report(done.get(6), aminata, paul, "decided", null);
        report(done.get(7), aminata, paul, "decided", "rejected");
        monthly.agree(aminata.token, aminata.client, true);
        assertEquals(new MonthlyOffers.Prepared(true, 1, 100), monthly.prepare(OCTOBER));
        assertEquals(826, overview(founder()).months().getFirst().earnedXaf());
    }

    /** Refunded or reported between the calculation and the founder's answer: never more than a fifth of what is left. */
    @Test void aRideRefundedBeforeTheAnswerTakesBackAnOfferThatWouldBeTooHigh() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), brice = login(phone(30));
        fund(brice, 50_000);
        for (int i = 0; i < 20; i++) move(finished(brice, paul, Mode.SHARED, 1), SEPTEMBER);
        monthly.agree(brice.token, brice.client, true);
        fund(aminata, 50_000);
        List<UUID> done = new ArrayList<>();
        for (int i = 0; i < 20; i++) done.add(finished(aminata, paul, Mode.SHARED, 1));
        for (UUID ride : done) move(ride, SEPTEMBER);
        monthly.agree(aminata.token, aminata.client, true);
        assertEquals(new MonthlyOffers.Prepared(true, 2, 400), monthly.prepare(OCTOBER));
        Login founder = founder();
        // 16 rides left, 944 F: 188 F at most, less than the 200 F offered. Brice loses one ride of twenty: 224 F at most, he keeps his.
        for (int i = 0; i < 4; i++) report(done.get(i), aminata, paul, i == 0 ? "open" : "decided", i == 0 ? null : "approved");
        String one = jdbc.queryForObject("SELECT id FROM ride_reservation WHERE gate_hash=? AND client_account_id=? ORDER BY id LIMIT 1", String.class, gate, brice.account.toString());
        report(UUID.fromString(one), brice, paul, "decided", "approved");
        assertEquals("active", decide(founder, overview(founder).months().getFirst().id(), "accept").state());
        assertNull(monthly.mine(aminata.token, aminata.client).offer());
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)));
        assertEquals(new MonthlyOffers.Offer(100, 2, 2, END), monthly.mine(brice.token, brice.client).offer());
    }

    /** The version before V107 reads an unknown kind as an offer for newcomers, unless its uses are over: they always are. */
    @Test void theVersionBeforeThisOneWouldGiveTheOfferToNobody() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        offered(aminata, paul);
        assertEquals(1, count("SELECT COUNT(*) FROM promotion WHERE gate_hash=? AND kind='monthly' AND max_uses=0"));
        assertThrows(org.springframework.dao.DataAccessException.class, () -> jdbc.update("UPDATE promotion SET max_uses=NULL WHERE gate_hash=? AND kind='monthly'", gate));
        assertThrows(org.springframework.dao.DataAccessException.class, () -> jdbc.update("UPDATE promotion SET kind='first_rides' WHERE gate_hash=? AND kind='monthly'", gate));
        assertEquals(100, discount(finished(aminata, paul, Mode.SHARED, 1)));
    }

    /** A line of the accounts written by hand for a ride: its own commission, which is sealed, stays the most it earned. */
    @Test void aCommissionWrittenByHandInTheAccountsGivesNothingMore() {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        fund(aminata, 50_000);
        for (int i = 0; i < 20; i++) move(finished(aminata, paul, Mode.SHARED, 1), SEPTEMBER);
        assertTrue(jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) SELECT gate_hash,journal,99,debit_account,"
                + "credit_account,90000,created_at FROM ledger_entry WHERE gate_hash=? AND credit_account=? AND journal LIKE 'release:hold:ride:%'", gate, Ledger.REVENUE) >= 20);
        monthly.agree(aminata.token, aminata.client, true);
        assertEquals(new MonthlyOffers.Prepared(true, 1, 200), monthly.prepare(OCTOBER));
        assertEquals(1180, overview(founder()).months().getFirst().earnedXaf());
    }

    @Test void aFigureWrittenByHandGivesNothing() {
        LedgerGuard.open(jdbc, manager, gate, keys[17], clock);
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), thief = login(phone(21));
        Login founder = offered(aminata, paul);
        fund(thief, 5_000);
        String id = overview(founder).months().getFirst().id().toString();

        // Somebody writes themselves a row beside Aminata's, with their agreement.
        monthly.agree(thief.token, thief.client, true);
        jdbc.update("INSERT INTO monthly_offer (gate_hash,id,promotion_id,account_id,discount_xaf,rides,created_at) VALUES (?,?,?,?,100,2,?)",
                gate, UUID.randomUUID().toString(), id, thief.account.toString(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        assertNull(monthly.mine(thief.token, thief.client).offer());
        assertEquals(0, discount(finished(thief, paul, Mode.SHARED, 1)));

        // Aminata's own row made bigger, then the whole month's offer.
        jdbc.update("UPDATE monthly_offer SET rides=1,discount_xaf=50 WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertNull(monthly.mine(aminata.token, aminata.client).offer());
        jdbc.update("UPDATE monthly_offer SET rides=2,discount_xaf=100 WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertEquals(2, monthly.mine(aminata.token, aminata.client).offer().ridesLeft());
        jdbc.update("UPDATE promotion SET budget_xaf=500000 WHERE gate_hash=? AND id=?", gate, id);
        assertNull(monthly.mine(aminata.token, aminata.client).offer());
        assertEquals(0, discount(finished(aminata, paul, Mode.SHARED, 1)));
        jdbc.update("UPDATE promotion SET budget_xaf=1000 WHERE gate_hash=? AND id=?", gate, id);

        // A ride accepted at the lower price, whose row is then changed or taken away: Ouimoon pays nothing it did not offer.
        UUID ride = accepted(aminata, paul, Mode.SHARED, 1);
        assertEquals(100, discount(ride));
        jdbc.update("UPDATE monthly_offer SET rides=10 WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertFalse(paid(aminata, ride));
        jdbc.update("DELETE FROM monthly_offer WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertFalse(paid(aminata, ride));
    }

    /** Twenty rides of somebody else, given to oneself in the database: they earned Ouimoon nothing from that person. */
    @Test void theRidesOfSomebodyElseGiveNothing() {
        LedgerGuard.open(jdbc, manager, gate, keys[17], clock);
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20)), thief = login(phone(21));
        fund(aminata, 50_000);
        for (int i = 0; i < 20; i++) move(finished(aminata, paul, Mode.SHARED, 1), SEPTEMBER);
        monthly.agree(thief.token, thief.client, true);
        jdbc.update("UPDATE ride_reservation SET client_account_id=? WHERE gate_hash=?", thief.account.toString(), gate);
        assertEquals(new MonthlyOffers.Prepared(true, 0, 0), monthly.prepare(clock.instant()));
    }

    @Test void aWaitingOfferChangedByHandCanOnlyBeRefused() {
        LedgerGuard.open(jdbc, manager, gate, keys[17], clock);
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        Login founder = prepared(aminata, paul);
        UUID id = overview(founder).months().getFirst().id();
        jdbc.update("UPDATE promotion SET budget_xaf=400000 WHERE gate_hash=? AND id=?", gate, id.toString());
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> monthly.decide(founder.token, founder.client, adminToken, id, "accept"));
        assertEquals("refused", decide(founder, id, "refuse").state());
    }

    @Test void twoServersPrepareTheMonthOnce() throws Exception {
        Login paul = driver(phone(10), "CE 101-AB"), aminata = login(phone(20));
        fund(aminata, 50_000);
        for (int i = 0; i < 20; i++) move(finished(aminata, paul, Mode.SHARED, 1), SEPTEMBER);
        monthly.agree(aminata.token, aminata.client, true);
        var both = java.util.concurrent.Executors.newFixedThreadPool(2);
        try {
            var other = new MonthlyOffers(sessions, admin, jdbc, manager, "saspay");
            var a = both.submit(() -> monthly.prepare(OCTOBER));
            var b = both.submit(() -> other.prepare(OCTOBER));
            assertEquals(1, (a.get().done() ? 1 : 0) + (b.get().done() ? 1 : 0));
        } finally { both.shutdownNow(); }
        assertEquals(1, count("SELECT COUNT(*) FROM promotion WHERE gate_hash=?"));
        assertEquals(1, count("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=?"));
    }

    // ---- The month ----

    /** A month of twenty seats for {@code rider}, their agreement, and the offer that waits for the founder (100 F on two rides). */
    private Login prepared(Login rider, Login driver) {
        fund(rider, 50_000);
        for (int i = 0; i < 20; i++) move(finished(rider, driver, Mode.SHARED, 1), SEPTEMBER);
        monthly.agree(rider.token, rider.client, true);
        assertEquals(new MonthlyOffers.Prepared(true, 1, 200), monthly.prepare(clock.instant()));
        return founder();
    }
    private Login offered(Login rider, Login driver) {
        Login founder = prepared(rider, driver);
        assertEquals("active", decide(founder, overview(founder).months().getFirst().id(), "accept").state());
        return founder;
    }
    private MonthlyOffers.View stop(Login who) { return monthly.agree(who.token, who.client, false); }
    private Login founder() {
        if (agent == null) {
            agent = login(AGENT);
            admin.bootstrapFounder(agent.account, java.util.EnumSet.allOf(AdminFunction.class));
            adminToken = openSession(agent);
        }
        return agent;
    }
    private record Staff(Login who, char[] adminToken) { }
    private Staff staff(String phone, AdminFunction... functions) {
        Login who = login(phone);
        for (AdminFunction function : functions) {
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,?,?,'POST')", gate,
                    id, who.account.toString(), function.name(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), agent.account.toString());
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.GRANT, id);
        }
        return new Staff(who, openSession(who));
    }
    private MonthlyOffers.Overview overview(Login founder) { return monthly.overview(founder.token, founder.client, adminToken); }
    private MonthlyOffers.Overview overview(Staff one) { return monthly.overview(one.who.token, one.who.client, one.adminToken); }
    private MonthlyOffers.Campaign decide(Login founder, UUID id, String decision) {
        return monthly.decide(founder.token, founder.client, adminToken, id, decision);
    }
    private static void assertAdmin(AdminException.Code code, Runnable action) {
        assertEquals(code, assertThrows(AdminException.class, action::run).code());
    }
    private long discount(UUID ride) {
        return jdbc.queryForObject("SELECT discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", Long.class, gate, ride.toString());
    }
    private boolean paid(Login who, UUID ride) {
        try { return pay.pay(who.token, who.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied(); }
        catch (RuntimeException refused) { return false; }
    }
    /** An incident on a ride, and the refund asked for it, as the assistance and the finances leave them. */
    private void report(UUID ride, Login rider, Login driver, String state, String refund) {
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        String incident = UUID.randomUUID().toString(), message = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,"
                + "category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) VALUES (?,?,'ride',?,?,'client',?,?,'behaviour',?,1,1,?,?,?,?)",
                gate, incident, ride.toString(), rider.account.toString(), rider.account.toString(), driver.account.toString(), state, mac(), mac(), now, now);
        if (refund == null) return;
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,request_mac,payload_mac,"
                + "created_at) VALUES (?,?,?,?,'assistance','decision','refund_review','CLIENT_RIGHT','cle-1',?,?,?)", gate, message, incident,
                agent.account.toString(), mac(), mac(), now);
        boolean settled = !"pending".equals(refund), approved = "approved".equals(refund);
        jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,ride_reservation_id,client_account_id,driver_account_id,amount_xaf,fault,"
                + "state,pending_marker,version,decision_message_id,decided_by,decided_reason_code,decided_at,settled_by,settled_reason_code,settled_at,"
                + "driver_taken_xaf,revenue_taken_xaf) VALUES (?,?,?,'ride',?,?,?,380,'none',?,?,1,?,?,'CLIENT_RIGHT',?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), incident, ride.toString(), rider.account.toString(), driver.account.toString(), refund, settled ? null : 1,
                message, agent.account.toString(), now, settled ? agent.account.toString() : null, settled && !approved ? "NOT_FOUNDED" : null,
                settled ? now : null, approved ? 0 : null, approved ? 380 : null);
    }
    private static String mac() { byte[] value = new byte[32]; new SecureRandom().nextBytes(value); return java.util.HexFormat.of().formatHex(value); }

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
