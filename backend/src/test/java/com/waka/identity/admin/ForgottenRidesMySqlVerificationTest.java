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
 * Founder, 15 December 2026 (« Oui, corrige », then « Rappel, puis fin à 2 h » and « Rembourser à 2 h »), on the real MySQL:
 * a ride its driver forgets to end is ended by the server, its money never kept for ever; and what one of the two does,
 * the other is told. At 4.5 km the place costs 320 F (launch-v3), 279 F for the driver.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ForgottenRidesMySqlVerificationTest {
    /** 4 500 m at 25 km/h, rounded up: the trip's expected length. */
    private static final long TRIP_SECONDS = 649;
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
    private NotificationService notifications;
    private PersistentVoyageService voyages;
    private com.waka.mobility.incident.PersistentIncidentService incidents;
    private DataSourceTransactionManager manager;
    private final FakeProvider provider = new FakeProvider();
    /** What reached each phone: « kind | title | text ». */
    private record Push(String phone, String kind, String title, String body) { }
    private final List<Push> pushes = new CopyOnWriteArrayList<>();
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
        keys = new byte[24][32];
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
                return Result.SENT;
            }
        };
        notifications = new NotificationService(sessions, jdbc, new ProfileCrypto(keys[19], keys[20], "cle-1", random), keys[21], push, null,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com"));
        // Wired as in the server (LocalAppAssembly), but sent at once.
        var alerts = new DriverAlerts(sessions, jdbc, manager, applications, notifications, keys[22], Runnable::run, Runnable::run);
        rides.useAlerts(alerts);
        voyages.useAlerts(alerts);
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

    @Test void aRideItsDriverForgetsIsRemindedOnceThenFinishedAfterTwoHoursAndPaidOnceItsClientAnswers() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = boarded(aminata, paul);
        pushes.clear();
        Instant end = boardedAt(ride).plusSeconds(TRIP_SECONDS);

        assertEquals(closed(0, 0, 0), rides.closeForgotten(end.plus(Duration.ofMinutes(15)).minusSeconds(1)), "a second too early");
        assertEquals(closed(1, 0, 0), rides.closeForgotten(end.plus(Duration.ofMinutes(15))));
        assertEquals(List.of("ride_end | Course terminée ? | Touche « Terminer la course » : tes 279 F sont versés dès que ton client confirme son arrivée."), told(paul));
        assertEquals(List.of(), told(aminata));
        assertEquals(closed(0, 0, 0), rides.closeForgotten(end.plus(Duration.ofMinutes(16))), "reminded once");
        assertEquals(closed(0, 0, 0), rides.closeForgotten(end.plus(Duration.ofHours(2)).minusSeconds(1)));
        assertEquals("boarded", state(ride));
        assertEquals(0, earnings(paul), "nothing is paid before the two hours");

        pushes.clear();
        Instant at = end.plus(Duration.ofHours(2));
        assertEquals(closed(0, 1, 0), rides.closeForgotten(at));
        assertEquals("finished", state(ride));
        assertEquals(1, number("closed_by_system", ride));
        assertEquals(at, instant("ended_at", ride));
        assertEquals(at.plus(Duration.ofHours(4)), instant("dispute_until", ride), "the client's four hours start when it is closed, not before");
        assertEquals(0, earnings(paul), "founder, 29 December 2026: never without the client");
        String until = at.plus(Duration.ofMinutes(60)).atZone(java.time.ZoneId.of("Africa/Douala")).format(java.time.format.DateTimeFormatter.ofPattern("H' h 'mm"));
        assertEquals(List.of("arrival_question | Es-tu bien arrivé ? | Ton chauffeur n’avait pas fermé la course, Ouimoon l’a fait. Réponds oui ou non dans "
                + "Ouimoon : sans réponse, il est payé à " + until + "."), told(aminata));
        assertEquals(List.of("ride_closed | Ta course est terminée | Tu ne l’avais pas fermée, Ouimoon l’a fait. Tes 279 F sont versés dès que ton client "
                + "confirme son arrivée, à " + until + " au plus tard, sauf s’il répond non."), told(paul));
        pushes.clear();
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        assertEquals(279, earnings(paul));
        assertEquals(9_680, credit(aminata));
        assertEquals(41, Ledger.balance(jdbc, gate, Ledger.REVENUE));
        assertNoMoneyInHolds();

        // Neither the next round nor a late « Terminer » pays a second time.
        assertEquals(closed(0, 0, 0), rides.closeForgotten(at.plus(Duration.ofDays(3))));
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, ride, "finish", null).state());
        assertEquals(279, earnings(paul));
        assertEquals(9_680, credit(aminata));
        assertEquals(1, told(paul).size(), "told once");
        // The driver is free again: he receives the next ride.
        assertNotNull(accepted(aminata, paul));
    }

    /** Founder, 15 December 2026 (« oui mais apres 5min »): counted from the payment itself, once, only while the code is missing. */
    @Test void theDriverIsRemindedOfTheCodeOnceFiveMinutesAfterThePayment() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        phones(paul, samuel, aminata, sandrine);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        boarded(sandrine, samuel);
        rides.presence(samuel.token, samuel.client, false, CENTRE);
        UUID ride = accepted(aminata, paul);
        pushes.clear();
        assertEquals(closed(0, 0, 0), rides.closeForgotten(clock.instant().plus(Duration.ofMinutes(5))), "not paid: nothing to remind");
        clock.advance(60);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        Instant paid = clock.instant();
        pushes.clear();

        assertEquals(closed(0, 0, 0), rides.closeForgotten(paid.plus(Duration.ofMinutes(5)).minusSeconds(1)), "a second too early");
        assertEquals(closed(1, 0, 0), rides.closeForgotten(paid.plus(Duration.ofMinutes(5))));
        assertEquals(List.of("ride_reminder | N’oublie pas le code du client | Entre-le dès qu’il monte : sans lui, tu ne reçois pas tes 279 F."), told(paul));
        assertEquals(closed(0, 0, 0), rides.closeForgotten(paid.plus(Duration.ofMinutes(6))), "reminded once");
        assertEquals(List.of(), told(samuel), "his client's code is entered");
        assertEquals(List.of(), told(aminata));
        assertEquals(1, told(paul).size());
        // He still enters it: the ride goes on as usual.
        rides.driverAction(paul.token, paul.client, ride, "board", rides.ride(aminata.token, aminata.client, ride).boardingCode());
        rides.presence(paul.token, paul.client, true, THERE);
        assertEquals("finished", rides.driverAction(paul.token, paul.client, ride, "finish", null).state());
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        assertEquals(279, earnings(paul));
    }

    @Test void aForgottenRideIsSplitExactlyAsOneTheDriverEnds() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ended = boarded(aminata, paul);
        rides.presence(paul.token, paul.client, true, THERE);
        rides.driverAction(paul.token, paul.client, ended, "finish", null);
        rides.answerArrival(aminata.token, aminata.client, ended, true);
        UUID forgotten = boarded(aminata, paul);
        assertEquals(closed(0, 1, 0), rides.closeForgotten(boardedAt(forgotten).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2))));
        rides.answerArrival(aminata.token, aminata.client, forgotten, true);
        assertEquals(release(ended), release(forgotten));
        assertEquals(0, number("closed_by_system", ended));
        assertEquals(2 * 279, earnings(paul));
    }

    @Test void aPaidRideNobodyBoardedIsRefundedInFullAfterTwoHours() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21)), clarisse = login(phone(22));
        phones(paul, aminata);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID never = paid(aminata, paul);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID arrived = paid(sandrine, samuel);
        rides.driverAction(samuel.token, samuel.client, arrived, "arrive", null);
        pushes.clear();
        Instant first = instant("hold_expires_at", never).plus(Duration.ofHours(2)), last = instant("hold_expires_at", arrived).plus(Duration.ofHours(2));

        assertEquals(closed(2, 0, 0), rides.closeForgotten(first.minusSeconds(1)), "both drivers reminded of the code, nothing else");
        assertEquals(9_680, credit(aminata));
        pushes.clear();
        assertEquals(closed(0, 0, 2), rides.closeForgotten(last));
        for (UUID ride : List.of(never, arrived)) {
            assertEquals("cancelled_by_driver", state(ride));
            assertEquals(1, number("closed_by_system", ride));
            assertEquals(last, instant("ended_at", ride));
        }
        assertEquals(10_000, credit(aminata), "everything back");
        assertEquals(10_000, credit(sandrine));
        assertEquals(0, earnings(paul) + earnings(samuel), "the driver gets nothing");
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.REVENUE), "nor Ouimoon");
        assertNoMoneyInHolds();
        assertEquals(List.of("ride_closed | Course annulée | Ta montée n’a pas été confirmée. Tu récupères 320 F dans ton crédit Ouimoon."), told(aminata));
        assertEquals(List.of("ride_closed | Course annulée | Le code du client n’a pas été entré : il récupère son argent."), told(paul));
        assertEquals(closed(0, 0, 0), rides.closeForgotten(last.plus(Duration.ofDays(3))));
        assertEquals(10_000, credit(aminata), "refunded once");

        // A ride never paid is none of its business: no money, no alert, whatever the date.
        pushes.clear();
        rides.presence(samuel.token, samuel.client, false, CENTRE);
        UUID unpaid = accepted(clarisse, paul);
        assertEquals(closed(0, 0, 0), rides.closeForgotten(last.plus(Duration.ofDays(3))));
        assertEquals("awaiting_payment", state(unpaid));
        assertEquals(0, credit(clarisse));
    }

    @Test void theRefundIsWhatTheClientPaidAndTheLaunchOfferReturnsToOuimoon() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        firstRideOffer(50);
        UUID ride = paid(aminata, paul);
        assertEquals(160, number("discount_xaf", ride));
        assertEquals(9_840, credit(aminata));
        pushes.clear();
        assertEquals(closed(0, 0, 1), rides.closeForgotten(instant("hold_expires_at", ride).plus(Duration.ofHours(2))));
        assertEquals(10_000, credit(aminata), "what he paid, not the price before the offer");
        assertTrue(told(aminata).getFirst().contains("Tu récupères 160 F"), told(aminata).toString());
        assertEquals(0, jdbc.queryForObject("SELECT spent_xaf FROM promotion WHERE gate_hash=?", Integer.class, gate), "the offer is not spent");
        assertNoMoneyInHolds();
    }

    /** The driver touches « Terminer », or the client « Annuler », at the very moment of the round: one of them decides, once. */
    @Test void aTouchAtTheSameMomentNeverMovesTheMoneyTwice() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        var pool = Executors.newFixedThreadPool(2);
        try {
            for (int i = 1; i <= 4; i++) {
                UUID ride = boarded(aminata, paul);
                Instant at = boardedAt(ride).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));
                rides.presence(paul.token, paul.client, true, THERE);
                var ready = new CountDownLatch(1);
                var round = pool.submit(() -> { ready.await(); return rides.closeForgotten(at); });
                var touch = pool.submit(() -> { ready.await(); return rides.driverAction(paul.token, paul.client, ride, "finish", null).state(); });
                ready.countDown();
                assertEquals("finished", touch.get(30, TimeUnit.SECONDS));
                var ended = round.get(30, TimeUnit.SECONDS);
                assertEquals(0, ended.busy() + ended.refunded() + ended.blocked().size());
                assertEquals(number("closed_by_system", ride), ended.finished());
                // Ended by its driver or by Ouimoon first, it waits for the client's answer.
                assertEquals(279L * (i - 1), earnings(paul));
                rides.answerArrival(aminata.token, aminata.client, ride, true);
                assertEquals(279L * i, earnings(paul));
                assertEquals(10_000 - 320L * i, credit(aminata));
            }
            long before = credit(aminata);
            for (int i = 1; i <= 4; i++) {
                UUID ride = paid(aminata, paul);
                Instant at = instant("hold_expires_at", ride).plus(Duration.ofHours(2));
                var ready = new CountDownLatch(1);
                var round = pool.submit(() -> { ready.await(); return rides.closeForgotten(at); });
                var touch = pool.submit(() -> { ready.await(); return rides.cancelByClient(aminata.token, aminata.client, ride).state(); });
                ready.countDown();
                assertTrue(Set.of("cancelled_by_client", "cancelled_by_driver").contains(touch.get(30, TimeUnit.SECONDS)));
                var ended = round.get(30, TimeUnit.SECONDS);
                assertEquals(0, ended.busy() + ended.finished() + ended.blocked().size());
                assertEquals(number("closed_by_system", ride), ended.refunded());
                assertEquals(before, credit(aminata), "refunded once");
            }
            assertEquals(4 * 279L, earnings(paul));
            assertNoMoneyInHolds();
        } finally { pool.shutdownNow(); }
    }

    /** A ride held by something else is left for the next minute; the others are ended all the same. */
    @Test void aRideThatFailsStopsNoOther() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID held = boarded(aminata, paul);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID free = boarded(sandrine, samuel);
        Instant at = boardedAt(free).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));
        try (var other = jdbc.getDataSource().getConnection()) {
            other.setAutoCommit(false);
            try (var lock = other.prepareStatement("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR UPDATE")) {
                lock.setString(1, gate); lock.setString(2, held.toString());
                lock.executeQuery();
                assertEquals(new PersistentRideService.Closed(0, 1, 0, 1, List.of()), rides.closeForgotten(at));
            }
            other.rollback();
        }
        assertEquals("boarded", state(held));
        assertEquals("finished", state(free));
        assertEquals(closed(0, 1, 0), rides.closeForgotten(at.plusSeconds(60)), "ended at the next round");
        rides.answerArrival(sandrine.token, sandrine.client, free, true);
        assertEquals(279, earnings(samuel));
        assertEquals(0, earnings(paul));
        rides.answerArrival(aminata.token, aminata.client, held, true);
        assertEquals(279, earnings(paul));
        assertNoMoneyInHolds();
    }

    /** Two servers, or a round still running when the next one starts: the ride is ended, paid and told once. */
    @Test void twoRoundsAtTheSameMomentEndARideOnce() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        var pool = Executors.newFixedThreadPool(2);
        try {
            for (int i = 1; i <= 4; i++) {
                UUID ride = boarded(aminata, paul);
                pushes.clear();
                Instant at = boardedAt(ride).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));
                var ready = new CountDownLatch(1);
                var one = pool.submit(() -> { ready.await(); return rides.closeForgotten(at); });
                var two = pool.submit(() -> { ready.await(); return rides.closeForgotten(at); });
                ready.countDown();
                assertEquals(1, one.get(30, TimeUnit.SECONDS).finished() + two.get(30, TimeUnit.SECONDS).finished());
                assertEquals(320, Ledger.balance(jdbc, gate, Ledger.hold("ride", ride.toString())), "it waits for its client");
                assertEquals(1, told(aminata).size(), "told once");
                assertEquals(1, told(paul).stream().filter(p -> p.startsWith("ride_closed")).count());
                rides.answerArrival(aminata.token, aminata.client, ride, true);
                assertEquals(279L * i, earnings(paul));
            }
            assertNoMoneyInHolds();
        } finally { pool.shutdownNow(); }
    }

    /** A ride the server cannot settle moves no money, is named with its reason once an hour, and never delays the others. */
    @Test void aRideThatCannotBeSettledIsNamedOnceAnHourAndDelaysNoOther() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        phones(paul, aminata);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID broken = paid(aminata, paul);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID sound = boarded(sandrine, samuel);
        // The recorded price is no longer what the client paid: the refund refuses it.
        jdbc.update("UPDATE ride_reservation SET commission_xaf=commission_xaf+1,price_xaf=price_xaf+1 WHERE gate_hash=? AND id=?", gate, broken.toString());
        assertEquals(closed(2, 0, 0), rides.closeForgotten(boardedAt(sound).plusSeconds(TRIP_SECONDS).plus(Duration.ofMinutes(15))), "both reminded");
        pushes.clear();
        Instant at = boardedAt(sound).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));
        var named = List.of(new PersistentRideService.Blocked(broken, "LEDGER_RELEASE_MISMATCH"));

        assertEquals(new PersistentRideService.Closed(0, 1, 0, 0, named), rides.closeForgotten(at));
        assertEquals("confirmed", state(broken), "nothing half done");
        assertEquals(0, number("closed_by_system", broken));
        assertEquals("finished", state(sound));
        assertEquals(0, earnings(paul));
        assertEquals(List.of(), told(paul));
        assertEquals(List.of(), told(aminata));
        assertEquals(closed(0, 0, 0), rides.closeForgotten(at.plus(Duration.ofMinutes(1))), "not said every minute");
        assertEquals(new PersistentRideService.Closed(0, 0, 0, 0, named), rides.closeForgotten(at.plus(Duration.ofHours(1))));

        jdbc.update("UPDATE ride_reservation SET commission_xaf=commission_xaf-1,price_xaf=price_xaf-1 WHERE gate_hash=? AND id=?", gate, broken.toString());
        assertEquals(closed(0, 0, 1), rides.closeForgotten(at.plus(Duration.ofHours(2))), "repaired: ended at its next turn");
        assertEquals(10_000, credit(aminata));
        assertEquals(0, earnings(paul));
        rides.answerArrival(sandrine.token, sandrine.client, sound, true);
        assertNoMoneyInHolds();
    }

    /** One of the two told the assistance something: the money waits for its answer, then leaves as usual. */
    @Test void aReportHoldsTheMoneyUntilTheAssistanceAnswers() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        phones(paul, aminata);
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID carried = boarded(aminata, paul);
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID never = paid(sandrine, samuel);
        UUID safety = incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", carried, "safety", "Le chauffeur roule trop vite.", null).incidentId();
        UUID delay = incidents.report(samuel.token, samuel.client, UUID.randomUUID(), "ride", never, "delay", "Le client est monté sans donner son code.", null).incidentId();
        pushes.clear();
        Instant at = instant("hold_expires_at", never).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));

        assertEquals(closed(2, 0, 0), rides.closeForgotten(at.plus(Duration.ofDays(1))), "only the two reminders leave");
        assertEquals("boarded", state(carried));
        assertEquals("confirmed", state(never));
        assertEquals(0, earnings(paul));
        assertEquals(9_680, credit(sandrine));

        for (UUID incident : List.of(safety, delay)) {
            incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), incident, version(incident), "driver_warning", "REVIEWED", null);
        }
        assertEquals(closed(0, 1, 1), rides.closeForgotten(at.plus(Duration.ofDays(1)).plusSeconds(60)));
        assertEquals(0, earnings(paul), "ended, and its client is asked");
        assertEquals(10_000, credit(sandrine));

        // Whoever was carried may still dispute the payment, within the four hours that start at the closing.
        clock.set(instant("ended_at", carried).plus(Duration.ofHours(3)));
        Login again = login(phone(20));
        assertEquals("payment", incidents.report(again.token, again.client, UUID.randomUUID(), "ride", carried, "payment",
                "Le chauffeur ne m'a pas conduite jusqu'à l'arrivée prévue.", true).category());
        assertEquals(0, rides.settleArrivals(instant("dispute_until", carried).plusSeconds(1)).paid(), "disputed: the assistance decides");
        assertEquals(320, Ledger.balance(jdbc, gate, Ledger.hold("ride", carried.toString())));
    }

    /** Second reading of 22 December 2026: « Urgence » touched again after each answer kept the ride, and its money, open for ever. */
    @Test void anEmergencyHoldsTheRideUntilItsFirstAnswerOnly() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID carried = boarded(aminata, paul);
        var emergency = new com.waka.mobility.incident.EmergencyAlerts(sessions, incidents, jdbc,
                new ProfileCrypto(keys[17], keys[18], "cle-1", new java.security.SecureRandom()), clock);
        UUID alert = emergency.alert(paul.token, paul.client, UUID.randomUUID(), "ride", carried, null, null).alertId();
        Instant at = boardedAt(carried).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2));
        assertEquals(0, rides.closeForgotten(at).finished(), "nobody answered yet");
        assertEquals("boarded", state(carried));
        incidents.decide(agent.token, agent.client, adminToken, UUID.randomUUID(), alert, version(alert), "no_action", "DRIVER_REACHED", null);
        emergency.alert(paul.token, paul.client, UUID.randomUUID(), "ride", carried, null, null);
        assertEquals(1, rides.closeForgotten(at.plusSeconds(60)).finished(), "answered once: it rings again, and holds nothing");
        rides.answerArrival(aminata.token, aminata.client, carried, true);
        assertEquals(279, earnings(paul));
        assertNoMoneyInHolds();
    }

    /** The whole car, and a ride partly paid by Ouimoon: the same split as a ride its driver ends. */
    @Test void theWholeCarAndTheLaunchOfferAreSplitAsUsual() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ended = boarded(aminata, paul, Mode.VIP);
        rides.presence(paul.token, paul.client, true, THERE);
        rides.driverAction(paul.token, paul.client, ended, "finish", null);
        rides.answerArrival(aminata.token, aminata.client, ended, true);
        long share = earnings(paul);
        UUID forgotten = boarded(aminata, paul, Mode.VIP);
        assertEquals(closed(0, 1, 0), rides.closeForgotten(boardedAt(forgotten).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2))));
        rides.answerArrival(aminata.token, aminata.client, forgotten, true);
        assertEquals(release(ended), release(forgotten));
        assertEquals(2 * share, earnings(paul));
        assertEquals(10_000 - 2 * 800, credit(aminata));

        Login sandrine = login(phone(21));
        fund(sandrine, 10_000);
        firstRideOffer(50);
        UUID offered = boarded(sandrine, paul);
        assertEquals(160, number("discount_xaf", offered));
        assertEquals(closed(0, 1, 0), rides.closeForgotten(boardedAt(offered).plusSeconds(TRIP_SECONDS).plus(Duration.ofHours(2))));
        rides.answerArrival(sandrine.token, sandrine.client, offered, true);
        assertEquals(2 * share + 279, earnings(paul), "the driver is paid on the full price");
        assertEquals(9_840, credit(sandrine));
        assertNoMoneyInHolds();
    }

    // ---- What one does, the other is told ----

    @Test void theDriverLearnsThatHisClientPaidAndTheClientThatHisDriverCancels() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);

        // From the Ouimoon credit: told once, and the same request sent again tells nothing more.
        UUID ride = accepted(aminata, paul);
        pushes.clear();
        UUID key = UUID.randomUUID();
        for (int i = 0; i < 2; i++) assertTrue(pay.pay(aminata.token, aminata.client, key, "ride", ride, "credit", null, null).applied());
        assertEquals(List.of("ride_paid | Ton client a payé | Va le chercher. Tes 279 F te seront versés quand il confirme son arrivée."), told(paul));
        assertEquals(List.of(), told(aminata));

        // The driver cancels, twice: the client is told once, with what he gets back.
        pushes.clear();
        for (int i = 0; i < 2; i++) rides.driverAction(paul.token, paul.client, ride, "cancel", null);
        assertEquals(List.of("ride_cancelled | Ton chauffeur a annulé | Tu récupères 320 F dans ton crédit Ouimoon. Tu peux commander une autre course."),
                told(aminata));
        assertEquals(List.of(), told(paul));
        assertEquals(10_000, credit(aminata));

        // Cancelled before the server knows of a payment: one still on its way goes to the credit.
        UUID unpaid = accepted(aminata, paul);
        pushes.clear();
        rides.driverAction(paul.token, paul.client, unpaid, "cancel", null);
        assertEquals(List.of("ride_cancelled | Ton chauffeur a annulé | Si tu viens de payer, l’argent ira dans ton crédit Ouimoon. Tu peux commander une autre course."), told(aminata));

        // The client cancels: the driver is told once.
        UUID changed = paid(aminata, paul);
        pushes.clear();
        for (int i = 0; i < 2; i++) rides.cancelByClient(aminata.token, aminata.client, changed);
        assertEquals(List.of("ride_cancelled | Ton client a annulé | Cette course est terminée. Tu peux en recevoir d’autres."), told(paul));
        assertEquals(List.of(), told(aminata));

        // Nobody at the meeting point after five minutes: the client is told, and refunded.
        UUID waited = paid(aminata, paul);
        rides.driverAction(paul.token, paul.client, waited, "arrive", null);
        clock.advance(301);
        pushes.clear();
        for (int i = 0; i < 2; i++) rides.driverAction(paul.token, paul.client, waited, "client_absent", null);
        assertEquals(List.of("ride_cancelled | Ton chauffeur ne t’a pas trouvé | La course est annulée. Tu récupères 320 F dans ton crédit Ouimoon."),
                told(aminata));
        assertEquals(10_000, credit(aminata));
    }

    /** Orange Money or MTN: the driver is told when the operator confirms, once, and never for a payment that failed. */
    @Test void aMobilePaymentTellsTheDriverOnlyOnceConfirmed() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        UUID ride = accepted(aminata, paul);
        pushes.clear();
        var failed = pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "cm.mtn", phone(20), null);
        provider.statuses.put("fk-" + failed.paymentId(), new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.FAILED, null, null));
        pay.refreshPayment(failed.paymentId().toString());
        var payment = pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "cm.mtn", phone(20), null);
        assertEquals(List.of(), told(paul), "nothing is paid yet");
        provider.statuses.put("fk-" + payment.paymentId(), new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED,
                (long) payment.chargedXaf(), "XAF"));
        for (int i = 0; i < 3; i++) pay.refreshPayment(payment.paymentId().toString());
        assertEquals("confirmed", state(ride));
        assertEquals(List.of("ride_paid | Ton client a payé | Va le chercher. Tes 279 F te seront versés quand il confirme son arrivée."), told(paul), "once, however often it is checked");
    }

    @Test void aVoyageTellsItsDriverOfEachPaidBookingAndItsPassengersOfItsCancellation() {
        Login herve = driver(phone(10), "CE 505-JK");
        Login quentin = login(phone(20)), sandrine = login(phone(21)), clarisse = login(phone(22));
        phones(herve, quentin, sandrine, clarisse);
        fund(quentin, 20_000);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var voyage = voyages.publish(herve.token, herve.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                4, Map.of("0-1", 6000));
        pushes.clear();
        for (int seats : new int[] { 1, 2 }) {
            var booking = voyages.reserve(quentin.token, quentin.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, seats);
            assertTrue(pay.pay(quentin.token, quentin.client, UUID.randomUUID(), "voyage", booking.reservationId(), "credit", null, null).applied());
        }
        assertEquals(List.of("voyage_paid | Une place payée sur ton voyage | Vois tes passagers dans Voyages.",
                "voyage_paid | 2 places payées sur ton voyage | Vois tes passagers dans Voyages."), told(herve));
        voyages.reserve(sandrine.token, sandrine.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);   // reserved, not paid
        pushes.clear();
        for (int i = 0; i < 2; i++) voyages.cancel(herve.token, herve.client, voyage.voyageId(), "DRIVER_CANCELLED");
        assertEquals(List.of("voyage_cancelled | Ton voyage est annulé | Le chauffeur l’a annulé. Tu récupères 18 000 F dans ton crédit Ouimoon."),
                told(quentin), "two bookings, one alert, everything he gets back");
        assertEquals(List.of("voyage_cancelled | Ton voyage est annulé | Le chauffeur l’a annulé. Si tu viens de payer, l’argent ira dans ton crédit Ouimoon."), told(sandrine));
        assertEquals(List.of(), told(clarisse), "someone without a booking is told nothing");
        assertEquals(List.of(), told(herve));
        assertEquals(20_000, credit(quentin));
        assertNoMoneyInHolds();
    }

    // ---- The search, while the client's phone is locked (audit of 21 December 2026, first blocker) ----

    /** « Oui, corrige les blocages »: the first driver refuses, nobody looks at the client's screen, the next one is asked. */
    @Test void theSearchGoesOnWhileTheClientsPhoneIsLockedAndTheClientIsToldOfTheDriver() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD"), aminata = login(phone(20));
        phones(paul, samuel, aminata);
        fund(aminata, 10_000);
        for (Login each : List.of(paul, samuel)) rides.presence(each.token, each.client, true, CENTRE);
        UUID search = searching(aminata);
        Login first = asked(paul, samuel), second = first == paul ? samuel : paul;
        rides.respond(first.token, first.client, rides.proposals(first.token, first.client).getFirst().proposalId(), false);
        assertEquals(List.of(), rides.proposals(second.token, second.client), "her phone is locked: nothing was read since");
        pushes.clear();

        assertEquals(0, goOn(), "a phone that has just read its search goes on by itself");
        clock.advance(9);
        assertEquals(1, goOn());
        assertEquals(1, rides.proposals(second.token, second.client).size());
        assertEquals(List.of(), rides.proposals(first.token, first.client), "he has just refused her");
        assertTrue(told(second).getFirst().startsWith("ride_proposal | "), told(second).toString());
        assertEquals(List.of(), told(aminata), "nobody has accepted yet");
        clock.advance(9);
        assertEquals(1, goOn());
        assertEquals(1, proposals(search, "sent"), "one driver at a time, however many rounds");

        UUID proposal = rides.proposals(second.token, second.client).getFirst().proposalId();
        pushes.clear();
        UUID ride = rides.respond(second.token, second.client, proposal, true).reservationId();
        assertEquals(List.of("driver_found | Chauffeur trouvé | Paie dans les 3 minutes pour garder ta course."), told(aminata));
        assertEquals(ride, rides.respond(second.token, second.client, proposal, true).reservationId(), "his phone sends it twice");
        assertEquals(1, told(aminata).size(), "told once");
        clock.advance(30);
        assertEquals(0, goOn(), "found: there is nothing left to look for");
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        assertEquals("confirmed", state(ride));
    }

    /** The maps are asked, and the driver alerted, no more often than when the client watches the screen. */
    @Test void aPhoneThatReadsItsSearchLeavesNothingForTheServer() {
        Login aminata = login(phone(20));
        UUID search = searching(aminata);
        for (int i = 0; i < 5; i++) {
            clock.advance(4);
            assertEquals("searching", rides.readSearch(aminata.token, aminata.client, search).state());
            assertEquals(0, goOn());
        }
        clock.advance(8);
        assertEquals(1, goOn(), "it stopped reading");
        assertEquals(0, goOn(), "nor twice in a row by the server itself");
    }

    /** Two servers, a slow round, or the client's phone waking up at that very moment: one driver is asked. */
    @Test void theServerAndThePhoneAtTheSameMomentAskOneDriver() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD"), aminata = login(phone(20));
        var pool = Executors.newFixedThreadPool(3);
        try {
            for (int i = 1; i <= 4; i++) {
                for (Login each : List.of(paul, samuel)) rides.presence(each.token, each.client, false, CENTRE);
                UUID search = searching(aminata);
                assertEquals(0, proposals(search, "sent"));
                for (Login each : List.of(paul, samuel)) rides.presence(each.token, each.client, true, CENTRE);
                clock.advance(9);
                var ready = new CountDownLatch(1);
                var one = pool.submit(() -> { ready.await(); return goOn(); });
                var two = pool.submit(() -> { ready.await(); return goOn(); });
                var phone = pool.submit(() -> { ready.await(); return rides.readSearch(aminata.token, aminata.client, search).state(); });
                ready.countDown();
                one.get(30, TimeUnit.SECONDS); two.get(30, TimeUnit.SECONDS);
                assertEquals("searching", phone.get(30, TimeUnit.SECONDS));
                assertEquals(1, proposals(search, "sent"));
                assertEquals("cancelled", rides.cancelSearch(aminata.token, aminata.client, search).state());
                clock.advance(61);
            }
        } finally { pool.shutdownNow(); }
    }

    /** Signed out, or suspended: no driver is sent to somebody who can no longer pay nor be told. */
    @Test void aClientWhoIsGoneIsNoLongerLookedFor() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        searching(aminata);
        searching(sandrine);
        rides.presence(paul.token, paul.client, true, CENTRE);
        sessions.revoke(aminata.token, aminata.client);
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, sandrine.account.toString());
        clock.advance(9);
        assertEquals(0, goOn());
        assertEquals(List.of(), rides.proposals(paul.token, paul.client));
    }

    /** Two minutes and nobody: the client, whose phone is locked, is told once and without a sound; a screen that shows it is enough. */
    @Test void aSearchThatFoundNobodyIsToldOnceToALockedPhone() {
        Login aminata = login(phone(20)), sandrine = login(phone(21)), clarisse = login(phone(22));
        phones(aminata, sandrine, clarisse);
        searching(aminata);
        UUID watched = searching(sandrine), given = searching(clarisse);
        clock.advance(60);
        goOn();
        rides.cancelSearch(clarisse.token, clarisse.client, given);
        clock.advance(56);
        rides.readSearch(sandrine.token, sandrine.client, watched);
        goOn();
        assertEquals(List.of(), told(aminata));
        clock.advance(5);
        goOn();
        assertEquals(List.of("no_driver | Aucun chauffeur pour l’instant | Personne n’est libre près de toi. Ouvre Ouimoon pour chercher encore."), told(aminata));
        assertEquals(List.of(), told(sandrine), "she sees it on her screen");
        assertEquals(List.of(), told(clarisse), "she stopped it herself");
        clock.advance(5);
        goOn();
        clock.advance(600);
        goOn();
        assertEquals(1, told(aminata).size(), "told once");
    }

    /** One search the maps, or the database, refuse does not stop the others. */
    @Test void aSearchThatFailsStopsNoOther() throws Exception {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20)), sandrine = login(phone(21));
        UUID held = searching(aminata), free = searching(sandrine);
        rides.presence(paul.token, paul.client, true, CENTRE);
        clock.advance(9);
        try (var other = jdbc.getDataSource().getConnection()) {
            other.setAutoCommit(false);
            try (var lock = other.prepareStatement("SELECT id FROM ride_search WHERE gate_hash=? AND id=? FOR UPDATE")) {
                lock.setString(1, gate); lock.setString(2, held.toString());
                lock.executeQuery();
                assertEquals(2, goOn());
            }
            other.rollback();
        }
        assertEquals(0, proposals(held, "sent"));
        assertEquals(1, proposals(free, "sent"));
        assertEquals(1, rides.searchesFailed(), "told in the server's journal");
        assertEquals(0, rides.searchesFailed());
    }

    private int goOn() { return rides.goOnSearching(Runnable::run); }
    private UUID searching(Login rider) {
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        return rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId()).searchId();
    }
    /** The one of the two who is asked now. */
    private Login asked(Login one, Login other) {
        int first = rides.proposals(one.token, one.client).size(), second = rides.proposals(other.token, other.client).size();
        assertEquals(1, first + second, "one driver at a time");
        return first == 1 ? one : other;
    }
    private int proposals(UUID search, String state) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=? AND search_id=? AND state=?", Integer.class, gate, search.toString(), state);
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
            admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.ASSISTANCE));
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
