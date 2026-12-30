package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentService;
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
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.controls.AppControls;
import com.waka.controls.AppService;
import com.waka.controls.ServicePausedException;
import com.waka.controls.SubscriptionPolicy;
import com.waka.drivers.DriverAccessService;
import com.waka.drivers.SubscriptionException;
import com.waka.drivers.SubscriptionService;
import com.waka.finance.PaymentException;
import com.waka.identity.api.AdminControlsController;
import com.waka.notifications.Announcements;
import com.waka.notifications.NotificationService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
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
 * Founder, 21 December 2026: « laisse moi la main pour decider depuis cet espace quand l'activer et à combien et met aussi
 * d'autres fonctionnalité du style dans le mode admin pour que je puisse avoir une main mise total sur l'app », on the real
 * MySQL with whole rides: the subscription (« Éteint au départ », « Essai pour tous »), the services on hold, the prices in
 * per cent, the messages to everyone. Security points 1, 4, 5, 7, 8, 11 and 14. Synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class FounderControlsMySqlVerificationTest {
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
    private PersistentVoyageService voyages;
    private DataSourceTransactionManager manager;
    private AppControls controls;
    private FounderControls founder;
    private FounderPrices prices;
    private SubscriptionService subscriptions;
    private DriverAccessService access;
    private byte[] secret;
    /** The grids this trial published, taken away with it. */
    private final List<String> made = new ArrayList<>();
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
                new SessionCrypto(keys[2], random), SessionPolicy.mobile(), clock);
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
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, AppControls.DEFAULT_FARES,
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, new FakeProvider(), new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        subscriptions = new SubscriptionService(sessions, jdbc, manager, applications, new ProfileCrypto(keys[17], keys[18], "cle-1", random), clock);
        access = new DriverAccessService(sessions, applications);
        controls = new AppControls(jdbc, gate, clock);
        founder = new FounderControls(admin, controls, () -> true);
        prices = new FounderPrices(admin, founder, fares);
        sessions.askingFirst(controls::require);
        quotes.follow(controls::fareVersion, controls::require);
        rides.askingFirst(controls::require);
        voyages.askingFirst(controls::require);
        pay.askingFirst(controls::require);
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
                for (String table : List.of("fare_choice", "announcement", "service_pause", "subscription_policy", "app_build_floor", "founder_control_change", "driver_piece_review", "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
                        "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim",
                        "promotion_code_failure", "promotion", "withdrawal", "payment", "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
                        "ride_proposal", "ride_search", "quote", "driver_presence", "referral_attempt", "referral_link", "referral_code",
                        "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration", "admission_waiver",
                        "admission_document_review", "admission_photo_review", "admission_decision", "driver_document", "vehicle_photo",
                        "driver_application_command", "driver_application", "admin_session", "admin_totp", "admin_grant",
                        "identity_google_token_use", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
                for (String grid : made) {
                    jdbc.update("DELETE FROM fare_band WHERE schedule_version=?", grid);
                    jdbc.update("DELETE FROM fare_schedule WHERE version=?", grid);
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

    // ---- The subscription ----

    /** Off at the start: a private driver drives after his trial would have ended, and nothing can be bought. */
    @Test void offAtTheStartAPrivateDriverNeverPays() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20));
        fund(aminata, 50_000);
        assertEquals("provisional_before_first_service", basis(paul));
        finished(aminata, paul, Mode.SHARED, 1);
        assertEquals("trial", basis(paul));
        days(40);
        assertEquals("trial", basis(paul), "his seven days are long over: he still drives");
        finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(SubscriptionException.Code.NOT_ON_SALE, assertThrows(SubscriptionException.class,
                () -> subscriptions.purchase(paul.token, paul.client, UUID.randomUUID())).code());
        UUID period = waiting(paul, 3000);
        assertEquals(PaymentException.Code.NOT_PAYABLE, payment(paul, period), "a purchase from before is not payable while it is off");
        var view = founder.view(agent.token, agent.client, adminToken).subscription();
        assertEquals(List.of(false, 3000, 7, 1, 0), List.of(view.active(), view.priceXaf(), view.trialDays(), view.privateDrivers(), view.paidPeriods()));
        assertNull(view.startsAt());
    }

    /** « Essai pour tous »: planned in five days at 4 000 F with ten days of trial, everyone gets all of it, then pays 4 000 F. */
    @Test void switchedOnEveryoneGetsAWholeTrialThenPaysHisPrice() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20)), taxi = driver(phone(11), "CE 202-CD", "taxi");
        rides.presence(taxi.token, taxi.client, false, null);
        fund(aminata, 50_000);
        fund(paul, 50_000);
        finished(aminata, paul, Mode.SHARED, 1);
        days(40);                                              // 8 December 2026
        Instant start = clock.instant().plus(Duration.ofDays(5)).truncatedTo(java.time.temporal.ChronoUnit.MINUTES);
        subscribe(true, 4000, 10, start);
        assertEquals(new SubscriptionPolicy(true, 4000, 10, start, start.plus(Duration.ofDays(10))), controls.view().subscription());
        assertEquals("trial", basis(paul), "announced, not started");
        assertThrows(SubscriptionException.class, () -> subscriptions.purchase(paul.token, paul.client, UUID.randomUUID()), "nothing to buy before its day");
        assertEquals(List.of("private_drivers|important|0|1"), texts("audience,'|',tone,'|',shown,'|',push"));
        assertEquals("L’abonnement commence le 13 décembre : 4 000 F pour 30 jours. Essai gratuit pour tous jusqu’au 23 décembre.", texts("text_fr").getFirst());
        assertEquals("The subscription starts on 13 December: 4,000 F for 30 days. Free trial for everyone until 23 December.", texts("text_en").getFirst());

        days(6);
        assertEquals("trial", basis(paul), "his trial of October does not count");
        UUID early = subscriptions.purchase(paul.token, paul.client, UUID.randomUUID()).periodId();
        assertTrue(pay.pay(paul.token, paul.client, UUID.randomUUID(), "subscription", early, "credit", null, null).applied());
        var bought = subscriptions.mine(paul.token, paul.client).stream().filter(p -> p.periodId().equals(early)).findFirst().orElseThrow();
        assertEquals(List.of("paid", 4000, start.plus(Duration.ofDays(10)), start.plus(Duration.ofDays(40))),
                List.of(bought.state(), bought.priceXaf(), bought.startsAt(), bought.endsAt()), "it starts after the whole trial");
        assertEquals(46_000, credit(paul), "4 000 F, once");

        days(10);
        assertEquals("paid_period", basis(paul));
        days(30);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access());
        assertEquals("active", access.access(taxi.token, taxi.client).access(), "a taxi never pays");
        // Switched off: he drives again at once, without paying.
        subscribe(false, 4000, 10, null);
        assertEquals("trial", basis(paul));
        finished(aminata, paul, Mode.SHARED, 1);
        // On again: a whole new trial for everyone.
        subscribe(true, 5000, 3, null);
        assertEquals("trial", basis(paul));
        days(4);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access());
    }

    /** A price or a trial changed once started takes nothing away; a purchase left unpaid keeps no former price. */
    @Test void aLaterChangeNeverShortensAPromise() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20));
        fund(aminata, 50_000);
        fund(paul, 50_000);
        finished(aminata, paul, Mode.SHARED, 1);
        subscribe(true, 3000, 10, null);
        Instant started = controls.view().subscription().startsAt(), until = started.plus(Duration.ofDays(10));
        UUID former = subscriptions.purchase(paul.token, paul.client, UUID.randomUUID()).periodId();
        days(1);
        subscribe(true, 3500, 2, null);
        assertEquals(new SubscriptionPolicy(true, 3500, 2, started, until), controls.view().subscription(), "the ten days promised stay");
        assertEquals(PaymentException.Code.NOT_PAYABLE, payment(paul, former), "the former price is not paid any more");
        assertEquals(50_000, credit(paul));
        assertEquals(3500, subscriptions.purchase(paul.token, paul.client, UUID.randomUUID()).priceXaf());
        clock.advance(1);
        subscribe(true, 3500, 20, null);
        assertEquals(started.plus(Duration.ofDays(20)), controls.view().subscription().trialUntil(), "a longer one is for everybody");
        refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> subscribe(true, 3500, 20, clock.instant().plus(Duration.ofDays(3))));
        assertEquals("L’abonnement passe à 3 500 F pour 30 jours. Une période déjà payée ne change pas.", texts("text_fr").get(1));
        // This one had not left yet, a second later: the new one takes its place and tells the whole story.
        assertEquals("L’abonnement a commencé le 29 octobre : 3 500 F pour 30 jours. Essai gratuit pour tous jusqu’au 18 novembre.", texts("text_fr").get(2));
        assertEquals(1, count("SELECT COUNT(*) FROM announcement WHERE gate_hash=? AND withdrawn_at IS NULL"));
    }

    /** What the drivers are told is true: nothing when nothing moves for them, the real last day otherwise. */
    @Test void aNoticeOnlySaysWhatReallyChanges() {
        founder();
        subscribe(true, 3000, 14, null);                       // 29 October to 12 November
        allSent();
        clock.advance(60);
        subscribe(true, 3000, 7, null);
        clock.advance(60);
        subscribe(true, 3000, 10, null);
        assertEquals(1, texts("id").size(), "fourteen days were promised to all: seven or ten change nothing for anybody");
        clock.advance(60);
        subscribe(true, 3200, 20, null);
        assertEquals(List.of("L’abonnement passe à 3 200 F pour 30 jours. Une période déjà payée ne change pas. L’essai gratuit est prolongé jusqu’au 18 novembre."),
                texts("text_fr").subList(1, 2));
        assertEquals("The subscription is now 3,200 F for 30 days. A period already paid does not change. The free trial now lasts until 18 November.",
                texts("text_en").get(1));
        allSent();
        days(40);
        subscribe(true, 3200, 30, null);
        assertEquals(2, texts("id").size(), "everyone's trial is over since the 18th: thirty days are for the next drivers");
    }

    /** A paid day is never used up while everybody drives for free: switched off it waits, and a trial comes before it. */
    @Test void thePaidDaysWaitForTheEndOfEveryTrial() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20));
        fund(aminata, 50_000);
        fund(paul, 50_000);
        finished(aminata, paul, Mode.SHARED, 1);
        subscribe(true, 3000, 7, null);
        days(2);
        buy(paul);
        assertEquals(1, founder.view(agent.token, agent.client, adminToken).subscription().paidPeriods(), "paid in advance counts");
        assertEquals(30, paidDaysAfterTrial(paul));
        days(1);
        assertEquals(1, subscribe(false, 3000, 7, null).subscription().paidPeriods(), "his thirty days are kept");
        days(60);
        assertEquals(1, founder.view(agent.token, agent.client, adminToken).subscription().paidPeriods());
        subscribe(true, 3000, 5, null);
        assertEquals(30, paidDaysAfterTrial(paul), "two months later, none is lost");
        days(15);                                              // ten of them used
        assertEquals("paid_period", basis(paul));
        subscribe(true, 3000, 30, null);
        assertEquals(20, paidDaysAfterTrial(paul), "a longer trial for all comes before the twenty left");
        days(2);
        subscribe(false, 3000, 30, null);
        days(5);
        Instant now = clock.instant();
        subscribe(true, 3000, 5, now.plus(Duration.ofDays(10)));
        assertEquals(20, paidDaysAfterTrial(paul));
        clock.advance(60);
        subscribe(true, 3000, 5, null);
        assertEquals(20, paidDaysAfterTrial(paul), "started earlier than planned: no gap between the trial and what is paid");
        days(6);
        assertEquals("paid_period", basis(paul));
        days(20);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access(), "and none is given either");
        assertEquals(List.of("paid"), jdbc.queryForList("SELECT state FROM subscription_period WHERE gate_hash=?", String.class, gate));
        assertEquals(47_000 + earnings(paul), credit(paul) + earnings(paul), "no money moved but his 3 000 F");
    }

    /** Off, a payment confirmed late waits with the others; a period over before the switching off never comes back. */
    @Test void aPeriodOverStaysOverAndALatePaymentIsKeptWhole() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20));
        fund(aminata, 50_000);
        fund(paul, 50_000);
        finished(aminata, paul, Mode.SHARED, 1);
        days(10);                                              // his own seven days are over
        subscribe(true, 3000, 1, null);
        days(2);
        buy(paul);
        days(31);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access());
        UUID late = waiting(paul, 3000);
        assertEquals(0, subscribe(false, 3000, 1, null).subscription().paidPeriods());
        days(9);
        subscriptions.markPaid(late);
        assertEquals(1, founder.view(agent.token, agent.client, adminToken).subscription().paidPeriods());
        days(50);
        subscribe(true, 3000, 1, null);
        assertEquals(30, paidDaysAfterTrial(paul), "the late one, whole; the first one, used, stays used");
    }

    /** A driver whose own trial is still running gets the longer one too, and what he paid still comes after it. */
    @Test void aLongerTrialAlsoLengthensTheOnesStillRunning() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), brice = driver(phone(12), "CE 303-EF", "private"), aminata = login(phone(20));
        fund(aminata, 50_000);
        fund(brice, 50_000);
        rides.presence(brice.token, brice.client, false, null);
        finished(aminata, paul, Mode.SHARED, 1);
        rides.presence(paul.token, paul.client, false, null);
        subscribe(true, 3000, 7, null);
        days(20);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access());
        finished(aminata, brice, Mode.SHARED, 1);              // his own seven days begin
        buy(brice);
        allSent();
        days(1);
        subscribe(true, 3000, 14, null);
        assertEquals(1, texts("id").size(), "the trial of all is over: nobody is told that it is longer");
        assertEquals(30, paidDaysAfterTrial(brice));
        days(9);
        assertEquals("trial", basis(brice), "ten days after his first ride");
        assertEquals("subscription_required", access.access(paul.token, paul.client).access(), "a trial over does not come back");
        days(5);
        assertEquals("paid_period", basis(brice));
    }

    /** The trial of all ends in the middle of a ride: his client still sees the car, the ride is paid out, and nothing new comes. */
    @Test void theEndOfTheTrialNeverHidesTheCarOfARideUnderWay() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20)), brice = login(phone(21));
        fund(aminata, 50_000);
        finished(aminata, paul, Mode.SHARED, 1);
        days(10);                                              // his own seven days are over
        subscribe(true, 3000, 1, null);
        clock.advance(86_400 - 60);
        UUID ride = boarded(aminata, paul, Mode.SHARED, 1);
        clock.advance(120);
        assertEquals("subscription_required", access.access(paul.token, paul.client).access());
        assertTrue(rides.presence(paul.token, paul.client, true, CENTRE, THERE).online(), "his client goes on seeing the car");
        var quote = quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        rides.search(brice.token, brice.client, UUID.randomUUID(), quote.quoteId());
        assertEquals(List.of(), rides.proposals(paul.token, paul.client), "but nobody new is offered to him");
        assertEquals(List.of(), rides.nearby(paul.token, paul.client), "nor shown on his way");
        rides.presence(paul.token, paul.client, true, THERE);
        long before = earnings(paul);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        assertTrue(earnings(paul) > before, "arrived on the spot: his share waits for the answer of his client only");
        assertEquals(com.waka.mobility.ride.RideException.Code.DRIVER_NOT_ALLOWED, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.presence(paul.token, paul.client, true, THERE)).code(), "the ride over, his subscription is asked for");
    }

    @Test void aSubscriptionOutOfBoundsIsRefusedAndTheSameOneCostsNothing() {
        founder();
        for (int[] wrong : new int[][] { { 499, 7 }, { 20_001, 7 }, { 0, 7 }, { -3000, 7 }, { 3000, 0 }, { 3000, 91 } }) {
            refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> subscribe(true, wrong[0], wrong[1], null));
        }
        refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> subscribe(true, 3000, 7, clock.instant().minus(Duration.ofDays(1))));
        refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> subscribe(true, 3000, 7, clock.instant().plus(Duration.ofDays(366))));
        assertEquals(0, count("SELECT COUNT(*) FROM subscription_policy WHERE gate_hash=?"));
        assertEquals(40, subscribe(false, 3000, 7, null).changesLeftToday(), "off already, at the same price: nothing to do");
        assertEquals(39, subscribe(false, 4000, 7, null).changesLeftToday(), "its price can be prepared while it is off");
        assertEquals(0, count("SELECT COUNT(*) FROM announcement WHERE gate_hash=?"), "and nobody is told");
    }

    // ---- The services on hold ----

    /** The rides on hold: no new price, no new search; the ride under way is paid, boarded and finished. */
    @Test void theRidesOnHoldLeaveTheOneUnderWayToItsEnd() {
        Login paul = driver(phone(10), "CE 101-AB", "taxi"), aminata = login(phone(20));
        fund(aminata, 50_000);
        UUID ride = accepted(aminata, paul, Mode.SHARED, 1);
        Login brice = login(phone(21));
        var kept = quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        UUID key = UUID.randomUUID();
        var seen = quotes.create(brice.token, brice.client, key, Mode.VIP, 1, CENTRE, THERE);
        hold(AppService.RIDES, true);
        paused(AppService.RIDES, () -> quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE));
        paused(AppService.RIDES, () -> rides.search(brice.token, brice.client, UUID.randomUUID(), kept.quoteId()));
        assertEquals(seen.quoteId(), quotes.create(brice.token, brice.client, key, Mode.VIP, 1, CENTRE, THERE).quoteId(), "a request repeated finds its answer");
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        rides.driverAction(paul.token, paul.client, ride, "board", rides.ride(aminata.token, aminata.client, ride).boardingCode());
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        hold(AppService.RIDES, false);
        assertNotNull(rides.search(brice.token, brice.client, UUID.randomUUID(), kept.quoteId()));
    }

    @Test void theVipOnHoldLeavesTheSharedSeats() {
        Login brice = login(phone(21));
        var vip = quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.VIP, 1, CENTRE, THERE);
        hold(AppService.VIP, true);
        paused(AppService.VIP, () -> quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.VIP, 1, CENTRE, THERE));
        paused(AppService.VIP, () -> rides.search(brice.token, brice.client, UUID.randomUUID(), vip.quoteId()));
        var seat = quotes.create(brice.token, brice.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        assertNotNull(rides.search(brice.token, brice.client, UUID.randomUUID(), seat.quoteId()));
    }

    @Test void theVoyagesOnHoldLeaveTheBookingsMade() {
        Login paul = driver(phone(10), "CE 101-AB", "taxi"), aminata = login(phone(20)), brice = login(phone(21));
        fund(aminata, 50_000);
        Instant start = clock.instant().plus(Duration.ofHours(3));
        var stops = List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4))));
        var voyage = voyages.publish(paul.token, paul.client, UUID.randomUUID(), stops, 3, Map.of("0-1", 6000));
        var seat = voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        hold(AppService.VOYAGES, true);
        paused(AppService.VOYAGES, () -> voyages.publish(paul.token, paul.client, UUID.randomUUID(), stops, 3, Map.of("0-1", 6000)));
        paused(AppService.VOYAGES, () -> voyages.reserve(brice.token, brice.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1));
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        String code = voyages.myReservations(aminata.token, aminata.client).getFirst().boardingCode();
        assertEquals("boarded", voyages.board(paul.token, paul.client, voyage.voyageId(), code).state());
    }

    /** The money on hold: no top-up and no withdrawal, nothing posted; what was asked before still ends. */
    @Test void theTopUpsAndTheWithdrawalsOnHoldMoveNoMoney() {
        Login aminata = login(phone(20));
        fund(aminata, 50_000);
        hold(AppService.TOP_UPS, true);
        paused(AppService.TOP_UPS, () -> pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "topup", null, "cm.mtn", phone(20), 2_000));
        hold(AppService.WITHDRAWALS, true);
        paused(AppService.WITHDRAWALS, () -> pay.withdrawTotal(aminata.token, aminata.client, UUID.randomUUID(), "credit", 2_000, "cm.mtn", phone(20)));
        assertEquals(0, count("SELECT COUNT(*) FROM payment WHERE gate_hash=?") + count("SELECT COUNT(*) FROM withdrawal WHERE gate_hash=?"));
        assertEquals(50_000, credit(aminata));
        hold(AppService.TOP_UPS, false);
        UUID key = UUID.randomUUID();
        var asked = pay.pay(aminata.token, aminata.client, key, "topup", null, "cm.mtn", phone(20), 2_000);
        hold(AppService.TOP_UPS, true);
        assertEquals(asked.paymentId(), pay.pay(aminata.token, aminata.client, key, "topup", null, "cm.mtn", phone(20), 2_000).paymentId(), "the same request finds it");
    }

    /** No new account; those who have one still sign in. */
    @Test void theSignUpsOnHoldLeaveTheSignIns() {
        String subject = "108234567890123456789", other = "108234567890123456780";
        Instant soon = clock.instant().plus(Duration.ofMinutes(30));
        UUID account;
        try (var grant = sessions.openGoogle(subject, "jeton." + UUID.randomUUID() + ".un", soon, client())) { account = grant.accountId(); }
        hold(AppService.SIGN_UPS, true);
        paused(AppService.SIGN_UPS, () -> sessions.openGoogle(other, "jeton." + UUID.randomUUID() + ".deux", soon, client()));
        try (var grant = sessions.openGoogle(subject, "jeton." + UUID.randomUUID() + ".trois", soon, client())) { assertEquals(account, grant.accountId()); }
        // The former sign-up by phone follows the same rule: a known number comes back, a new one waits.
        hold(AppService.SIGN_UPS, false);
        Login known = login(phone(30));
        hold(AppService.SIGN_UPS, true);
        clock.advance(61);                                     // one code a minute for a number
        assertEquals(known.account, login(phone(30)).account);
        paused(AppService.SIGN_UPS, () -> login(phone(31)));
        hold(AppService.SIGN_UPS, false);
        clock.advance(61);
        assertNotEquals(known.account, login(phone(31)).account);
    }

    // ---- The prices ----

    /** Seats plus 10 %, VIP plus 5 %: the next prices only; the ride under way settles on its own; back in one touch. */
    @Test void thePricesChangeForTheNextRidesOnly() {
        Login paul = driver(phone(10), "CE 101-AB", "taxi"), aminata = login(phone(20));
        fund(aminata, 50_000);
        UUID before = boarded(aminata, paul, Mode.SHARED, 1);
        var preview = prices.preview(agent.token, agent.client, adminToken, "launch-v10", 10, 5);
        assertEquals(List.of(580L, 1260L), List.of(preview.before().get(1).seatXaf(), preview.before().get(1).vipXaf()));
        assertEquals(List.of(640L, 1320L), List.of(preview.after().get(1).seatXaf(), preview.after().get(1).vipXaf()));
        assertEquals(0, count("SELECT COUNT(*) FROM fare_choice WHERE gate_hash=?"), "a look changes nothing");
        var changed = prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), "launch-v10", 10, 5);
        made.add(changed.version());
        assertEquals("launch-v10", changed.previousVersion());
        assertEquals(preview.after(), changed.trips(), "what he saw is what is sold");
        for (var trip : changed.trips()) {
            assertEquals(trip.seatXaf(), trip.seatDriverXaf() + trip.seatOuimoonXaf());
            assertEquals(trip.vipXaf(), trip.vipDriverXaf() + trip.vipOuimoonXaf());
        }
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, before, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, before, true);
        assertEquals(493, earnings(paul), "the ride under way keeps its own shares: 85 % of 580 F");
        UUID after = finished(aminata, paul, Mode.SHARED, 1);
        assertEquals(List.of(640, changed.version()), jdbc.queryForObject("SELECT r.price_xaf,q.fare_version FROM ride_reservation r JOIN ride_search s "
                + "ON s.gate_hash=r.gate_hash AND s.reservation_id=r.id JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id WHERE r.gate_hash=? AND r.id=?", (rs, n) -> List.of(rs.getInt(1), rs.getString(2)), gate, after.toString()));
        assertEquals(493 + 544, earnings(paul), "85 % of 640 F too");
        assertEquals(1320, quotes.preview(1, CENTRE, THERE).vipXaf());

        refused(AdminException.Code.PRICES_CHANGED, () -> prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), "launch-v10", 10, 0));
        refused(AdminException.Code.PRICES_CHANGED, () -> prices.preview(agent.token, agent.client, adminToken, "launch-v10", 10, 0));
        var back = prices.restore(agent.token, agent.client, adminToken, UUID.randomUUID(), changed.version());
        assertEquals(List.of("launch-v10", changed.version()), List.of(back.version(), back.previousVersion()));
        assertEquals(580, quotes.preview(1, CENTRE, THERE).sharedXaf());
        // Down, then up to the same price: the driver finds his part again; and the first prices come back in one touch.
        String low = sell("launch-v10", -30, -30);
        assertEquals(List.of(410L, 1000L), List.of(quotes.preview(1, CENTRE, THERE).sharedXaf(), quotes.preview(1, CENTRE, THERE).vipXaf()),
                "the VIP stops at 1 000 F");
        String again = sell(low, 41, 26);
        var today = prices.view(agent.token, agent.client, adminToken).trips().get(1);
        assertEquals(List.of(580L, 493L, 1260L, 1071L), List.of(today.seatXaf(), today.seatDriverXaf(), today.vipXaf(), today.vipDriverXaf()));
        var eight = prices.view(agent.token, agent.client, adminToken).trips().get(2);
        assertEquals(List.of(1750L, 1487L), List.of(eight.vipXaf(), eight.vipDriverXaf()), "85 % of a longer VIP too");
        refused(AdminException.Code.PRICES_CHANGED, () -> prices.first(agent.token, agent.client, adminToken, UUID.randomUUID(), low));
        var first = prices.first(agent.token, agent.client, adminToken, UUID.randomUUID(), again);
        assertEquals(List.of("launch-v10", again), List.of(first.version(), first.previousVersion()));
        int left = first.changesLeftToday();
        assertEquals(left, prices.first(agent.token, agent.client, adminToken, UUID.randomUUID(), "launch-v10").changesLeftToday(), "already there: nothing to do");
    }

    /** Never beyond twice, nor under half, of the prices of 26 December 2026, however many times he asks. */
    @Test void thePricesNeverRunAway() {
        founder();
        refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), "launch-v10", 51, 0));
        refused(AdminException.Code.SETTING_OUT_OF_RANGE, () -> prices.preview(agent.token, agent.client, adminToken, "launch-v10", 0, -31));
        String dear = sell("launch-v10", 50, 50);
        refused(AdminException.Code.PRICES_OUT_OF_RANGE, () -> prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), dear, 50, 50));
        assertEquals(dear, controls.fareVersion());
        assertEquals(39, founder.view(agent.token, agent.client, adminToken).changesLeftToday(), "a refusal costs nothing");
        assertEquals(dear, prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), dear, 0, 0).version(), "nought changes nothing");
        String low = sell(sell(sell(dear, -30, -30), -30, -30), -30, -30);
        refused(AdminException.Code.PRICES_OUT_OF_RANGE, () -> prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), low, -30, -30));
    }

    // ---- The messages ----

    /** Once per person, in their language; the drivers only when he says so; « info » by day and to those who accept them. */
    @Test void aMessageReachesEachPersonOnce() {
        Login paul = driver(phone(10), "CE 101-AB", "private"), aminata = login(phone(20)), brice = login(phone(21));
        login(phone(22));                                      // without a phone signed up for notifications
        for (Login who : List.of(paul, aminata, brice)) phoneOf(who);
        jdbc.update("INSERT INTO notification_preference (gate_hash,account_id,push_reminders,email_reminders,unsubscribe_mac,updated_at,language) "
                + "VALUES (?,?,1,0,?,?,'en')", gate, aminata.account.toString(), mac(), utc());
        var sent = new ArrayList<String>();
        var round = new Announcements(jdbc, gate, (account, message) -> {
            sent.add(account + "|" + message.body() + "|" + message.urgent());
            return account.equals(brice.account) ? NotificationService.Delivery.FAILED : NotificationService.Delivery.SENT;
        }, clock);
        say("Travaux ce soir : pas de courses de 22 h à 23 h.", "Works tonight: no rides from 10 to 11 p.m.", "everyone", "important", true, true);
        assertEquals(new Announcements.Round(3, 2, 1, false), round.run(Duration.ofMinutes(1)));
        assertEquals(Set.of(paul.account + "|Travaux ce soir : pas de courses de 22 h à 23 h.|true", aminata.account + "|Works tonight: no rides from 10 to 11 p.m.|true",
                brice.account + "|Travaux ce soir : pas de courses de 22 h à 23 h.|true"), Set.copyOf(sent), "not the one without a phone signed up");
        assertEquals(new Announcements.Round(0, 0, 0, false), round.run(Duration.ofMinutes(1)), "never twice");
        assertEquals(List.of("Travaux ce soir : pas de courses de 22 h à 23 h."), controls.view().messages().stream().map(AppControls.Message::fr).toList());
        var kept = founder.view(agent.token, agent.client, adminToken).messages().getFirst();
        assertEquals(List.of("done", 3, 2, "shown"), List.of(kept.push(), kept.pushPeople(), kept.pushSent(), kept.state()));

        sent.clear();
        clock.advance(1);
        say("Bonne nouvelle pour les chauffeurs.", null, "drivers", "important", false, true);
        round.run(Duration.ofMinutes(1));
        assertEquals(List.of(paul.account + "|Bonne nouvelle pour les chauffeurs.|true"), sent);
        sent.clear();
        clock.advance(1);
        say("Les voyages sont ouverts.", null, "passengers", "info", true, true);
        clock.advance(12 * 3600);                              // 23:00 in Douala
        round.run(Duration.ofMinutes(1));
        assertTrue(sent.isEmpty(), "never at night");
        clock.advance(10 * 3600);
        round.run(Duration.ofMinutes(1));
        assertEquals(List.of(aminata.account + "|Les voyages sont ouverts.|false"), sent, "the one who accepts notifications");
    }

    /** A server that stops in the middle: the next one goes on after the last person, who is not told again. */
    @Test void aRestartGoesOnWhereItStopped() {
        founder();
        var people = new ArrayList<String>();
        for (int n = 20; n < 26; n++) { Login who = login(phone(n)); phoneOf(who); people.add(who.account.toString()); }
        people.sort(null);
        say("Ouimoon arrive à Kribi.", null, "everyone", "important", false, true);
        var sent = new ArrayList<String>();
        var stopping = new Announcements(jdbc, gate, (account, message) -> {
            sent.add(account.toString());
            if (sent.size() == 3) clock.advance(120);          // the time of the round is over
            return NotificationService.Delivery.SENT;
        }, clock);
        assertTrue(stopping.run(Duration.ofMinutes(1)).left());
        assertEquals(people.subList(0, 3), sent);
        new Announcements(jdbc, gate, (account, message) -> { sent.add(account.toString()); return NotificationService.Delivery.SENT; }, clock).run(Duration.ofMinutes(1));
        assertEquals(people, sent, "everyone, once, in order");
        // Withdrawn before it leaves: nobody.
        say("Annulé.", null, "everyone", "important", true, true);
        UUID id = founder.view(agent.token, agent.client, adminToken).messages().stream().filter(m -> m.fr().equals("Annulé.")).findFirst().orElseThrow().id();
        founder.withdraw(agent.token, agent.client, adminToken, UUID.randomUUID(), id);
        stopping.run(Duration.ofMinutes(1));
        assertEquals(6, sent.size());
        assertTrue(controls.view().messages().isEmpty(), "off the screens");
        refused(AdminException.Code.NOT_FOUND, () -> founder.withdraw(agent.token, agent.client, adminToken, UUID.randomUUID(), UUID.randomUUID()));
    }

    @Test void aMessageIsPlainTextAndThreeADayAtMost() {
        founder();
        for (String wrong : new String[] { "ab", "   ", "x".repeat(241), "Bonjour\nà tous", "Bonjour ‮ceci", "Bon\u0000jour" }) {
            refused(AdminException.Code.INVALID_REQUEST, () -> say(wrong, null, "everyone", "info", true, false));
        }
        refused(AdminException.Code.INVALID_REQUEST, () -> say("Bonjour", null, "private_drivers", "info", true, false));
        refused(AdminException.Code.INVALID_REQUEST, () -> say("Bonjour", null, "everyone", "info", false, false));
        for (int n = 1; n <= 3; n++) say("Message " + n, null, "everyone", "info", false, true);
        var wait = assertThrows(AdminException.class, () -> say("Message 4", null, "everyone", "info", false, true));
        assertEquals(AdminException.Code.RATE_LIMITED, wait.code());
        assertTrue(wait.retryAfterSeconds() > 80_000);
        clock.advance(1);
        assertEquals("<b>Bonjour</b> 😀", say("<b>Bonjour</b> 😀", null, "everyone", "info", true, false).messages().getFirst().fr(), "kept as typed, shown as text");
    }

    // ---- The rights ----

    /** Points 1 and 8: a member with other functions reads nothing and changes nothing; every change once, audited, under its author. */
    @Test void onlyTheFounderAndWhoHeGaveItToDecide() {
        founder();
        Login member = login(phone(40));
        admin.grant(agent.token, agent.client, adminToken, member.account, AdminFunction.ASSISTANCE, "FOUNDER_DECISION");
        char[] opened = enter(member);
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.view(member.token, member.client, opened));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.service(member.token, member.client, opened, UUID.randomUUID(), AppService.RIDES, true));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.subscription(member.token, member.client, opened, UUID.randomUUID(), true, 3000, 7, null));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.android(member.token, member.client, opened, UUID.randomUUID(), "client", 1, 1));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.announce(member.token, member.client, opened, UUID.randomUUID(), "Bonjour", null, "everyone", "info", true, true, 1));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> founder.withdraw(member.token, member.client, opened, UUID.randomUUID(), UUID.randomUUID()));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> prices.view(member.token, member.client, opened));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> prices.preview(member.token, member.client, opened, "launch-v10", 5, 5));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> prices.change(member.token, member.client, opened, UUID.randomUUID(), "launch-v10", 5, 5));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> prices.restore(member.token, member.client, opened, UUID.randomUUID(), "launch-v10"));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> prices.first(member.token, member.client, opened, UUID.randomUUID(), "launch-v10"));
        assertEquals(0, count("SELECT COUNT(*) FROM founder_control_change WHERE gate_hash=?"));

        UUID key = UUID.randomUUID();
        founder.service(agent.token, agent.client, adminToken, key, AppService.RIDES, true);
        founder.service(agent.token, agent.client, adminToken, key, AppService.RIDES, true);
        refused(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> founder.service(agent.token, agent.client, adminToken, key, AppService.RIDES, false));
        refused(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> founder.android(agent.token, agent.client, adminToken, key, "client", 1, 2));
        assertEquals(List.of("service|rides:paused|" + agent.account), jdbc.queryForList(
                "SELECT CONCAT(control,'|',detail,'|',changed_by) FROM founder_control_change WHERE gate_hash=?", String.class, gate));
        assertEquals(List.of("SERVICE_PAUSE_CHANGED|HABILITATIONS|OPEN_TO_PAUSED"), jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_scope,'|',reason_code) "
                + "FROM audit_event WHERE actor_ref=? AND event_type='SERVICE_PAUSE_CHANGED'", String.class, agent.account.toString()));

        // K106: given by the founder, the switches and the prices open, and nothing else of his.
        admin.grant(agent.token, agent.client, adminToken, member.account, AdminFunction.CONTROLS, "NOUVELLE_MISSION");
        assertNotNull(prices.view(member.token, member.client, opened));
        founder.service(member.token, member.client, opened, UUID.randomUUID(), AppService.RIDES, false);
        assertFalse(controls.paused(AppService.RIDES));
        assertEquals(List.of("CONTROLS|PAUSED_TO_OPEN"), jdbc.queryForList("SELECT CONCAT(actor_scope,'|',reason_code) FROM audit_event WHERE actor_ref=? "
                + "AND event_type='SERVICE_PAUSE_CHANGED'", String.class, member.account.toString()));
        for (AdminFunction other : List.of(AdminFunction.SETTINGS, AdminFunction.MAPS, AdminFunction.LIVE_RIDES, AdminFunction.FOUNDER_NOTES, AdminFunction.DIRECTION,
                AdminFunction.HABILITATIONS)) {
            assertEquals(AdminException.Code.NOT_AUTHORIZED, admin.<AdminException.Code>withAdmin(member.token, member.client, opened, other,
                    (session, context) -> null, code -> code), other.name());
        }
    }

    /** Independent review of K106: somebody who used up his day never keeps the founder from putting things right. */
    @Test void theDayOfSomebodyElseNeverStopsTheFounder() {
        founder();
        Login deputy = login(phone(20));
        admin.grant(agent.token, agent.client, adminToken, deputy.account, AdminFunction.CONTROLS, "NOUVELLE_MISSION");
        char[] his = enter(deputy);
        for (int n = 0; n < 40; n++) founder.service(deputy.token, deputy.client, his, UUID.randomUUID(), AppService.VIP, n % 2 == 0);
        refused(AdminException.Code.RATE_LIMITED, () -> founder.service(deputy.token, deputy.client, his, UUID.randomUUID(), AppService.VIP, true));
        assertEquals(0, founder.view(deputy.token, deputy.client, his).changesLeftToday());
        assertFalse(controls.paused(AppService.VIP));
        hold(AppService.VIP, true);
        assertTrue(controls.paused(AppService.VIP));
        assertEquals(39, founder.view(agent.token, agent.client, adminToken).changesLeftToday());
        assertEquals(39, prices.view(agent.token, agent.client, adminToken).changesLeftToday());
    }

    /** Point 7: forty changes a day at most for one person, all together, then a refusal with the time to wait. */
    @Test void fortyChangesADayAtMost() {
        founder();
        for (int n = 0; n < 40; n++) hold(AppService.VIP, n % 2 == 0);
        var full = assertThrows(AdminException.class, () -> founder.android(agent.token, agent.client, adminToken, UUID.randomUUID(), "client", 1, 2));
        assertEquals(AdminException.Code.RATE_LIMITED, full.code());
        assertTrue(full.retryAfterSeconds() > 0);
        assertFalse(controls.paused(AppService.VIP));
        assertEquals(0, founder.view(agent.token, agent.client, adminToken).changesLeftToday());
    }

    /** The routes: exact bodies only, numbers as numbers, and the refusals with their codes. */
    @Test void theRoutesTakeExactBodiesOnly() throws Exception {
        founder();
        var beans = new org.springframework.beans.factory.support.DefaultListableBeanFactory();
        beans.registerSingleton("controls", founder);
        beans.registerSingleton("prices", prices);
        var mvc = org.springframework.test.web.servlet.setup.MockMvcBuilders.standaloneSetup(new AdminControlsController(
                beans.getBeanProvider(FounderControls.class), beans.getBeanProvider(FounderPrices.class))).setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
        String root = "/api/v1/admin/controls";
        assertEquals("200", route(mvc, "GET", root, null));
        assertEquals("200", route(mvc, "GET", root + "/prices", null));
        assertEquals("200", route(mvc, "PUT", root + "/services/vip", "{\"paused\":true}"));
        assertEquals("200", route(mvc, "PUT", root + "/subscription", "{\"active\":true,\"priceXaf\":3000,\"trialDays\":7,\"startsAt\":null}"));
        assertEquals("200", route(mvc, "PUT", root + "/android/client", "{\"minimum\":1,\"latest\":2}"));
        assertEquals("200", route(mvc, "POST", root + "/messages",
                "{\"fr\":\"Bonjour à tous\",\"en\":null,\"audience\":\"everyone\",\"tone\":\"info\",\"shown\":true,\"push\":false,\"days\":2}"));
        assertEquals("200", route(mvc, "POST", root + "/prices/preview", "{\"from\":\"launch-v10\",\"seatPercent\":5,\"vipPercent\":-5}"));
        assertEquals("422 SETTING_OUT_OF_RANGE", route(mvc, "PUT", root + "/subscription", "{\"active\":true,\"priceXaf\":1,\"trialDays\":7,\"startsAt\":null}"));
        assertEquals("422 SETTING_OUT_OF_RANGE", route(mvc, "PUT", root + "/android/driver", "{\"minimum\":3,\"latest\":2}"));
        assertEquals("200", route(mvc, "PUT", root + "/prices/first", "{\"from\":\"launch-v10\"}"));
        assertEquals("409 PRICES_CHANGED", route(mvc, "PUT", root + "/prices/first", "{\"from\":\"launch-v6\"}"));
        assertEquals("409 PRICES_CHANGED", route(mvc, "PUT", root + "/prices", "{\"from\":\"launch-v6\",\"seatPercent\":5,\"vipPercent\":5}"));
        for (String[] wrong : new String[][] {
                { "PUT", "/services/everything", "{\"paused\":true}" }, { "PUT", "/services/vip", "{\"paused\":\"true\"}" }, { "PUT", "/services/vip", "{}" },
                { "PUT", "/services/vip", "{\"paused\":true,\"by\":\"me\"}" }, { "PUT", "/services/vip", "{\"paused\":true,\"paused\":false}" },
                { "PUT", "/subscription", "{\"active\":true,\"priceXaf\":3000.5,\"trialDays\":7,\"startsAt\":null}" },
                { "PUT", "/subscription", "{\"active\":true,\"priceXaf\":\"3000\",\"trialDays\":7,\"startsAt\":null}" },
                { "PUT", "/subscription", "{\"active\":true,\"priceXaf\":99999999999,\"trialDays\":7,\"startsAt\":null}" },
                { "PUT", "/subscription", "{\"active\":true,\"priceXaf\":3000,\"trialDays\":7,\"startsAt\":\"demain\"}" },
                { "PUT", "/android/ios", "{\"minimum\":1,\"latest\":2}" }, { "PUT", "/messages/1", "{\"withdrawn\":true}" },
                { "PUT", "/messages/" + UUID.randomUUID(), "{\"withdrawn\":false}" },
                { "POST", "/messages", "{\"fr\":\"Bonjour\",\"en\":null,\"audience\":\"founders\",\"tone\":\"info\",\"shown\":true,\"push\":false,\"days\":2}" },
                { "PUT", "/prices/first", "{}" }, { "PUT", "/prices/first", "{\"from\":\"launch-v10\",\"to\":\"launch-v1\"}" },
                { "PUT", "/prices", "{\"from\":\"launch-v10\",\"seatPercent\":1e1,\"vipPercent\":5}" } }) {
            assertEquals("400 INVALID_REQUEST", route(mvc, wrong[0], root + wrong[1], wrong[2]), wrong[1] + " " + wrong[2]);
        }
        assertEquals("413", route(mvc, "PUT", root + "/services/vip", "{\"paused\":true" + " ".repeat(300) + "}").substring(0, 3));
    }

    /** Before any choice, and when the database cannot be read: everything open, at the prices of today. */
    @Test void withoutAChoiceEverythingIsOpen() {
        assertEquals(new AppControls.View(Set.of(), Map.of(), List.of(), SubscriptionPolicy.OFF, "launch-v10"), controls.view());
        var lost = new DriverManagerDataSource("jdbc:mysql://127.0.0.1:1/absente?connectTimeout=200", "personne", "rien");
        var blind = new AppControls(new JdbcTemplate(lost), gate, clock);
        assertEquals("launch-v10", blind.fareVersion());
        assertDoesNotThrow(() -> blind.require(AppService.RIDES));
    }

    // ---- His touches ----

    private FounderControls.ControlsView subscribe(boolean on, int price, int trial, Instant start) {
        return founder.subscription(agent.token, agent.client, adminToken, UUID.randomUUID(), on, price, trial, start);
    }
    private void hold(AppService service, boolean on) {
        if (agent == null) founder();
        founder.service(agent.token, agent.client, adminToken, UUID.randomUUID(), service, on);
        assertEquals(on, controls.paused(service));
    }
    private FounderControls.ControlsView say(String fr, String en, String audience, String tone, boolean shown, boolean push) {
        return founder.announce(agent.token, agent.client, adminToken, UUID.randomUUID(), fr, en, audience, tone, shown, push, 2);
    }
    private String sell(String from, int seats, int vip) {
        String version = prices.change(agent.token, agent.client, adminToken, UUID.randomUUID(), from, seats, vip).version();
        made.add(version);
        return version;
    }
    private static void refused(AdminException.Code code, org.junit.jupiter.api.function.Executable action) {
        assertEquals(code, assertThrows(AdminException.class, action).code());
    }
    private static void paused(AppService service, org.junit.jupiter.api.function.Executable action) {
        assertEquals(service, assertThrows(ServicePausedException.class, action).service());
    }
    private String basis(Login driver) { return access.access(driver.token, driver.client).basis(); }
    private long credit(Login who) { return Ledger.balance(jdbc, gate, Ledger.account(who.account.toString())); }
    private UUID waiting(Login driver, int price) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO subscription_period (gate_hash,id,account_id,state,price_xaf,request_mac,created_at) VALUES (?,?,?,?,?,?,?)", gate, id.toString(),
                driver.account.toString(), "awaiting_payment", price, mac(), utc());
        return id;
    }
    private PaymentException.Code payment(Login who, UUID period) {
        return assertThrows(PaymentException.class, () -> pay.pay(who.token, who.client, UUID.randomUUID(), "subscription", period, "credit", null, null)).code();
    }
    /** He buys thirty days with his credit. */
    private void buy(Login driver) {
        UUID period = subscriptions.purchase(driver.token, driver.client, UUID.randomUUID()).periodId();
        assertTrue(pay.pay(driver.token, driver.client, UUID.randomUUID(), "subscription", period, "credit", null, null).applied());
    }
    /** The paid days left to him once every trial is over, to the second; a gap or an overlap would show here. */
    private long paidDaysAfterTrial(Login driver) {
        var written = jdbc.queryForObject("SELECT ends_at FROM driver_trial WHERE gate_hash=? AND account_id=?", LocalDateTime.class, gate, driver.account.toString())
                .toInstant(ZoneOffset.UTC);
        Instant from = SubscriptionPolicy.read(jdbc, gate).trialEnd(written), at = from.isAfter(clock.instant()) ? from : clock.instant();
        Duration left = Duration.ZERO;
        for (var period : subscriptions.mine(driver.token, driver.client).stream().filter(p -> "paid".equals(p.state()) && p.endsAt().isAfter(at))
                .sorted(java.util.Comparator.comparing(SubscriptionService.PeriodView::startsAt)).toList()) {
            assertFalse(period.startsAt().isAfter(at.plus(left)), "no day without a trial or a period in between");
            assertEquals(SubscriptionService.PERIOD, Duration.between(period.startsAt(), period.endsAt()));
            left = Duration.between(at, period.endsAt());
        }
        return Math.round(left.toSeconds() / 86_400.0);
    }
    /** Every notice kept so far has reached everyone. */
    private void allSent() { jdbc.update("UPDATE announcement SET push_done_at=created_at WHERE gate_hash=? AND push_done_at IS NULL", gate); }
    private List<String> texts(String columns) {
        return jdbc.queryForList("SELECT CONCAT(" + columns + ") FROM announcement WHERE gate_hash=? ORDER BY created_at", String.class, gate);
    }
    private void phoneOf(Login who) {
        jdbc.update("INSERT INTO push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,platform,created_at,last_seen_at) VALUES (?,?,?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), who.account.toString(), mac(), new byte[40], "cle-1", "android", utc(), utc());
    }
    private String route(org.springframework.test.web.servlet.MockMvc mvc, String method, String path, String content) throws Exception {
        var request = org.springframework.test.web.servlet.request.MockMvcRequestBuilders.request(org.springframework.http.HttpMethod.valueOf(method), path)
                .header("Authorization", "Bearer " + new String(agent.token)).header("X-Waka-Client-Instance", agent.client)
                .header("X-Waka-Admin-Session", new String(adminToken));
        if (content != null) request.header("Idempotency-Key", UUID.randomUUID().toString()).contentType("application/json").content(content);
        var answer = mvc.perform(request).andReturn().getResponse();
        String text = answer.getContentAsString(java.nio.charset.StandardCharsets.UTF_8);
        var code = java.util.regex.Pattern.compile("\"code\":\"([A-Z_]+)\"").matcher(text);
        return answer.getStatus() + (code.find() ? " " + code.group(1) : "");
    }
    private int count(String query) { return jdbc.queryForObject(query, Integer.class, gate); }
    private LocalDateTime utc() { return LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC); }
    private static String client() { return UUID.randomUUID().toString(); }
    private static String mac() { return (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", ""); }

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
    private long earnings(Login who) { return Ledger.balance(jdbc, gate, Ledger.earnings(who.account.toString())); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }
    // ---- People ----

    /** An approved taxi driver (missing vehicle pieces waived by the agent, as the founder allows). */
    private Login driver(String phone, String plate, String category) {
        Login driver = login(phone);
        UUID app = applications.create(driver.token, driver.client, UUID.randomUUID(), category).applicationId();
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
        if (agent == null) founder();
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
    /** The founder, signed in to the administration; again after his session there ended. */
    private void founder() {
        if (agent == null) {
            agent = login(AGENT);
            admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
            secret = decode(admin.enroll(agent.token, agent.client).secret());
            admin.confirmEnrollment(agent.token, agent.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        }
        adminToken = openSession(agent);
    }
    private void days(long days) { clock.advance(days * 86_400); founder(); }
    private char[] openSession(Login who) {
        clock.advance(30);
        try (var grant = admin.open(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token();
        }
    }
    /** A member of the team who opens the administration for the first time. */
    private char[] enter(Login member) {
        byte[] own = decode(admin.enroll(member.token, member.client).secret());
        admin.confirmEnrollment(member.token, member.client, Totp.code(own, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(member.token, member.client, Totp.code(own, Totp.step(clock.instant()), Totp.DIGITS))) { return grant.token().clone(); }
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
