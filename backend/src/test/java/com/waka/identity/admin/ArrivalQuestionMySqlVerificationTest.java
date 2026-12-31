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
import com.waka.mobility.ride.RideException;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.notifications.DriverAlerts;
import com.waka.notifications.NotificationService;
import com.waka.notifications.PushSender;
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
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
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

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 16 and 29 December 2026 (« Demander au client », « l'arrivé validé par les deux parties »), on the real MySQL: a
 * ride its driver ends keeps its money until the client says whether they arrived. Yes, or no answer in time (ten minutes
 * near the arrival, the time to dispute more than 500 m from it): the driver is paid. No: the assistance decides, and nothing moves before. At 4.5 km the place costs 320 F, 279 F for the driver.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ArrivalQuestionMySqlVerificationTest {
    /** Each person signs in from their own phone (client instance). */
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    /** 488 m and 511 m before the arrival. */
    private static final GeoPoint ALMOST = new GeoPoint(new BigDecimal("3.8656"), new BigDecimal("11.52"));
    private static final GeoPoint SHORT = new GeoPoint(new BigDecimal("3.8654"), new BigDecimal("11.52"));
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
    private NotificationService notifications;
    private PersistentVoyageService voyages;
    private com.waka.mobility.incident.PersistentIncidentService incidents;
    private DataSourceTransactionManager manager;
    private final FakeProvider provider = new FakeProvider();
    /** What reached each phone: « kind | title | text ». */
    private record Push(String phone, String kind, String title, String body) { }
    /** How long the last notification of each kind waits for a phone that is off. */
    private final java.util.Map<String, Integer> seconds = new java.util.concurrent.ConcurrentHashMap<>();
    private final List<Push> pushes = new CopyOnWriteArrayList<>();
    private String gate, otpGate;
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login agent;
    private char[] adminToken;
    private com.waka.referrals.PersistentReferralService referrals;
    private com.waka.identity.session.EmailAccounts emails;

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
        keys = new byte[26][32];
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
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, "launch-v3",
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, provider, new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc, new ProfileCrypto(keys[17], keys[18], "cle-1", random), clock);
        var push = new PushSender() {
            @Override public Result send(String token, String title, String body) { return Result.SENT; }
            @Override public Result alert(String token, Alert alert) {
                pushes.add(new Push(token, alert.kind(), alert.title(), alert.body().replace((char) 0x202F, ' ')));
                seconds.put(alert.kind(), alert.ttlSeconds());
                return Result.SENT;
            }
        };
        notifications = new NotificationService(sessions, jdbc, new ProfileCrypto(keys[19], keys[20], "cle-1", random), keys[21], push, null,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com"));
        // Wired as in the server (LocalAppAssembly), but sent at once.
        var alerts = new DriverAlerts(sessions, jdbc, manager, applications, notifications, keys[22], Runnable::run, Runnable::run);
        rides.useAlerts(alerts);
        voyages.useAlerts(alerts);
        rides.useArrivalReports(incidents::notArrivedLocked);
        incidents.useHeldRides(rides::settleHeldLocked);
        referrals = new com.waka.referrals.PersistentReferralService(sessions, jdbc, random, clock);
        emails = new com.waka.identity.session.EmailAccounts(sessions, new ProfileCrypto(keys[23], keys[24], "email-local", random),
                new com.waka.identity.email.PasswordHasher(1_000, random), message -> { }, com.waka.identity.session.EmailAccounts.Policy.standard(), random);
        pay.useServicePaid((purpose, id) -> {
            if ("ride".equals(purpose)) rides.paid(id);
            else if ("voyage".equals(purpose)) voyages.paid(id);
        });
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
                for (String table : List.of("driver_piece_review", "refund_request", "incident_message", "incident", "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
                        "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim",
                        "promotion_code_failure", "promotion", "withdrawal", "payment", "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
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

    // ---- Near the arrival too, both confirm (founder, 29 December 2026: « l'arrivé validé par les deux parties », then « Payé après 10 min ») ----

    @Test void nearItsArrivalTheClientsYesPaysTheDriverAtOnce() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        int paid = 0;
        for (GeoPoint near : List.of(THERE, ALMOST)) {
            UUID ride = boarded(aminata, paul);
            pushes.clear();
            end(paul, ride, near);
            assertEquals(320, held(ride), "ended by the driver alone, nothing moves");
            assertEquals(paid * 279, earnings(paul));
            Instant until = clock.instant().plus(Duration.ofMinutes(10));
            var asked = arrivals(aminata).getFirst();
            assertEquals(List.of("asked", until), List.of(asked.state(), asked.answerBefore()));
            assertEquals(until, arrivals(paul).getFirst().answerBefore(), "the driver knows until when he waits");
            assertEquals(279, arrivals(paul).getFirst().driverXaf());
            assertEquals(one("ride", ride, 320, "asked"), kept(aminata));
            assertEquals(List.of("arrival_question | Es-tu bien arrivé ? | Ton chauffeur a terminé la course. Réponds oui ou non dans Ouimoon : sans réponse, il est payé à "
                    + until.atZone(java.time.ZoneId.of("Africa/Douala")).format(java.time.format.DateTimeFormatter.ofPattern("H' h 'mm")) + "."),
                    told(aminata));
            assertEquals(600, seconds.get("arrival_question"));

            assertEquals("confirmed", answer(aminata, ride, true).state());
            assertEquals(++paid * 279, earnings(paul));
            assertEquals(0, held(ride));
            assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata));
            assertEquals(List.of("ride_settled | Ton client est bien arrivé | Tes 279 F sont dans tes gains."), told(paul));
        }
        assertNoMoneyInHolds();
    }

    @Test void nearItsArrivalWithoutAnAnswerTheDriverIsPaidAfterTenMinutesAndThePaymentCanStillBeDisputed() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, ALMOST);
        Instant ended = clock.instant(), until = ended.plus(Duration.ofMinutes(10));
        assertEquals(ended.plus(Duration.ofHours(4)), instant("dispute_until", ride), "the time to dispute is not shortened");
        pushes.clear();
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until), "the last second still belongs to the client");
        clock.set(until.plusSeconds(1));
        assertEquals(one("ride", ride, 320, "leaving"), kept(aminata));
        assertEquals(List.of(), arrivals(aminata), "asked no more");
        assertEquals(List.of("asked"), arrivals(paul).stream().map(PersistentRideService.ArrivalView::state).toList(),
                "his share still waits: never said earned before it is paid");
        for (boolean arrived : new boolean[] { true, false }) {
            assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(aminata, ride, arrived)));
        }
        assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(until.plusSeconds(1)));
        assertEquals(279, earnings(paul));
        assertEquals(List.of(), arrivals(paul));
        assertNoMoneyInHolds();
        assertEquals(List.of("ride_settled | Ta course est payée | Tes 279 F sont dans tes gains."), told(paul));
        assertEquals("open", incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment",
                "Je suis descendue au marché, loin de chez moi.", true).state());
    }

    /** 500 m still counts as near, 501 m and an unknown position as far; a short time to dispute is never made longer. */
    @Test void theTimeToAnswerChangesRightAfterFiveHundredMetres() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, THERE);
        Instant ended = clock.instant();
        for (Integer metres : new Integer[] { 0, 500, 501, null }) {
            jdbc.update("UPDATE ride_reservation SET arrival_distance_m=? WHERE gate_hash=? AND id=?", metres, gate, ride.toString());
            Duration time = metres != null && metres <= 500 ? Duration.ofMinutes(10) : Duration.ofHours(4);
            assertEquals(ended.plus(time), arrivals(aminata).getFirst().answerBefore(), metres + " m");
            assertEquals(ended.plus(time), arrivals(paul).getFirst().answerBefore(), metres + " m");
        }
    }

    /** Disputed then decided within the ten minutes: he waits for their end, then is paid; refunded, nobody is paid twice. */
    @Test void nearItsArrivalADisputeDecidedAtOnceIsPaidAtTheEndOfTheTenMinutes() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, THERE);
        Instant until = clock.instant().plus(Duration.ofMinutes(10));
        UUID dispute = incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment",
                "Je suis descendue au marché, loin de chez moi.", true).incidentId();
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until.plusSeconds(1)), "the assistance decides first");
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), dispute, 1, "no_action", "REVIEWED", null);
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until));
        assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(until.plusSeconds(1)));
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until.plusSeconds(61)), "once");
        assertEquals(279, earnings(paul));
        assertNoMoneyInHolds();
    }

    @Test void nearItsArrivalANoOrADisputeKeepsTheMoneyForTheAssistance() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID no = boarded(aminata, paul);
        end(paul, no, THERE);
        pushes.clear();
        assertEquals("disputed", answer(aminata, no, false).state());
        assertEquals(List.of("ride_waiting | Ton client dit qu’il n’est pas arrivé | L’assistance regarde. Tes 279 F attendent sa décision."), told(paul));
        UUID disputed = boarded(aminata, paul);
        end(paul, disputed, THERE);
        incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", disputed, "payment", "Je suis descendue au marché, loin de chez moi.", true);
        for (Duration later : List.of(Duration.ofMinutes(11), Duration.ofHours(5))) {
            assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(clock.instant().plus(later)));
        }
        assertEquals(640, held(no) + held(disputed));
        assertEquals(0, earnings(paul));
    }

    // ---- Far from it: the client is asked ----

    @Test void endedTooFarTheMoneyWaitsAndAYesPaysTheDriverAtOnceOnce() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        phones(paul, aminata);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID usual = boarded(aminata, paul);
        end(paul, usual, THERE);
        answer(aminata, usual, true);
        UUID ride = boarded(aminata, paul);
        pushes.clear();

        end(paul, ride, SHORT);
        assertEquals("finished", state(ride));
        assertEquals(320, held(ride));
        assertEquals(279, earnings(paul), "the first ride only");
        assertEquals(9_360, credit(aminata));
        assertEquals(List.of("arrival_question | Es-tu bien arrivé ? | Ton chauffeur a terminé la course à 510 m de ton arrivée. Réponds oui ou non dans Ouimoon."),
                told(aminata));
        Instant before = instant("dispute_until", ride);
        assertEquals(clock.instant().plus(Duration.ofHours(4)), before, "the time to dispute that already exists");
        // Each sees what concerns them: the client never the driver's share, as everywhere.
        assertEquals(List.of(new PersistentRideService.ArrivalView(ride, instant("created_at", ride), "client", "asked", before, 511, 0, null)), arrivals(aminata));
        assertEquals(List.of(new PersistentRideService.ArrivalView(ride, instant("created_at", ride), "driver", "asked", before, 511, 279, null)), arrivals(paul));
        assertEquals(List.of(), arrivals(sandrine));
        // « Terminer » again asks nothing more, and the driver is free: he takes the next client.
        end(paul, ride, THERE);
        assertEquals(1, told(aminata).size());
        assertEquals(320, held(ride));
        assertNotNull(accepted(sandrine, paul));

        pushes.clear();
        for (int i = 0; i < 2; i++) {
            assertEquals(new PersistentRideService.ArrivalView(ride, instant("created_at", ride), "client", "confirmed", null, 511, 0, null), answer(aminata, ride, true));
        }
        assertEquals(2 * 279, earnings(paul));
        assertEquals(0, held(ride));
        assertEquals(release(usual), release(ride), "shared out exactly as any other ride");
        assertEquals(List.of("ride_settled | Ton client est bien arrivé | Tes 279 F sont dans tes gains."), told(paul));
        assertEquals(List.of(), arrivals(aminata));
        assertEquals(List.of(), arrivals(paul));
        assertEquals(RideException.Code.ALREADY_ANSWERED, refused(() -> answer(aminata, ride, false)));
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(before.plusSeconds(1)));
        assertEquals(2 * 279, earnings(paul));
    }

    /** Turning the location off never avoids the question. */
    @Test void withoutARecentPositionTheClientIsAskedToo() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID old = boarded(aminata, paul);
        rides.presence(paul.token, paul.client, true, THERE);
        clock.advance(61);
        pushes.clear();
        rides.driverAction(paul.token, paul.client, old, "finish", null);
        assertEquals(320, held(old));
        assertNull(arrivals(aminata).getFirst().metres());
        assertEquals(List.of("arrival_question | Es-tu bien arrivé ? | Ton chauffeur a terminé la course. Réponds oui ou non dans Ouimoon."), told(aminata));
        assertEquals(Duration.between(clock.instant(), instant("dispute_until", old)).toSeconds(), (long) seconds.get("arrival_question"),
                "the question waits for a phone that is off as long as the client may answer");
        answer(aminata, old, true);

        UUID offline = boarded(aminata, paul);
        rides.presence(paul.token, paul.client, false, THERE);
        rides.driverAction(paul.token, paul.client, offline, "finish", null);
        assertEquals(320, held(offline));
        assertEquals(279, earnings(paul));
    }

    @Test void withoutAnAnswerTheDriverIsPaidWhenTheTimeToDisputeIsOver() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        Instant until = instant("dispute_until", ride);
        pushes.clear();

        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until), "the last second still belongs to the client");
        assertEquals(0, earnings(paul));
        // Just after, before the minute's round has paid: the money still waits, but the client's time is over.
        clock.set(until.plusSeconds(1));
        Login late = login(phone(20));
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(late, ride, false)));
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(late, ride, true)));
        assertEquals(0, incidentsOf(ride));
        assertEquals(0, earnings(paul));
        assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(until.plusSeconds(1)));
        assertEquals(279, earnings(paul));
        assertNoMoneyInHolds();
        assertEquals(List.of("ride_settled | Ta course est payée | Tes 279 F sont dans tes gains."), told(paul));
        assertEquals(List.of(), told(aminata));
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until.plus(Duration.ofDays(2))));
        assertEquals(279, earnings(paul));

        // Too late: the money is gone to the driver, nothing can be answered any more.
        clock.set(until.plusSeconds(2));
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(late, ride, false)));
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(late, ride, true)));
        assertEquals(0, incidentsOf(ride));
    }

    /**
     * His client's answer reaches the driver's open screen at once, whatever it is, and so does a payment by the minute's
     * round; a refused answer is told to nobody.
     */
    @Test void theDriversOpenScreenIsToldAsSoonAsItsClientHasAnswered() {
        var signals = new com.waka.notifications.ScreenSignals();
        rides.useSignals(signals);
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        for (String end : List.of("yes", "no", "round")) {
            UUID ride = boarded(aminata, paul);
            String driverMark = mark(signals, paul), clientMark = mark(signals, aminata);
            end(paul, ride, CENTRE);
            assertEquals(Set.of(com.waka.notifications.ScreenSignals.Part.RIDES), news(signals, aminata, clientMark), "the question waits for her");
            assertEquals(Set.of(com.waka.notifications.ScreenSignals.Part.RIDES), news(signals, paul, driverMark));

            String before = mark(signals, paul);
            for (Login other : List.of(paul, sandrine)) assertEquals(RideException.Code.NOT_FOUND, refused(() -> answer(other, ride, true)));
            assertEquals(Set.of(), news(signals, paul, before), "nothing has changed");

            if ("round".equals(end)) assertEquals(1, rides.settleArrivals(instant("dispute_until", ride).plusSeconds(1)).paid());
            else answer(aminata, ride, "yes".equals(end));
            assertEquals(Set.of(com.waka.notifications.ScreenSignals.Part.RIDES), news(signals, paul, before), end);
            String after = mark(signals, paul);
            if (!"round".equals(end)) answer(aminata, ride, "yes".equals(end));
            assertEquals(Set.of(), news(signals, paul, after), "the same answer again changes nothing");
        }
    }
    private static String mark(com.waka.notifications.ScreenSignals signals, Login who) {
        var heard = new ArrayList<com.waka.notifications.ScreenSignals.News>();
        assertNull(signals.listen(who.account, null, heard::add, heard::add), "a first question is answered at once");
        return heard.getFirst().next();
    }
    /** What changed since this mark, nothing when the question stays open. */
    private static Set<com.waka.notifications.ScreenSignals.Part> news(com.waka.notifications.ScreenSignals signals, Login who, String since) {
        var heard = new ArrayList<com.waka.notifications.ScreenSignals.News>();
        var open = signals.listen(who.account, since, heard::add, heard::add);
        if (open == null) return heard.getFirst().parts();
        open.leave();
        return Set.of();
    }

    // ---- No: the assistance decides ----

    @Test void aNoKeepsTheMoneyUntilTheAssistanceDecides() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        Instant until = instant("dispute_until", ride);
        pushes.clear();

        var said = answer(aminata, ride, false);
        assertEquals("disputed", said.state());
        assertEquals(said, answer(aminata, ride, false), "said twice, written once");
        assertEquals(1, incidentsOf(ride));
        assertEquals(List.of("ride_waiting | Ton client dit qu’il n’est pas arrivé | L’assistance regarde. Tes 279 F attendent sa décision."), told(paul));
        assertEquals(RideException.Code.ALREADY_ANSWERED, refused(() -> answer(aminata, ride, true)));
        // The assistance has it among the payment disputes, with the distance and what happens to the money.
        var queued = incidents.queue(agent.token, agent.client, adminToken).getFirst();
        assertEquals(said.incidentId(), queued.incidentId());
        assertEquals("payment", queued.category());
        assertEquals("open", queued.state());
        assertEquals(320, queued.paidXaf());
        assertEquals("À la question « Es-tu bien arrivé ? », le client a répondu non. Le chauffeur a terminé la course à 3,2 km de l’arrivée. "
                + "L’argent de la course reste bloqué jusqu’à la décision de l’assistance.", queued.messages().getFirst().text());
        assertEquals(List.of(new PersistentRideService.ArrivalView(ride, instant("created_at", ride), "client", "disputed", null, 3152, 0, said.incidentId())), arrivals(aminata));
        assertEquals(List.of(new PersistentRideService.ArrivalView(ride, instant("created_at", ride), "driver", "disputed", null, 3152, 279, said.incidentId())), arrivals(paul));
        assertEquals(queued.messages().getFirst().text(), incidents.mine(paul.token, paul.client).getFirst().messages().getFirst().text(),
                "the driver can answer it: Ouimoon wrote this sentence, not the client");

        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(until.plus(Duration.ofDays(30))), "never by itself");
        assertEquals(320, held(ride));

        // Decided without a refund, then contested before the round: it waits again.
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), said.incidentId(), 1, "no_action", "REVIEWED", null);
        incidents.message(aminata.token, aminata.client, UUID.randomUUID(), said.incidentId(), "contest", "Je suis descendue au marché, pas chez moi.");
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(clock.instant()));
        assertEquals(one("ride", ride, 320, "disputed"), kept(aminata));
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), said.incidentId(), 3, "no_action", "REVIEWED", null);
        assertEquals(one("ride", ride, 320, "leaving"), kept(aminata), "decided: the assistance no longer has it");
        pushes.clear();
        assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(clock.instant()));
        assertEquals(279, earnings(paul));
        assertEquals(9_680, credit(aminata));
        assertEquals(List.of("ride_settled | Ta course est payée | Tes 279 F sont dans tes gains."), told(paul));
        assertEquals(List.of(), arrivals(paul));
        assertNoMoneyInHolds();
    }

    @Test void aRefundGoesToTheClientFromTheHeldMoneyOnlyWhenTheFinanceAgrees() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        Login marcelle = finance(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        phones(paul, aminata);
        fund(aminata, 10_000);
        for (boolean agreed : List.of(false, true)) {
            long earned = earnings(paul), credit = credit(aminata), revenue = Ledger.balance(jdbc, gate, Ledger.REVENUE);
            UUID ride = boarded(aminata, paul);
            end(paul, ride, CENTRE);
            var said = answer(aminata, ride, false);
            incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), said.incidentId(), 1, "refund_review", "NOT_DROPPED", null, 320L, "driver");
            assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(clock.instant().plus(Duration.ofDays(3))),
                    "a refund waits for the finance: the driver is not paid meanwhile");
            assertEquals(320, held(ride));
            assertEquals("disputed", arrivals(paul).getFirst().state());
            assertEquals(one("ride", ride, 320, "disputed"), kept(aminata), "a refund waits for the finance");
            var refund = incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "pending").getFirst();
            UUID key = UUID.randomUUID();
            if (agreed) {
                for (int i = 0; i < 2; i++) {
                    var out = incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, key, refund.refundId(), 1);
                    assertEquals(List.of("approved", 320L, 279L, 41L), List.of(out.state(), out.amountXaf(), out.driverTakenXaf(), out.revenueTakenXaf()));
                }
                assertEquals(credit, credit(aminata), "everything back");
                assertEquals(earned, earnings(paul), "nothing for this ride");
                assertEquals(revenue, Ledger.balance(jdbc, gate, Ledger.REVENUE));
            } else {
                incidents.reject(marcelle.token, marcelle.client, marcelleAdmin, key, refund.refundId(), 1, "NO_EVIDENCE", null);
                assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(clock.instant()));
                assertEquals(credit - 320, credit(aminata));
                assertEquals(earned + 279, earnings(paul));
            }
            assertEquals(0, held(ride));
            assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(clock.instant().plus(Duration.ofDays(3))));
            assertEquals(List.of(), arrivals(paul));
        }
        assertNoMoneyInHolds();
    }

    // ---- Who may answer, and how often ----

    @Test void onlyTheClientOfTheRideAnswersAndTheOthersLearnNothing() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        assertEquals(RideException.Code.ARRIVAL_NOT_ASKED, refused(() -> answer(aminata, ride, true)), "still on board");
        end(paul, ride, CENTRE);
        for (Login other : List.of(paul, sandrine)) {
            for (boolean arrived : List.of(true, false)) {
                assertEquals(RideException.Code.NOT_FOUND, refused(() -> answer(other, ride, arrived)));
            }
        }
        assertEquals(RideException.Code.NOT_FOUND, refused(() -> answer(aminata, UUID.randomUUID(), true)));
        assertEquals(320, held(ride));
        assertEquals(0, earnings(paul));
        assertEquals(0, incidentsOf(ride));
        assertEquals("asked", arrivals(aminata).getFirst().state());
    }

    /** The client wrote to the assistance about the payment without answering: it is the same as a no. */
    @Test void aPaymentDisputeHoldsTheMoneyToo() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        UUID dispute = incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment",
                "Le chauffeur m'a déposée au rond-point, loin de chez moi.", true).incidentId();
        assertEquals("disputed", arrivals(aminata).getFirst().state(), "asked no more");
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(aminata, ride, true)));
        assertEquals(dispute, answer(aminata, ride, false).incidentId(), "the same dispute, not a second one");
        assertEquals(1, incidentsOf(ride));
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(clock.instant().plus(Duration.ofDays(9))));
        assertEquals(320, held(ride));
    }

    /**
     * Only the client's own payment dispute holds the money. A report about anything else leaves the rule as it is, and tells
     * the driver nothing (« Assistance seule », 12 December 2026): his share would wait, and he would guess who wrote.
     */
    @Test void aReportAboutSomethingElseNeitherHoldsTheMoneyNorShows() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        for (String category : List.of("safety", "cash_request", "lost_item")) {
            long earned = earnings(paul);
            UUID ride = boarded(aminata, paul);
            end(paul, ride, CENTRE);
            Login reporter = "lost_item".equals(category) ? paul : aminata;
            var before = arrivals(paul);
            incidents.report(reporter.token, reporter.client, UUID.randomUUID(), "ride", ride, category, "Cela s'est passé au carrefour Bastos, vers midi.", false);
            assertEquals(before, arrivals(paul), category);
            assertEquals(List.of("asked"), arrivals(aminata).stream().map(PersistentRideService.ArrivalView::state).toList());
            Instant over = instant("dispute_until", ride).plusSeconds(1);
            assertEquals(new PersistentRideService.Arrived(1, 0, List.of()), rides.settleArrivals(over), category + ": no answer is a yes");
            assertEquals(earned + 279, earnings(paul));
            assertEquals(0, held(ride));
        }
    }

    /** The driver disputed the payment first and the assistance closed it for good: there is nothing left to decide. */
    @Test void afterAFinalDecisionOnThePaymentANoIsRefusedAndWritesNothing() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        UUID dispute = incidents.report(paul.token, paul.client, UUID.randomUUID(), "ride", ride, "payment",
                "La cliente est descendue avant l'arrivée, à sa demande.", true).incidentId();
        assertEquals("asked", arrivals(aminata).getFirst().state(), "the driver's own dispute does not answer for the client");
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), dispute, 1, "no_action", "REVIEWED", null, null, null, true);
        assertEquals(RideException.Code.ANSWER_CLOSED, refused(() -> answer(aminata, ride, false)));
        assertEquals(1, incidentsOf(ride));
        assertNull(jdbc.queryForObject("SELECT arrival_answer FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString()));
        assertEquals("confirmed", answer(aminata, ride, true).state());
        assertEquals(279, earnings(paul));
    }

    /** A part given back, nobody at fault: the driver keeps his share, the part comes from Ouimoon. */
    @Test void aPartialRefundPaysTheDriverAndGivesBackThePart() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), marcelle = finance(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        var said = answer(aminata, ride, false);
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), said.incidentId(), 1, "refund_review", "NOT_DROPPED", null, 100L, "none");
        var refund = incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "pending").getFirst();
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(), refund.refundId(), 1);
        assertEquals(279, earnings(paul));
        assertEquals(10_000 - 320 + 100, credit(aminata));
        assertEquals(41 - 100, Ledger.balance(jdbc, gate, Ledger.REVENUE));
        assertNoMoneyInHolds();
        assertEquals(List.of(), arrivals(aminata));
    }

    /** With a launch offer the client paid 100 F at least: the whole price waits, and the whole price is shared out. */
    @Test void aRidePaidInPartByAnOfferWaitsAndIsSharedOutInFull() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        firstRideOffer(100);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        assertEquals(9_900, credit(aminata));
        assertEquals(320, held(ride));
        answer(aminata, ride, true);
        assertEquals(279, earnings(paul));
        assertNoMoneyInHolds();
    }

    /** A « yes » takes nothing from the client's own time to dispute the payment. */
    @Test void afterAYesThePaymentCanStillBeDisputedInTime() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        answer(aminata, ride, true);
        assertEquals("open", incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment",
                "Le prix ne correspond pas à ce qui était annoncé.", true).state());
        assertEquals(279, earnings(paul), "paid, as at any ride's end");
        assertEquals(List.of(), arrivals(aminata));
    }

    /** Answering the question the server asks is never refused for too many disputes, and costs none of them. */
    @Test void aNoIsOutsideTheThreeDisputesOfTheMonth() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        for (int i = 0; i < 4; i++) {
            UUID ride = boarded(aminata, paul);
            end(paul, ride, CENTRE);
            assertEquals("disputed", answer(aminata, ride, false).state());
        }
        for (int i = 0; i < 3; i++) {
            UUID ride = boarded(aminata, paul);
            end(paul, ride, THERE);
            incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment", "Le chauffeur a fait un très long détour en ville.", true);
        }
        UUID last = boarded(aminata, paul);
        end(paul, last, CENTRE);
        assertEquals("disputed", answer(aminata, last, false).state());
        UUID more = boarded(aminata, paul);
        end(paul, more, THERE);
        assertEquals(com.waka.mobility.incident.IncidentException.Code.TOO_MANY_DISPUTES, assertThrows(com.waka.mobility.incident.IncidentException.class,
                () -> incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", more, "payment", "Le chauffeur a fait un très long détour en ville.", true)).code());
    }

    // ---- The money, whatever happens at the same moment ----

    @Test void twoTouchesAndTheRoundAtTheSameMomentPayOnce() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        var pool = Executors.newFixedThreadPool(3);
        try {
            for (int i = 1; i <= 4; i++) {
                UUID ride = boarded(aminata, paul);
                end(paul, ride, CENTRE);
                Instant after = instant("dispute_until", ride).plusSeconds(1);
                pushes.clear();
                var ready = new CountDownLatch(1);
                var one = pool.submit(() -> { ready.await(); return answered(aminata, ride); });
                var two = pool.submit(() -> { ready.await(); return answered(aminata, ride); });
                var round = pool.submit(() -> { ready.await(); return rides.settleArrivals(after); });
                ready.countDown();
                // Closed by the round, or confirmed: never anything else.
                for (var touch : List.of(one, two)) assertTrue(Set.of("confirmed", "ANSWER_CLOSED").contains(touch.get(30, TimeUnit.SECONDS)));
                assertEquals(List.of(), round.get(30, TimeUnit.SECONDS).blocked());
                assertEquals(279L * i, earnings(paul));
                assertEquals(10_000 - 320L * i, credit(aminata));
                assertEquals(1, told(paul).size(), "told once");
            }
            assertNoMoneyInHolds();
        } finally { pool.shutdownNow(); }
    }

    /** « Oui » and « Non » on two phones, and the round, all at once, near the arrival: one answer counts, the money moves once or not at all. */
    @Test void yesAndNoAtTheSameMomentNeverBothCount() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        var pool = Executors.newFixedThreadPool(3);
        try {
            long paid = 0, kept = 0;
            for (int i = 1; i <= 6; i++) {
                UUID ride = boarded(aminata, paul);
                end(paul, ride, THERE);
                Instant after = clock.instant().plus(Duration.ofMinutes(10)).plusSeconds(1);
                assertTrue(after.isBefore(instant("dispute_until", ride)), "the ten minutes");
                boolean round = i % 2 == 0;
                var ready = new CountDownLatch(1);
                var yes = pool.submit(() -> { ready.await(); return answered(aminata, ride, true); });
                var no = pool.submit(() -> { ready.await(); return answered(aminata, ride, false); });
                var over = pool.submit(() -> { ready.await(); return round ? rides.settleArrivals(after) : null; });
                ready.countDown();
                String said = yes.get(30, TimeUnit.SECONDS), denied = no.get(30, TimeUnit.SECONDS);
                if (round) assertEquals(List.of(), over.get(30, TimeUnit.SECONDS).blocked());
                assertFalse("confirmed".equals(said) && "disputed".equals(denied), "never both");
                if ("disputed".equals(denied)) { kept += 320; assertEquals(320, held(ride)); }
                else { paid += 279; assertEquals(0, held(ride)); }
                assertEquals(paid, earnings(paul));
                assertEquals(10_000 - 320L * i, credit(aminata));
            }
            assertEquals(kept, 320 * (6 - paid / 279));
        } finally { pool.shutdownNow(); }
    }

    /** The referrers' bonuses follow the ride's own end, held with the money, and a full refund cancels them. */
    @Test void theReferrersBonusIsOwedOnlyOnceTheDriverIsPaid() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), brice = login(phone(30));
        referrals.attach(aminata.token, aminata.client, referrals.mine(brice.token, brice.client).referralCode());
        Login marcelle = finance(phone(2));
        char[] marcelleAdmin = openSession(marcelle);
        fund(aminata, 10_000);
        UUID paid = boarded(aminata, paul);
        end(paul, paid, CENTRE);
        assertEquals(0, bonuses(paid, "HELD"), "nothing is owed while the client has not answered");
        Instant end = instant("ended_at", paid);
        clock.advance(600);
        answer(aminata, paid, true);
        assertEquals(1, bonuses(paid, "HELD"));
        assertEquals(end, jdbc.queryForObject("SELECT ride_ended_at FROM referral_bonus WHERE gate_hash=? AND ride_id=?", LocalDateTime.class, gate,
                paid.toString()).toInstant(ZoneOffset.UTC), "the end of the ride, not of the answer");

        UUID refunded = boarded(aminata, paul);
        end(paul, refunded, CENTRE);
        var said = answer(aminata, refunded, false);
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), said.incidentId(), 1, "refund_review", "NOT_DROPPED", null, 320L, "none");
        incidents.approve(marcelle.token, marcelle.client, marcelleAdmin, UUID.randomUUID(),
                incidents.refunds(marcelle.token, marcelle.client, marcelleAdmin, "pending").getFirst().refundId(), 1);
        assertEquals(0, bonuses(refunded, "HELD"), "refunded in full: no bonus");
        assertEquals(2 * 279, earnings(paul), "not at fault: he keeps his share, Ouimoon pays");
        assertNoMoneyInHolds();
    }

    /** A ride the server cannot share out is named once an hour and delays no other. */
    @Test void aRideThatCannotBeSharedOutIsNamedAndDelaysNoOther() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD"), aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID broken = boarded(aminata, paul);
        end(paul, broken, CENTRE);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID sound = boarded(sandrine, samuel);
        end(samuel, sound, CENTRE);
        jdbc.update("UPDATE ride_reservation SET commission_xaf=commission_xaf+1,driver_xaf=driver_xaf-1 WHERE gate_hash=? AND id=?", gate, broken.toString());
        Instant at = instant("dispute_until", sound).plusSeconds(1);
        var named = List.of(new PersistentRideService.Blocked(broken, "RIDE_SETTLEMENT_MISMATCH"));
        assertEquals(new PersistentRideService.Arrived(1, 0, named), rides.settleArrivals(at));
        assertEquals(new PersistentRideService.Arrived(0, 0, List.of()), rides.settleArrivals(at.plusSeconds(60)), "not said every minute");
        assertEquals(320, held(broken));
        assertEquals(0, earnings(paul));
        assertEquals(279, earnings(samuel));
    }

    /** The end the server decides two hours later stays as the founder chose it on 15 December: paid, with time to dispute. */
    /** Founder, 29 December 2026: « c'est uniquement à l'arrivé validé par les deux parties »: a forgotten ride asks as well. */
    @Test void aRideTheServerEndsByItselfAsksItsClientToo() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID forgotten = boarded(aminata, paul);
        pushes.clear();
        Instant at = instant("boarded_at", forgotten).plus(Duration.ofHours(3));
        assertEquals(1, rides.closeForgotten(at).finished());
        assertEquals(0, earnings(paul), "closed two hours after its end, and not paid without its client");
        assertEquals(320, held(forgotten));
        var asked = arrivals(aminata).getFirst();
        assertEquals("asked", asked.state());
        assertNull(asked.metres(), "where the car is now says nothing of the arrival");
        assertEquals(instant("dispute_until", forgotten), asked.answerBefore(), "hours, not minutes");
        assertEquals("asked", arrivals(paul).getFirst().state());
        assertEquals(one("ride", forgotten, 320, "asked"), kept(aminata));
        assertEquals(List.of("ride_closed | Es-tu bien arrivé ? | Ton chauffeur n’avait pas fermé la course, Ouimoon l’a fait. Réponds oui ou non dans Ouimoon : "
                + "sans réponse, il est payé dans 4 h."), told(aminata));
        assertEquals("confirmed", answer(aminata, forgotten, true).state());
        assertEquals(279, earnings(paul));

        // Nobody answers: paid at the end of the time to dispute, once.
        UUID silent = boarded(aminata, paul);
        Instant later = instant("boarded_at", silent).plus(Duration.ofHours(3));
        assertEquals(1, rides.closeForgotten(later).finished());
        assertEquals(0, rides.settleArrivals(instant("dispute_until", silent)).paid());
        assertEquals(1, rides.settleArrivals(instant("dispute_until", silent).plusSeconds(1)).paid());
        assertEquals(0, rides.settleArrivals(instant("dispute_until", silent).plusSeconds(61)).paid());
        assertEquals(2 * 279, earnings(paul));
        assertNoMoneyInHolds();
    }

    /** Neither the client nor the driver closes their account while this money waits. */
    @Test void noAccountIsClosedWhileTheMoneyWaits() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 320);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        for (Login who : List.of(aminata, paul)) {
            assertEquals(com.waka.identity.session.AccountDeletions.Blocker.RIDE_IN_PROGRESS, emails.deletionCheck(who.token, who.client).blocker());
        }
        answer(aminata, ride, true);
        assertNull(emails.deletionCheck(aminata.token, aminata.client).blocker());
    }

    // ---- What the client reads about the money he paid (founder, 16 December 2026: « un espace visible par le client mais pas sur son solde ») ----

    @Test void whatTheClientPaidStaysInSightUntilTheDriverIsPaid() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        UUID ride = accepted(aminata, paul);
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata), "nothing paid yet");
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        assertEquals(9_680, pay.wallet(aminata.token, aminata.client).creditXaf(), "no longer in the credit");
        assertEquals(one("ride", ride, 320, "paid"), kept(aminata));
        rides.driverAction(paul.token, paul.client, ride, "arrive", null);
        assertEquals(one("ride", ride, 320, "paid"), kept(aminata));
        rides.driverAction(paul.token, paul.client, ride, "board", rides.ride(aminata.token, aminata.client, ride).boardingCode());
        assertEquals(one("ride", ride, 320, "riding"), kept(aminata));
        // Neither the driver nor anybody else learns what a client paid.
        for (Login other : List.of(paul, sandrine)) assertEquals(new PaymentService.HeldView(0, List.of()), kept(other));
        end(paul, ride, THERE);
        assertEquals(one("ride", ride, 320, "asked"), kept(aminata), "both must confirm the arrival");
        for (Login other : List.of(paul, sandrine)) assertEquals(new PaymentService.HeldView(0, List.of()), kept(other));
        answer(aminata, ride, true);
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata), "the driver has it");

        UUID far = boarded(aminata, paul);
        end(paul, far, CENTRE);
        assertEquals(one("ride", far, 320, "asked"), kept(aminata));
        answer(aminata, far, true);
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata));

        UUID refused = boarded(aminata, paul);
        end(paul, refused, CENTRE);
        answer(aminata, refused, false);
        assertEquals(one("ride", refused, 320, "disputed"), kept(aminata));
        // Another ride beside it: both are there, the newest first, and the total is theirs.
        clock.advance(60);
        UUID next = paid(aminata, paul);
        assertEquals(new PaymentService.HeldView(640, List.of(item("ride", next, 320, "paid"), item("ride", refused, 320, "disputed"))), kept(aminata));
        rides.cancelByClient(aminata.token, aminata.client, next);
        assertEquals(one("ride", refused, 320, "disputed"), kept(aminata));
        assertEquals(10_000 - 3 * 320, credit(aminata), "the cancelled one is back in the credit");
    }

    /** The minute between the client's last second and the round that pays: neither lost from sight nor still asked. */
    @Test void afterTheTimeToAnswerItIsSaidToBeLeavingForTheDriver() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        Instant until = instant("dispute_until", ride);
        clock.set(until.plusSeconds(1));
        Login later = login(phone(20));
        assertEquals(one("ride", ride, 320, "leaving"), kept(later));
        rides.settleArrivals(until.plusSeconds(1));
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(later));
    }

    /** Disputed from Activity and refused before the end of the time to answer: a « yes » would be refused, so it is not asked. */
    @Test void aDisputeAlreadyDecidedIsNeverAskedAgain() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        end(paul, ride, CENTRE);
        incidents.report(paul.token, paul.client, UUID.randomUUID(), "ride", ride, "payment", "La cliente est descendue avant, à sa demande.", true);
        assertEquals(one("ride", ride, 320, "asked"), kept(aminata), "the driver's own dispute is not hers");
        UUID dispute = incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "payment", "Je suis descendue au marché, loin de chez moi.", true).incidentId();
        assertEquals(one("ride", ride, 320, "disputed"), kept(aminata));
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), dispute, 1, "no_action", "REVIEWED", null);
        assertEquals(one("ride", ride, 320, "leaving"), kept(aminata));
    }

    /** Only what left his own pocket, never Ouimoon's part, and never more than the ledger received whatever a row says. */
    @Test void theSumIsWhatTheClientHimselfPaid() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        firstRideOffer(50);
        UUID ride = paid(aminata, paul);
        long his = 10_000 - credit(aminata);
        assertTrue(his > 0 && his < 320);
        assertEquals(one("ride", ride, his, "paid"), kept(aminata));
        jdbc.update("UPDATE ride_reservation SET price_xaf=90000,driver_xaf=90000-commission_xaf WHERE gate_hash=? AND id=?", gate, ride.toString());
        assertEquals(one("ride", ride, his, "paid"), kept(aminata));
        // Given back, then its row put back by hand: the money is in the credit, nothing is kept.
        Login samuel = driver(phone(11), "CE 802-CD"), marthe = login(phone(22));
        fund(marthe, 10_000);
        UUID back = paid(marthe, samuel);
        rides.cancelByClient(marthe.token, marthe.client, back);
        jdbc.update("UPDATE ride_reservation SET state='confirmed',refund_xaf=NULL,ended_at=NULL WHERE gate_hash=? AND id=?", gate, back.toString());
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(marthe));
    }

    @Test void aPaidSeatIsKeptUntilTheDeparture() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        Instant start = clock.instant().plus(Duration.ofHours(30));
        UUID voyage = voyages.publish(paul.token, paul.client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 6000), 0, 0).voyageId();
        UUID seat = voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage, 0, 1, 1).reservationId();
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata));
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "voyage", seat, "credit", null, null).applied());
        assertEquals(one("voyage", seat, 6_000, "paid"), kept(aminata));
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(paul));
        voyages.cancelReservation(aminata.token, aminata.client, seat);
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(aminata));
        assertEquals(10_000, credit(aminata));
    }

    private PaymentService.HeldView kept(Login who) { return pay.held(who.token, who.client); }
    private PaymentService.HeldView one(String kind, UUID id, long xaf, String state) { return new PaymentService.HeldView(xaf, List.of(item(kind, id, xaf, state))); }
    private PaymentService.HeldItem item(String kind, UUID id, long xaf, String state) {
        Instant at = jdbc.queryForObject("SELECT created_at FROM " + kind.replace("ride", "ride_reservation").replace("voyage", "voyage_reservation")
                + " WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, id.toString()).toInstant(ZoneOffset.UTC);
        return new PaymentService.HeldItem(kind, id, at, xaf, state);
    }

    // ---- Mapbox times (18 December 2026): a driver up to 12 min 30 away is asked, and the base keeps his proposal ----

    /** With Mapbox's longer times the search keeps drivers up to 750 s away; the base refused more than 600 s and the search
     *  answered 503 (found on the demo with a ride from Lille to Roubaix, 18 December 2026). */
    @Test void aDriverElevenMinutesAwayByMapboxIsAsked() {
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var mapboxQuotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()), fares,
                "launch-v4", (a, b) -> new BigDecimal("12892"), com.waka.geo.ServedAreas.LAUNCH, clock);
        var mapboxRides = new PersistentRideService(sessions, jdbc, applications, mapboxQuotes, fares, (from, to) -> 700,
                new ProfileCrypto(keys[11], keys[12], "cle-1", new SecureRandom()), clock);
        mapboxRides.pickupWithin(PersistentRideService.MAX_PICKUP_SECONDS_MAPBOX);
        mapboxRides.useAlerts(new DriverAlerts(sessions, jdbc, manager, applications, notifications, keys[22], Runnable::run, Runnable::run));
        mapboxRides.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ofSeconds(30));
        Login paul = driver(phone(11), "CE 802-AB"), aminata = login(phone(21));
        mapboxRides.presence(paul.token, paul.client, true, THERE);
        var quote = mapboxQuotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        var search = mapboxRides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId());
        assertEquals("searching", search.state());
        assertTrue(search.proposalPending(), "Paul, 700 s away by Mapbox, is asked");
        assertEquals(700, jdbc.queryForObject("SELECT MAX(pickup_seconds) FROM ride_proposal", Integer.class));
        var proposal = mapboxRides.proposals(paul.token, paul.client).getFirst();
        assertNotNull(mapboxRides.respond(paul.token, paul.client, proposal.proposalId(), true).reservationId());
    }

    // ---- Arrivals ----

    /** The driver touches « Terminer » from there. */
    private void end(Login driver, UUID ride, GeoPoint where) {
        rides.presence(driver.token, driver.client, true, where);
        assertEquals("finished", rides.driverAction(driver.token, driver.client, ride, "finish", null).state());
    }
    private PersistentRideService.ArrivalView answer(Login who, UUID ride, boolean arrived) {
        return rides.answerArrival(who.token, who.client, ride, arrived);
    }
    private String answered(Login who, UUID ride) { return answered(who, ride, true); }
    private String answered(Login who, UUID ride, boolean arrived) {
        try { return answer(who, ride, arrived).state(); } catch (RideException refused) { return refused.code().name(); }
    }
    private List<PersistentRideService.ArrivalView> arrivals(Login who) { return rides.arrivals(who.token, who.client); }
    private static RideException.Code refused(Runnable action) { return assertThrows(RideException.class, action::run).code(); }
    private long held(UUID ride) { return Ledger.balance(jdbc, gate, Ledger.hold("ride", ride.toString())); }
    private int incidentsOf(UUID ride) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND ride_reservation_id=?", Integer.class, gate, ride.toString());
    }
    private int bonuses(UUID ride, String state) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM referral_bonus WHERE gate_hash=? AND ride_id=? AND state=?", Integer.class, gate, ride.toString(), state);
    }
    private Login finance(String phone) {
        Login who = login(phone);
        admin.grant(agent.token, agent.client, adminToken, who.account, AdminFunction.FINANCE, "STAFFING");
        return who;
    }

    // ---- Nord (18 December 2026): a ride in Lille is searched for like one in Yaounde ----

    @Test void aRideInTheNordFindsItsDriverLikeInYaounde() {
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var nordQuotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()), fares,
                "launch-v4", (a, b) -> new BigDecimal("12892"), com.waka.geo.ServedAreas.LAUNCH, clock);
        // As on the server without a Google key: about 25 km/h from the straight line.
        var nordRides = new PersistentRideService(sessions, jdbc, applications, nordQuotes, fares,
                (from, to) -> (int) Math.ceil(com.waka.geo.CircleServiceArea.metres(from, to) / 6.94),
                new ProfileCrypto(keys[11], keys[12], "cle-1", new SecureRandom()), clock);
        nordRides.useAlerts(new DriverAlerts(sessions, jdbc, manager, applications, notifications, keys[22], Runnable::run, Runnable::run));
        nordRides.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ofSeconds(30));
        GeoPoint lille = new GeoPoint(new BigDecimal("50.6365"), new BigDecimal("3.0635"));
        GeoPoint roubaix = new GeoPoint(new BigDecimal("50.6942"), new BigDecimal("3.1746"));
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        nordRides.presence(paul.token, paul.client, true, lille);
        var quote = nordQuotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, lille, roubaix);
        var search = nordRides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId());
        assertEquals("searching", search.state());
        assertTrue(search.proposalPending(), "Paul, online in Lille, is asked");
        var proposal = nordRides.proposals(paul.token, paul.client).getFirst();
        assertNotNull(nordRides.respond(paul.token, paul.client, proposal.proposalId(), true).reservationId());
    }

    // ---- Rides ----

    private static PersistentRideService.Closed closed(int reminded, int finished, int refunded) {
        return new PersistentRideService.Closed(reminded, finished, refunded, 0, List.of());
    }
    private UUID accepted(Login rider, Login driver) { return accepted(rider, driver, Mode.SHARED); }
    private UUID accepted(Login rider, Login driver, Mode mode) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), mode, 1, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        return rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
    }
    private UUID paid(Login rider, Login driver) { return paid(rider, driver, Mode.SHARED); }
    private UUID paid(Login rider, Login driver, Mode mode) {
        UUID id = accepted(rider, driver, mode);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        return id;
    }
    private UUID boarded(Login rider, Login driver) { return boarded(rider, driver, Mode.SHARED); }
    private UUID boarded(Login rider, Login driver, Mode mode) {
        UUID id = paid(rider, driver, mode);
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
    private long version(UUID incident) {
        return jdbc.queryForObject("SELECT version FROM incident WHERE gate_hash=? AND id=?", Long.class, gate, incident.toString());
    }
    private String state(UUID ride) {
        return jdbc.queryForObject("SELECT state FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString());
    }
    private int number(String column, UUID ride) {
        return jdbc.queryForObject("SELECT " + column + " FROM ride_reservation WHERE gate_hash=? AND id=?", Integer.class, gate, ride.toString());
    }
    private Instant instant(String column, UUID ride) {
        return jdbc.queryForObject("SELECT " + column + " FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    private Instant boardedAt(UUID ride) { return instant("boarded_at", ride); }
    /** Who received what when the ride's money left its hold. */
    private List<String> release(UUID ride) {
        return jdbc.query("SELECT credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no",
                (rs, n) -> rs.getString(1) + "=" + rs.getLong(2), gate, "release:" + Ledger.hold("ride", ride.toString()));
    }
    private long credit(Login who) { return Ledger.balance(jdbc, gate, Ledger.account(who.account.toString())); }

    // ---- Phones ----

    private void phones(Login... people) {
        for (Login who : people) notifications.registerDevice(who.token, who.client, device(who), "android");
    }
    private static String device(Login who) { return "dP4nT2aB_UwC:APA91bH-telephone-" + who.account; }
    private List<String> told(Login who) {
        return pushes.stream().filter(p -> p.phone().equals(device(who))).map(p -> p.kind() + " | " + p.title() + " | " + p.body()).toList();
    }

    // ---- Money ----

    /** A launch offer on the first ride of every client, paid by Ouimoon (K43), as the administration would create it. */
    private void firstRideOffer(int percent) {
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,"
                + "budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'first_rides',NULL,'Première course offerte',"
                + "'percent',?,50000,1,NULL,100000,0,?,?,'active',?,?,?)", gate, UUID.randomUUID().toString(), percent, now.minusHours(1),
                now.plusDays(30), UUID.randomUUID().toString(), now, now);
    }
    private long earnings(Login who) { return Ledger.balance(jdbc, gate, Ledger.earnings(who.account.toString())); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }
    private void assertNoMoneyInHolds() {
        assertEquals(0L, jdbc.queryForObject("SELECT COALESCE(SUM(CASE WHEN credit_account LIKE 'hold:%' THEN amount_xaf "
                + "WHEN debit_account LIKE 'hold:%' THEN -amount_xaf ELSE 0 END),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate),
                "no money left in a hold");
    }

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
        if (agent == null) {
            agent = login(AGENT);
            admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.ASSISTANCE, AdminFunction.HABILITATIONS));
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
