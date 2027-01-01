package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentService;
import com.waka.finance.PromotionService;
import com.waka.geo.GeoPoint;
import com.waka.geo.MapsUsage;
import com.waka.geo.RoutePathProvider;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.application.MeService;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.RideChatService;
import com.waka.identity.files.VehiclePhotoService;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.ride.RideException;
import com.waka.mobility.road.PersistentRoadReportService;
import com.waka.mobility.road.RoadReportException;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageLiveService;
import com.waka.mobility.voyage.VoyageRoads;
import com.waka.notifications.ScreenSignals;
import com.waka.notifications.ScreenSignals.Part;
import com.zaxxer.hikari.HikariDataSource;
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
import java.util.EnumSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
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
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 15 December 2026 (« ouvre plusieurs caisses du coup, pour gérer plus de monde »), on the real MySQL. Every
 * request used to wait for the one before it, whoever sent it: the session gate. What only reads, and a driver's own
 * position, no longer waits for it; bookings, payments and decisions still do. Each test holds the gate, or a row, from
 * another connection: that is somebody else's request in progress.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ParallelRequestsMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private static final String QUEUE = "SELECT gate_hash FROM identity_session_gate WHERE gate_hash=? FOR UPDATE";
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
    private PersistentRoadReportService roads;
    private PaymentService pay;
    private final ScreenSignals signals = new ScreenSignals();
    private DataSourceTransactionManager manager;
    private String gate, otpGate;
    private byte[] jpeg;
    private LocalDate nextYear;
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
        keys = new byte[15][32];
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
        roads = new PersistentRoadReportService(sessions, jdbc, applications, rides::freshDriverPositionLocked);
        rides.useSignals(signals);
        pay.useSignals(signals);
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
                for (String table : List.of("driver_piece_review", "refund_request", "incident_message", "incident", "voyage_request_match", "voyage_request",
                        "ride_alert_round", "driver_alert_sent", "driver_alert_area", "driver_alert_setting", "push_device", "notification_preference",
                        "road_report_vote", "road_report", "identity_profile_command", "identity_profile", "identity_password_failure", "ledger_entry", "promotion_use", "promotion_claim", "promotion_code_failure", "promotion", "withdrawal", "payment",
                        "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence",
                        "referral_attempt", "referral_link", "referral_code", "voyage_reservation", "voyage_price", "voyage_stop", "voyage",
                        "admission_declaration", "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision",
                        "driver_document", "vehicle_photo", "driver_application_command", "driver_application", "platform_setting_change",
                        "platform_setting", "founder_notice", "maps_usage", "admin_session", "admin_totp", "admin_grant", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account",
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

    // ---- What only reads does not wait ----

    /** The screens a driver and a client refresh every few seconds, while somebody else's request is in progress. */
    @Test void driversAndClientsReadWhileAnotherRequestIsInProgress() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB");
        Login aminata = login(phone(20)), brice = login(phone(21));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        rides.presence(paul.token, paul.client, true, CENTRE);
        roads.report(paul.token, paul.client, "check", CENTRE);
        UUID search = search(brice, 1);
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            assertEquals(1, rides.proposals(paul.token, paul.client).size());
            assertEquals(List.of(ride), rides.driverRides(jean.token, jean.client).stream().map(r -> r.reservationId()).toList());
            assertEquals(ride, rides.activeRide(aminata.token, aminata.client).reservationId());
            assertEquals("awaiting_payment", rides.ride(aminata.token, aminata.client, ride).state());
            assertEquals("driver", rides.ride(jean.token, jean.client, ride).viewerRole());
            assertEquals(List.of(), rides.pastRides(aminata.token, aminata.client));
            var seen = rides.readSearch(brice.token, brice.client, search);
            assertEquals("searching", seen.state());
            assertTrue(seen.proposalPending());
            assertEquals(1, roads.around(jean.token, jean.client, CENTRE).size());
        }
    }

    /** The clients on a driver's way (R15), read every four seconds by half of the drivers. */
    @Test void aDriverSeesTheClientsOnHisWayWhileAnotherRequestIsInProgress() throws Exception {
        Login paul = driver(phone(11), "CE 656-AB");
        Login brice = login(phone(21));
        UUID search = search(brice, 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            assertEquals(List.of(search), rides.nearby(paul.token, paul.client).stream().map(n -> n.searchId()).toList());
        }
    }

    /**
     * Half of the drivers read this every four seconds: the same few questions to the database however many clients are
     * searching. It used to be several more for each client.
     */
    @Test void theClientsOnHisWayCostTheSameHoweverManyTheyAre() throws Exception {
        Login paul = driver(phone(11), "CE 656-AB");
        List<Login> clients = new ArrayList<>();
        for (int i = 0; i < 6; i++) clients.add(login(phone(20 + i)));
        var questions = new java.util.concurrent.atomic.AtomicInteger();
        var counted = new org.springframework.jdbc.datasource.DelegatingDataSource(jdbc.getDataSource()) {
            @Override public java.sql.Connection getConnection() throws java.sql.SQLException {
                var real = super.getConnection();
                return (java.sql.Connection) java.lang.reflect.Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { java.sql.Connection.class },
                        (proxy, method, args) -> {
                            if (method.getName().equals("prepareStatement")) questions.incrementAndGet();
                            try { return method.invoke(real, args); }
                            catch (java.lang.reflect.InvocationTargetException e) { throw e.getCause(); }
                        });
            }
        };
        var counting = service(counted);
        // They search while he is offline: nobody is proposed to him, they are all only on his way.
        search(clients.getFirst(), 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        assertEquals(1, counting.nearby(paul.token, paul.client).size());
        int forOne = questions.getAndSet(0);
        rides.presence(paul.token, paul.client, false, null);
        for (Login one : clients.subList(1, 6)) search(one, 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        assertEquals(6, counting.nearby(paul.token, paul.client).size());
        assertEquals(forOne, questions.get(), "as many questions for six clients as for one");
        // 14 since 19 December 2026: one look at the account, a suspended driver is shown nobody (« Les 4 corrections »).
        assertTrue(forOne <= 14, "asked " + forOne);
    }

    /** The same rules as before for who is shown: nobody already offered to a driver, nobody he refused a moment ago. */
    @Test void aClientOfferedToADriverOrJustRefusedIsNotShownOnTheWay() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB");
        Login aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        UUID search = search(aminata, 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        assertEquals(List.of(), rides.nearby(paul.token, paul.client), "offered to Jean");
        rides.respond(jean.token, jean.client, rides.proposals(jean.token, jean.client).getFirst().proposalId(), false);
        assertEquals(List.of(search), rides.nearby(paul.token, paul.client).stream().map(n -> n.searchId()).toList());
        assertEquals(List.of(), rides.nearby(jean.token, jean.client), "he has just refused her");
        clock.advance(61);
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        assertEquals(List.of(search), rides.nearby(jean.token, jean.client).stream().map(n -> n.searchId()).toList(), "a minute later, again");
    }

    /**
     * Founder, 15 December 2026: the open searches are read once for all the drivers who look around within two seconds.
     * A client who has just found or given up may still be shown that long, but taking him is refused as always; and what
     * is the driver's own (his search, what he refused, where he is, what his car carries) never waits.
     */
    @Test void theOpenSearchesAreReadOnceForAllTheDriversAndTakingChecksAgain() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB"), brice = login(phone(21));
        rides.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ZERO);
        UUID search = search(brice, 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        assertEquals(List.of(search), shown(paul));
        rides.cancelSearch(brice.token, brice.client, search);
        assertEquals(List.of(search), shown(jean), "read once for both");
        assertEquals(RideException.Code.PROPOSAL_EXPIRED,
                assertThrows(RideException.class, () -> rides.take(jean.token, jean.client, search)).code());
        rides.presence(jean.token, jean.client, true, new GeoPoint(new BigDecimal("3.92"), new BigDecimal("11.55")), THERE);
        assertEquals(List.of(), shown(jean), "he is too far now: his own position is always the latest");
        clock.advance(2);
        assertEquals(List.of(), shown(paul));
    }

    /** The same with the drivers online: one who has just left is never offered a client. */
    @Test void aDriverGoneOfflineIsNeverOfferedAClientEvenReadAMomentAgo() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20)), brice = login(phone(21));
        rides.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(5), Duration.ofSeconds(5));
        search(aminata, 1);
        rides.presence(jean.token, jean.client, true, CENTRE);
        clock.advance(5);
        search(brice, 1);
        assertEquals(1, rides.proposals(jean.token, jean.client).size());
        rides.respond(jean.token, jean.client, rides.proposals(jean.token, jean.client).getFirst().proposalId(), false);
        rides.presence(jean.token, jean.client, false, null);
        search(aminata, 1);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal p JOIN ride_search s ON s.gate_hash=p.gate_hash AND s.id=p.search_id "
                + "WHERE p.gate_hash=? AND s.client_account_id=?", Integer.class, gate, aminata.account.toString()));
    }

    /**
     * Each search weighs the drivers around again at each reading, and half of the drivers read who is on their way every
     * four seconds: their rights, seven questions each time, are read once for a few seconds.
     */
    @Test void theRightsOfTheDriversAroundAreReadOnceForAFewSeconds() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB"), brice = login(phone(21)), aminata = login(phone(20));
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(5));
        UUID search = search(brice, 1);
        search(aminata, 1);
        for (Login one : List.of(jean, paul)) rides.presence(one.token, one.client, true, CENTRE, THERE);
        for (int i = 0; i < 3; i++) { counting.nearby(jean.token, jean.client); counting.nearby(paul.token, paul.client); }
        assertEquals(2, asked.stream().filter(sql -> sql.contains("FROM driver_trial")).count(), "once for each of them");
        clock.advance(5);
        asked.clear();
        counting.nearby(jean.token, jean.client);
        assertEquals(1, asked.stream().filter(sql -> sql.contains("FROM driver_trial")).count(), "then again");
        assertEquals("searching", rides.readSearch(brice.token, brice.client, search).state());
    }

    /** Weighing the drivers around a client asks the same few questions however many they are. */
    @Test void aSearchAsksAsMuchForFourDriversAsForOne() {
        Login aminata = login(phone(20));
        List<Login> drivers = new ArrayList<>();
        for (int i = 0; i < 4; i++) drivers.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        UUID search = search(aminata, 1);
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        // Too far to be proposed (more than ten minutes by road) is not the question here: each one is busy with a ride already.
        int[] questions = new int[2];
        for (int round = 0; round < 2; round++) {
            for (Login one : round == 0 ? drivers.subList(0, 1) : drivers) {
                counting.presence(one.token, one.client, true, CENTRE);
                if (count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND driver_account_id='" + one.account + "'") == 0) busy(one, login(phone(40 + drivers.indexOf(one))));
            }
            asked.clear();
            assertFalse(counting.readSearch(aminata.token, aminata.client, search).proposalPending());
            questions[round] = asked.size();
        }
        assertEquals(questions[0], questions[1], "for one driver, then for four");
    }
    /** A paid-for ride of this driver, written directly: his car is taken. */
    private void busy(Login driver, Login rider) {
        UUID search = search(rider, 1);
        jdbc.update("UPDATE ride_search SET state='matched' WHERE gate_hash=? AND id=?", gate, search.toString());
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) VALUES (?,?,?,?,?,'shared',1,500,50,450,'launch-v1','confirmed',1,?,'cle-1',?,?,?)",
                gate, UUID.randomUUID().toString(), search.toString(), rider.account.toString(), driver.account.toString(), sql(clock.instant()), "a".repeat(64), new byte[40], sql(clock.instant()));
    }

    /** One short statement, which also checks the session and the account again: nobody waits for a position. */
    @Test void aPositionIsWrittenInOneStatement() {
        Login jean = driver(phone(10), "CE 655-AB");
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        for (int i = 0; i < 2; i++) counting.presence(jean.token, jean.client, true, CENTRE);
        asked.clear();
        counting.presence(jean.token, jean.client, true, CENTRE);
        assertTrue(asked.getLast().startsWith("INSERT INTO driver_presence"), () -> "" + asked);
        assertEquals(0, asked.stream().filter(sql -> sql.equals("commit") || sql.contains("FOR SHARE")).count(), () -> "" + asked);
        assertTrue(presence(jean).startsWith("1:20"), "online, with the time of his position");
    }

    /**
     * Sent every five seconds by each driver at work: only the two points of his rides are read, never their prices, their
     * clients' names or their messages. The meeting point agreed since then is the one he is taken to.
     */
    @Test void aPositionReadsOnlyThePointsOfHisRides() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 100_000);
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        counting.presence(jean.token, jean.client, true, CENTRE);
        asked.clear();
        var seen = counting.presence(jean.token, jean.client, true, CENTRE);
        assertEquals(List.of("pickup", "dropoff"), seen.stops().stream().map(PersistentRideService.StopView::kind).toList());
        assertEquals(CENTRE.canonical(), seen.stops().getFirst().point().canonical());
        assertEquals(THERE.canonical(), seen.stops().getLast().point().canonical());
        // Who he is, nothing left unpaid, where he was, his rides, then his position.
        assertEquals(5, asked.stream().filter(sql -> !sql.equals("commit")).count(), () -> "" + asked);
        GeoPoint corner = new GeoPoint(CENTRE.latitude().add(new BigDecimal("0.0005")), CENTRE.longitude());
        rides.proposeMeetingPoint(aminata.token, aminata.client, ride, corner);
        rides.answerMeetingPoint(jean.token, jean.client, ride, true, corner);
        assertEquals(corner.canonical(), counting.presence(jean.token, jean.client, true, CENTRE).stops().getFirst().point().canonical());
        rides.driverAction(jean.token, jean.client, ride, "board", rides.ride(aminata.token, aminata.client, ride).boardingCode());
        assertEquals(List.of("dropoff"), counting.presence(jean.token, jean.client, true, CENTRE).stops().stream()
                .map(PersistentRideService.StopView::kind).toList());
    }

    /** The ride on both screens: what was ordered never changes, so it is read once; who may see it is asked each time. */
    @Test void aRideOnTheScreenAsksFewQuestions() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20)), brice = login(phone(21));
        fund(aminata, 100_000);
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        var client = counting.ride(aminata.token, aminata.client, ride);
        var driver = counting.driverRides(jean.token, jean.client);
        asked.clear();
        assertEquals(client, counting.ride(aminata.token, aminata.client, ride));
        // Who she is, nothing left unpaid, the ride with its new messages, where the driver is.
        assertEquals(4, asked.stream().filter(sql -> !sql.equals("commit")).count(), () -> "" + asked);
        asked.clear();
        assertEquals(driver, counting.driverRides(jean.token, jean.client));
        assertEquals(4, asked.stream().filter(sql -> !sql.equals("commit")).count(), () -> "" + asked);
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class, () -> counting.ride(brice.token, brice.client, ride)).code(),
                "read a moment ago for her, still never shown to him");
        assertEquals(client, rides.ride(aminata.token, aminata.client, ride), "the same as with everything read again");
        assertEquals(driver, rides.driverRides(jean.token, jean.client));
    }

    /** The car and its driver's first name do not change while he comes: read once for the client's screen. */
    @Test void theDriversCardIsReadOnceWhileHeComes() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 100_000);
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        var first = counting.ride(aminata.token, aminata.client, ride);
        assertEquals("CE 655-AB", first.driver().plate());
        asked.clear();
        assertEquals(first, counting.ride(aminata.token, aminata.client, ride));
        assertEquals(0, asked.stream().filter(sql -> sql.contains("FROM driver_application")).count(), () -> "" + asked);
        assertNull(counting.ride(jean.token, jean.client, ride).driver(), "never shown to somebody else");
    }

    /** The road reports around a driver, read every thirty seconds: his rights were just read for his position. */
    @Test void theRoadReportsAroundAreReadWithoutHisWholeFile() {
        Login jean = driver(phone(10), "CE 655-AB");
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var source = listened(asked);
        var counting = service(source);
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(30));
        var watching = new PersistentRoadReportService(sessions, jdbc, applications, rides::freshDriverPositionLocked);
        watching.useRights(counting::mayDriveForReading);
        rides.presence(jean.token, jean.client, true, CENTRE);
        watching.around(jean.token, jean.client, CENTRE);
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND account_id=?", gate, jean.account.toString());
        assertEquals(List.of(), watching.around(jean.token, jean.client, CENTRE), "read a moment ago");
        assertEquals(RoadReportException.Code.DRIVER_NOT_ALLOWED, assertThrows(RoadReportException.class,
                () -> watching.report(jean.token, jean.client, "check", CENTRE)).code(), "a report is decided on his file");
        clock.advance(30);
        assertEquals(RoadReportException.Code.DRIVER_NOT_ALLOWED, assertThrows(RoadReportException.class,
                () -> watching.around(jean.token, jean.client, CENTRE)).code());
    }

    /** A driver's position, sent every five seconds while he drives, does not read his whole file again each time. */
    @Test void theRightsOfADriverAreNotReadAgainForEachPosition() {
        Login jean = driver(phone(10), "CE 655-AB");
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(5));
        for (int i = 0; i < 3; i++) counting.presence(jean.token, jean.client, true, CENTRE);
        assertEquals(1, asked.stream().filter(sql -> sql.contains("FROM driver_trial")).count());
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND account_id=?", gate, jean.account.toString());
        clock.advance(5);
        assertEquals(RideException.Code.DRIVER_NOT_ALLOWED, assertThrows(RideException.class,
                () -> counting.presence(jean.token, jean.client, true, CENTRE)).code());
    }

    /**
     * What the drivers' phones ask most often, most of the time for nothing new: who they are, then one question at most.
     * Nothing is opened nor closed for it, and the answer is the same as with everything read again.
     */
    @Test void aScreenWithNothingNewAsksTheDatabaseOneOrTwoQuestions() {
        Login jean = driver(phone(10), "CE 655-AB"), brice = login(phone(21));
        UUID search = search(brice, 1);
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ofSeconds(5));
        var first = counting.nearby(jean.token, jean.client);
        assertEquals(List.of(search), first.stream().map(n -> n.searchId()).toList());
        asked.clear();
        assertEquals(first, counting.nearby(jean.token, jean.client));
        assertEquals(1, asked.size(), () -> "clients on his way: " + asked);
        asked.clear();
        assertEquals(List.of(), counting.proposals(jean.token, jean.client));
        assertEquals(2, asked.size(), () -> "proposals: " + asked);
        // Something to show: read whole, as before.
        rides.readSearch(brice.token, brice.client, search);
        assertEquals(1, counting.proposals(jean.token, jean.client).size());
    }

    /** His file is closed a second after his rights were read: no client is offered to him, and he can take none. */
    @Test void aDriverWhoseRightsHaveJustEndedIsNeverOfferedAClient() {
        Login jean = driver(phone(10), "CE 655-AB"), brice = login(phone(21)), aminata = login(phone(20));
        rides.shareReadings(Duration.ZERO, Duration.ZERO, Duration.ofSeconds(5));
        UUID search = search(brice, 1);
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        assertEquals(List.of(search), shown(jean));
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND account_id=?", gate, jean.account.toString());
        rides.readSearch(brice.token, brice.client, search);
        search(aminata, 1);
        assertEquals(0, count("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=?"));
        assertThrows(RideException.class, () -> rides.take(jean.token, jean.client, search));
        assertEquals(0, count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=?"));
        clock.advance(5);
        assertEquals(List.of(), shown(jean));
    }

    private List<UUID> shown(Login driver) {
        return rides.nearby(driver.token, driver.client).stream().map(n -> n.searchId()).toList();
    }

    /** After a change of key, a price that can no longer be read hides that client only, not all the others. */
    @Test void aPriceThatCannotBeReadHidesOnlyItsClient() {
        Login paul = driver(phone(11), "CE 656-AB"), aminata = login(phone(20)), brice = login(phone(21));
        UUID first = search(aminata, 1), second = search(brice, 1);
        rides.presence(paul.token, paul.client, true, CENTRE, THERE);
        assertEquals(Set.of(first, second), Set.copyOf(rides.nearby(paul.token, paul.client).stream().map(n -> n.searchId()).toList()));
        jdbc.update("UPDATE quote SET key_id='cle-0' WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertEquals(List.of(second), rides.nearby(paul.token, paul.client).stream().map(n -> n.searchId()).toList());
    }

    /** Anybody can send a made-up administration device: it is turned away at once, without taking the queue. */
    @Test void aMadeUpAdministrationDeviceNeverWaits() throws Exception {
        char[] madeUp = "A".repeat(43).toCharArray();
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            long start = System.nanoTime();
            admin.forgetDevice(madeUp);
            assertEquals(AdminException.Code.INVALID_ADMIN_SESSION,
                    assertThrows(AdminException.class, () -> admin.resume(madeUp, UUID.randomUUID().toString())).code());
            assertTrue(System.nanoTime() - start < TimeUnit.SECONDS.toNanos(1), "turned away at once");
        }
    }

    /** The index V81 adds for the searches in progress, so that nobody reads again every search ever made. */
    @Test void theSearchesInProgressHaveTheirIndex() {
        assertEquals(List.of("gate_hash", "state", "expires_at"), jdbc.queryForList("SELECT COLUMN_NAME FROM information_schema.STATISTICS "
                + "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='ride_search' AND INDEX_NAME='ix_ride_search_open' ORDER BY SEQ_IN_INDEX", String.class));
    }

    /** The screens opened less often: payment in progress, messages, profile, credit, voyages. */
    @Test void theOtherScreensAreReadWhileAnotherRequestIsInProgress() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        var profiles = new PersistentProfileService(sessions, jdbc, manager, crypto(), Duration.ofMinutes(10), clock);
        var voyages = new PersistentVoyageService(sessions, jdbc, applications, crypto(), clock);
        var live = new VoyageLiveService(sessions, jdbc, new VoyageRoads(RoutePathProvider.STRAIGHT, clock), crypto(), clock);
        var chat = new RideChatService(sessions, jdbc, new PrivateFileStore(storage, keys[7], keys[8], "cle-1", new SecureRandom()), crypto());
        var promotions = new PromotionService(sessions, admin, jdbc);
        profiles.patch(aminata.token, aminata.client, UUID.randomUUID(), 1, "Aminata Bello");
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        UUID payment = pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "cm.orange", "+237690000001", null).paymentId();
        chat.send(aminata.token, aminata.client, ride, UUID.randomUUID(), "Je suis devant la pharmacie");
        Instant leaving = clock.instant().plus(Duration.ofDays(1));
        UUID voyage = voyages.publish(jean.token, jean.client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé", leaving),
                new PersistentVoyageService.Stop("Douala", leaving.plus(Duration.ofHours(4)))), 3, Map.of("0-1", 6000)).voyageId();
        UUID seat = voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage, 0, 1, 1).reservationId();
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, seat.toString());
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            assertEquals("pending", pay.read(aminata.token, aminata.client, payment).state());
            assertEquals(1, chat.messages(jean.token, jean.client, ride).size());
            assertEquals("Aminata Bello", profiles.read(aminata.token, aminata.client).displayName());
            assertEquals("Aminata", profiles.readNickname(aminata.token, aminata.client).shown());
            assertEquals(aminata.account, new MeService(sessions).read(aminata.token, aminata.client).accountId());
            assertEquals(0, pay.wallet(aminata.token, aminata.client).creditXaf());
            assertEquals(List.of(), promotions.offers(aminata.token, aminata.client, false));
            assertEquals(List.of(voyage), voyages.upcoming(aminata.token, aminata.client).stream().map(v -> v.voyageId()).toList());
            assertEquals(List.of(voyage), voyages.mine(jean.token, jean.client).stream().map(v -> v.voyageId()).toList());
            assertEquals(List.of(seat), voyages.myReservations(aminata.token, aminata.client).stream().map(r -> r.reservationId()).toList());
            assertEquals(1, voyages.passengers(jean.token, jean.client, voyage).size());
            assertEquals(voyage, live.follow(aminata.token, aminata.client, seat).voyageId());
        }
    }

    /**
     * Those who book, sign in or sign out wait for each other, but not with a database connection in hand: however many
     * they are, the connections stay free for everybody who only reads.
     */
    @Test void peopleWaitingTheirTurnNeverBlockThoseWhoRead() throws Exception {
        Login aminata = login(phone(20));
        List<Login> leaving = new ArrayList<>();
        for (int i = 0; i < 4; i++) leaving.add(login(phone(21 + i)));
        try (var few = new HikariDataSource()) {
            few.setJdbcUrl(required("WAKA_DB_URL")); few.setUsername(required("WAKA_DB_USER")); few.setPassword(required("WAKA_DB_PASSWORD"));
            few.setMaximumPoolSize(3); few.setConnectionTimeout(5000);
            var pooled = new JdbcTemplate(few); pooled.setQueryTimeout(5);
            var server = new PersistentSessionService(pooled, new DataSourceTransactionManager(few), new PersistedOtpProofVerifier(pooled,
                    new OtpCrypto(keys[0], keys[1], new SecureRandom()), clock), new SessionCrypto(keys[2], new SecureRandom()),
                    new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
            var emails = new EmailAccounts(server, crypto(), new PasswordHasher(1_000, new SecureRandom()), null, EmailAccounts.Policy.standard(), new SecureRandom());
            String phone = "telephone-de-aminata-2";
            java.util.concurrent.Callable<Object> books = () -> server.withAuthenticatedSession(aminata.token, aminata.client, s -> s.accountId());
            java.util.concurrent.Callable<Object> signsIn = () -> assertThrows(EmailException.class,
                    () -> emails.signIn("brice.ndongo@example.com", "un mot de passe oublie".toCharArray(), phone)).code();
            ExecutorService phones = Executors.newFixedThreadPool(8);
            try {
                for (var crowd : List.of(java.util.Collections.nCopies(8, books), java.util.Collections.nCopies(4, signsIn),
                        leaving.stream().<java.util.concurrent.Callable<Object>>map(l -> () -> { server.revoke(l.token, l.client); return null; }).toList())) {
                    List<Future<Object>> waiting = new ArrayList<>();
                    try (Held somebodyElse = new Held(QUEUE, gate)) {
                        for (var one : crowd) waiting.add(phones.submit(one));
                        Thread.sleep(700);
                        long start = System.nanoTime();
                        assertEquals(aminata.account, server.withAuthenticatedRead(aminata.token, aminata.client, s -> s.accountId()));
                        assertTrue(System.nanoTime() - start < TimeUnit.SECONDS.toNanos(1), "the read had a connection at once");
                    }
                    for (Future<Object> one : waiting) {
                        Object answer = one.get(10, TimeUnit.SECONDS);
                        assertTrue(answer == null || aminata.account.equals(answer) || answer == EmailException.Code.INVALID_CREDENTIALS, "each one had its turn: " + answer);
                    }
                }
                for (Login l : leaving) assertInvalid(() -> server.withAuthenticatedRead(l.token, l.client, s -> s.accountId()), "signed out");
            } finally { phones.shutdownNow(); }
        }
    }

    /**
     * The other way round: when every screen refreshes at once, those who book still find a connection. Founder,
     * 16 December 2026: 2 500 people arriving together made each booking wait behind the screens.
     */
    @Test void peopleReadingNeverBlockThoseWhoBook() throws Exception {
        Login aminata = login(phone(20)), brice = login(phone(21));
        try (var few = new HikariDataSource()) {
            few.setJdbcUrl(required("WAKA_DB_URL")); few.setUsername(required("WAKA_DB_USER")); few.setPassword(required("WAKA_DB_PASSWORD"));
            few.setMaximumPoolSize(5); few.setConnectionTimeout(5000);
            var pooled = new JdbcTemplate(few); pooled.setQueryTimeout(5);
            var server = new PersistentSessionService(pooled, new DataSourceTransactionManager(few), new PersistedOtpProofVerifier(pooled,
                    new OtpCrypto(keys[0], keys[1], new SecureRandom()), clock), new SessionCrypto(keys[2], new SecureRandom()),
                    new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
            server.readersAtOnce(2);
            CountDownLatch reading = new CountDownLatch(1);
            var atOnce = new java.util.concurrent.atomic.AtomicInteger();
            ExecutorService phones = Executors.newFixedThreadPool(9);
            try {
                List<Future<UUID>> screens = new ArrayList<>();
                for (int i = 0; i < 8; i++) screens.add(phones.submit(() -> server.withAuthenticatedRead(brice.token, brice.client, s -> {
                    atOnce.incrementAndGet();
                    try { reading.await(4, TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
                    return s.accountId();
                })));
                Thread.sleep(700);
                assertEquals(2, atOnce.get(), "the others wait without a connection");
                Future<UUID> booked = phones.submit(() -> server.withAuthenticatedSession(aminata.token, aminata.client, s -> s.accountId()));
                assertEquals(aminata.account, booked.get(1, TimeUnit.SECONDS), "booked while the screens refresh");
                reading.countDown();
                for (Future<UUID> screen : screens) assertEquals(brice.account, screen.get(10, TimeUnit.SECONDS), "each screen is read in its turn");
                // A screen refused gives its place back.
                for (int i = 0; i < 4; i++) assertInvalid(() -> server.withAuthenticatedRead(aminata.token, brice.client, s -> s.accountId()), "another phone");
                assertEquals(brice.account, server.withAuthenticatedGlance(brice.token, brice.client, s -> s.accountId()));
            } finally { reading.countDown(); phones.shutdownNow(); }
        }
    }

    /** Places, names and plates do not stay in memory when nobody asks any more, and a stranger takes nobody's turn. */
    @Test void whatWasKeptToBeShownIsForgotten() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        fund(aminata, 100_000);
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        var shown = service(jdbc.getDataSource());
        shown.shareReadings(Duration.ofSeconds(2), Duration.ofSeconds(1), Duration.ofSeconds(30));
        shown.presence(jean.token, jean.client, true, CENTRE, THERE);
        shown.nearby(jean.token, jean.client);
        shown.ride(aminata.token, aminata.client, ride);
        assertThrows(SessionException.class, () -> shown.nearby("x".repeat(43).toCharArray(), jean.client));
        for (String kept : List.of("cards", "orders", "rightsOf")) assertEquals(1, size(shown, kept), kept);
        clock.advance(31);
        shown.forgetOldReadings();
        for (String kept : List.of("cards", "rightsOf")) assertEquals(0, size(shown, kept), kept);
        clock.advance(300);
        shown.forgetOldReadings();
        assertEquals(0, size(shown, "orders"));
    }
    private static int size(PersistentRideService rides, String kept) throws Exception {
        var field = PersistentRideService.class.getDeclaredField(kept); field.setAccessible(true);
        var each = field.get(rides);
        var all = each.getClass().getDeclaredField("all"); all.setAccessible(true);
        return ((java.util.Map<?, ?>) all.get(each)).size();
    }

    /** Too many screens for a slow database: the next one is told at once, and somebody still books meanwhile. */
    @Test void tooManyScreensAreToldAtOnce() throws Exception {
        Login aminata = login(phone(20)), brice = login(phone(21));
        sessions.readersAtOnce(1, 1);
        CountDownLatch slow = new CountDownLatch(1), started = new CountDownLatch(1);
        ExecutorService phones = Executors.newFixedThreadPool(2);
        try {
            Future<UUID> first = phones.submit(() -> sessions.withAuthenticatedRead(brice.token, brice.client, s -> {
                started.countDown();
                try { slow.await(4, TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
                return s.accountId();
            }));
            assertTrue(started.await(2, TimeUnit.SECONDS));
            Future<UUID> second = phones.submit(() -> sessions.withAuthenticatedGlance(brice.token, brice.client, s -> s.accountId()));
            Thread.sleep(300);
            long asked = System.nanoTime();
            assertEquals(SessionException.Code.SERVICE_UNAVAILABLE, assertThrows(SessionException.class,
                    () -> sessions.withAuthenticatedGlance(brice.token, brice.client, s -> s.accountId())).code());
            assertTrue(System.nanoTime() - asked < 1_000_000_000L, "told at once");
            assertEquals(aminata.account, sessions.withAuthenticatedSession(aminata.token, aminata.client, s -> s.accountId()));
            slow.countDown();
            assertEquals(brice.account, first.get(5, TimeUnit.SECONDS));
            assertEquals(brice.account, second.get(5, TimeUnit.SECONDS));
        } finally { slow.countDown(); phones.shutdownNow(); }
    }

    /**
     * The same database on a slow disk: each write starting with one of {@code slow} takes {@code millis} more. {@code most}
     * keeps how many of them were in progress at once, {@code times} how many there were.
     */
    private javax.sql.DataSource slowDisk(long millis, java.util.concurrent.atomic.AtomicInteger most, java.util.concurrent.atomic.AtomicInteger times, String... slow) {
        return slowDisk(jdbc.getDataSource(), millis, most, times, slow);
    }
    private static javax.sql.DataSource slowDisk(javax.sql.DataSource base, long millis, java.util.concurrent.atomic.AtomicInteger most,
            java.util.concurrent.atomic.AtomicInteger times, String... slow) {
        var atOnce = new java.util.concurrent.atomic.AtomicInteger();
        return new org.springframework.jdbc.datasource.DelegatingDataSource(base) {
            @Override public java.sql.Connection getConnection() throws java.sql.SQLException {
                var real = super.getConnection();
                var wrote = new boolean[1];
                return (java.sql.Connection) java.lang.reflect.Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { java.sql.Connection.class },
                        (proxy, method, args) -> {
                            if (method.getName().equals("prepareStatement") && !wrote[0]
                                    && java.util.Arrays.stream(slow).anyMatch(((String) args[0])::startsWith)) {
                                wrote[0] = true;
                                times.incrementAndGet();
                                most.accumulateAndGet(atOnce.incrementAndGet(), Math::max);
                                Thread.sleep(millis);
                            }
                            if (method.getName().equals("close") && wrote[0]) { wrote[0] = false; atOnce.decrementAndGet(); }
                            try { return method.invoke(real, args); }
                            catch (java.lang.reflect.InvocationTargetException e) { throw e.getCause(); }
                        });
            }
        };
    }

    /**
     * Founder, 16 December 2026 (2 500 people at once): on a slow disk, the drivers' positions, sent every five seconds,
     * took all the connections one by one. Those that come while others are being written are written together.
     */
    @Test void thePositionsSentAtOnceAreWrittenTogether() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 7; i++) all.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        for (Login one : all) rides.presence(one.token, one.client, true, CENTRE);
        clock.advance(5);
        var most = new java.util.concurrent.atomic.AtomicInteger();
        var times = new java.util.concurrent.atomic.AtomicInteger();
        var slow = service(slowDisk(400, most, times, "INSERT INTO driver_presence"));
        ExecutorService phones = Executors.newFixedThreadPool(7);
        try {
            List<Future<PersistentRideService.PresenceView>> sent = new ArrayList<>();
            for (Login one : all) sent.add(phones.submit(() -> slow.presence(one.token, one.client, true, THERE)));
            for (var one : sent) assertEquals(clock.instant(), one.get(10, TimeUnit.SECONDS).positionAt());
        } finally { phones.shutdownNow(); }
        assertTrue(most.get() <= 2, () -> "two connections at most, not " + most);
        assertTrue(times.get() <= 4, () -> "written together, not in " + times + " times");
        for (Login one : all) assertEquals(0, THERE.latitude().compareTo(rides.freshDriverPositionLocked(one.account, clock.instant(), Duration.ofSeconds(1)).latitude()));
    }

    private PersistentSessionService server(JdbcTemplate on) {
        on.setQueryTimeout(5);
        return new PersistentSessionService(on, new DataSourceTransactionManager(on.getDataSource()), new PersistedOtpProofVerifier(on,
                new OtpCrypto(keys[0], keys[1], new SecureRandom()), clock), new SessionCrypto(keys[2], new SecureRandom()),
                new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
    }
    private void sends(PersistentSessionService server, PersistentSessionService.AuthenticatedSession who) {
        server.writeOwnRow(who, "driver_presence", "gate_hash,account_id,online,key_id,updated_at", "ON DUPLICATE KEY UPDATE updated_at=VALUES(updated_at)",
                gate, who.accountId().toString(), 0, "cle-1", sql(clock.instant()));
    }
    /** How many of these are told « try again » while the disk is still stopped. */
    private int toldAtOnce(PersistentSessionService server, List<PersistentSessionService.AuthenticatedSession> all, int expected) throws Exception {
        var told = new java.util.concurrent.atomic.AtomicInteger();
        CountDownLatch together = new CountDownLatch(1), answered = new CountDownLatch(expected);
        ExecutorService phones = Executors.newFixedThreadPool(all.size());
        try {
            for (var who : all) phones.submit(() -> {
                together.await();
                try { sends(server, who); }
                catch (SessionException refused) {
                    if (refused.code() == SessionException.Code.SERVICE_UNAVAILABLE) { told.incrementAndGet(); answered.countDown(); }
                }
                return null;
            });
            together.countDown();
            assertTrue(answered.await(2_500, TimeUnit.MILLISECONDS), "told while the disk is still stopped");
            return told.get();
        } finally { together.countDown(); phones.shutdownNow(); assertTrue(phones.awaitTermination(20, TimeUnit.SECONDS)); }
    }

    /** Too many positions for a disk that has stopped: the next one is told at once, and takes no thread from those who book. */
    @Test void tooManyPositionsAreToldAtOnce() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        var none = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(3_000, none, none, "INSERT INTO driver_presence")));
        var his = sessions.withAuthenticatedRead(jean.token, jean.client, s -> s);
        // Other people's, whose sessions are only looked for once their turn has come.
        List<PersistentSessionService.AuthenticatedSession> all = new ArrayList<>();
        for (int i = 0; i < PersistentSessionService.MOST_SENDING + 10; i++) {
            all.add(new PersistentSessionService.AuthenticatedSession(UUID.randomUUID(), UUID.randomUUID(), his.absoluteExpiresAt(), his.idleExpiresAt(), his.serverTime()));
        }
        assertEquals(10, toldAtOnce(server, all, 10));
        clock.advance(5);
        assertEquals(clock.instant(), rides.presence(jean.token, jean.client, true, THERE).positionAt(), "and the next one is kept");
    }

    /** One account sending many positions at once never takes the other drivers' room. */
    @Test void oneAccountNeverTakesTheRoomOfTheOthers() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        rides.presence(paul.token, paul.client, true, CENTRE);
        var none = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(3_000, none, none, "INSERT INTO driver_presence")));
        var his = sessions.withAuthenticatedRead(jean.token, jean.client, s -> s);
        assertEquals(17, toldAtOnce(server, java.util.Collections.nCopies(20, his), 17));
        clock.advance(5);
        sends(server, his);
        sends(server, sessions.withAuthenticatedRead(paul.token, paul.client, s -> s));
        assertEquals(2, count("SELECT COUNT(*) FROM driver_presence WHERE gate_hash=? AND updated_at='" + sql(clock.instant()) + "'"));
    }

    /** One position MySQL refuses, among the others: he is the only one refused. */
    @Test void aPositionRefusedDoesNotUndoTheOthers() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 5; i++) all.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        for (Login one : all) rides.presence(one.token, one.client, true, CENTRE);
        clock.advance(5);
        var times = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(900, new java.util.concurrent.atomic.AtomicInteger(), times, "INSERT INTO driver_presence")));
        ExecutorService phones = Executors.newFixedThreadPool(5);
        try {
            List<Future<?>> sent = new ArrayList<>();
            for (int i = 0; i < 5; i++) {
                var who = sessions.withAuthenticatedRead(all.get(i).token, all.get(i).client, s -> s);
                boolean wrong = i == 3;
                sent.add(phones.submit(() -> {
                    if (!wrong) { sends(server, who); return; }
                    server.writeOwnRow(who, "driver_presence", "gate_hash,account_id,online,key_id,updated_at", "ON DUPLICATE KEY UPDATE online=VALUES(online)",
                            gate, who.accountId().toString(), 7, "cle-1", sql(clock.instant()));
                }));
                Thread.sleep(60);
            }
            for (int i = 0; i < 5; i++) {
                Future<?> one = sent.get(i);
                if (i == 3) assertThrows(java.util.concurrent.ExecutionException.class, () -> one.get(10, TimeUnit.SECONDS)); else one.get(10, TimeUnit.SECONDS);
            }
        } finally { phones.shutdownNow(); }
        assertEquals(4, times.get(), "two alone, three together, and the refused one again by himself");
        assertEquals(4, count("SELECT COUNT(*) FROM driver_presence WHERE gate_hash=? AND updated_at='" + sql(clock.instant()) + "'"));
    }

    /** The base no longer answers in the middle of a group: it is not asked again for each of the others, their place would be held for minutes. */
    @Test void aBaseThatStopsIsNotAskedAgainForEachOfTheGroup() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 6; i++) all.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        for (Login one : all) rides.presence(one.token, one.client, true, CENTRE);
        clock.advance(5);
        var asked = new java.util.concurrent.atomic.AtomicInteger();
        var none = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(900, none, none, "INSERT INTO driver_presence")) {
            @Override public int update(String sql, Object... args) {
                if (sql.startsWith("INSERT INTO driver_presence") && org.springframework.transaction.support.TransactionSynchronizationManager.isActualTransactionActive()) {
                    asked.incrementAndGet();
                    throw new org.springframework.dao.QueryTimeoutException("the disk has stopped");
                }
                return super.update(sql, args);
            }
        });
        ExecutorService phones = Executors.newFixedThreadPool(6);
        try {
            List<Future<?>> sent = new ArrayList<>();
            for (Login one : all) {
                var who = sessions.withAuthenticatedRead(one.token, one.client, s -> s);
                sent.add(phones.submit(() -> sends(server, who)));
                Thread.sleep(60);
            }
            for (var one : sent) one.get(15, TimeUnit.SECONDS);
        } finally { phones.shutdownNow(); }
        assertEquals(1, asked.get(), "the four waiting were one group, given up at once");
        assertEquals(6, count("SELECT COUNT(*) FROM driver_presence WHERE gate_hash=? AND updated_at='" + sql(clock.instant()) + "'"), "each kept alone");
    }

    /** One driver's account is held by another request: the others' positions are kept meanwhile, and his after that. */
    @Test void aDriverHeldElsewhereDoesNotMakeTheOthersWait() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 6; i++) all.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        for (Login one : all) rides.presence(one.token, one.client, true, CENTRE);
        clock.advance(5);
        ExecutorService phones = Executors.newFixedThreadPool(6);
        try (Held closing = new Held("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", gate, all.getFirst().account.toString())) {
            Future<?> held = phones.submit(() -> rides.presence(all.getFirst().token, all.getFirst().client, true, THERE));
            Thread.sleep(300);
            List<Future<?>> others = new ArrayList<>();
            for (Login one : all.subList(1, 6)) others.add(phones.submit(() -> rides.presence(one.token, one.client, true, THERE)));
            for (Future<?> one : others) one.get(2, TimeUnit.SECONDS);
            assertFalse(held.isDone(), "his own still waits");
            closing.close();
            held.get(10, TimeUnit.SECONDS);
        } finally { phones.shutdownNow(); }
        for (Login one : all) assertEquals(0, THERE.latitude().compareTo(rides.freshDriverPositionLocked(one.account, clock.instant(), Duration.ofSeconds(1)).latitude()));
    }

    /** Written with the others or alone, the same refusal: nothing is kept for a session ended or an account closed meanwhile. */
    @Test void nothingIsWrittenAmongTheOthersForASessionEndedMeanwhile() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 6; i++) all.add(driver(phone(10 + i), "CE 65" + i + "-AB"));
        for (Login one : all) rides.presence(one.token, one.client, true, CENTRE);
        clock.advance(5);
        var writing = new java.util.concurrent.atomic.AtomicInteger();
        var slow = service(slowDisk(900, new java.util.concurrent.atomic.AtomicInteger(), writing, "INSERT INTO driver_presence"));
        ExecutorService phones = Executors.newFixedThreadPool(6);
        try {
            List<Future<?>> sent = new ArrayList<>();
            for (Login one : all) {
                sent.add(phones.submit(() -> slow.presence(one.token, one.client, true, THERE)));
                Thread.sleep(60);
            }
            assertEquals(2, writing.get(), "the first two are being written, the others wait");
            jdbc.update("UPDATE identity_session SET ended_at=?,end_reason='REVOKED' WHERE gate_hash=? AND account_id=?", sql(clock.instant()), gate, all.get(3).account.toString());
            jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, all.get(4).account.toString());
            for (int i = 0; i < 6; i++) {
                Future<?> one = sent.get(i);
                if (i != 3 && i != 4) { one.get(10, TimeUnit.SECONDS); continue; }
                var refused = assertThrows(java.util.concurrent.ExecutionException.class, () -> one.get(10, TimeUnit.SECONDS));
                assertEquals(SessionException.Code.INVALID_SESSION, assertInstanceOf(SessionException.class, refused.getCause()).code());
            }
        } finally { phones.shutdownNow(); }
        for (int i = 0; i < 6; i++) {
            var kept = rides.freshDriverPositionLocked(all.get(i).account, clock.instant(), Duration.ofMinutes(1));
            assertEquals(0, (i == 3 || i == 4 ? CENTRE : THERE).latitude().compareTo(kept.latitude()), "driver " + i);
        }
    }

    /**
     * Each phone that reads renews its session once a minute. On a slow disk these took the connections kept for those who
     * book: one person now writes it for the others, who go on at once.
     */
    @Test void theSessionsSeenAtOnceAreRenewedOverOneConnection() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 8; i++) all.add(login(phone(20 + i)));
        clock.advance(60);
        var most = new java.util.concurrent.atomic.AtomicInteger();
        var times = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(500, most, times, "UPDATE identity_session SET last_seen_at")));
        ExecutorService phones = Executors.newFixedThreadPool(8);
        try {
            List<Future<Long>> read = new ArrayList<>();
            for (Login one : all) read.add(phones.submit(() -> {
                long start = System.nanoTime();
                assertEquals(one.account, server.withAuthenticatedGlance(one.token, one.client, s -> s.accountId()));
                return TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start);
            }));
            int waited = 0;
            for (Future<Long> one : read) if (one.get(10, TimeUnit.SECONDS) >= 500) waited++;
            assertEquals(1, waited, "only the one who writes");
        } finally { phones.shutdownNow(); }
        assertEquals(1, most.get());
        assertTrue(times.get() <= 3, () -> "written together, not in " + times + " times");
        for (Login one : all) assertEquals(clock.instant(), seen(one));
    }

    /** Somebody's session is held by his own booking: it is left for his next read, and the others are renewed. */
    @Test void aSessionHeldElsewhereIsRenewedLater() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 4; i++) all.add(login(phone(20 + i)));
        clock.advance(60);
        var times = new java.util.concurrent.atomic.AtomicInteger();
        var server = server(new JdbcTemplate(slowDisk(700, new java.util.concurrent.atomic.AtomicInteger(), times, "UPDATE identity_session SET last_seen_at")));
        ExecutorService phones = Executors.newFixedThreadPool(4);
        try (Held booking = new Held("SELECT id FROM identity_session WHERE gate_hash=? AND account_id=? FOR UPDATE", gate, all.get(1).account.toString())) {
            Future<?> first = phones.submit(() -> server.withAuthenticatedGlance(all.getFirst().token, all.getFirst().client, s -> s.accountId()));
            Thread.sleep(300);
            assertEquals(1, times.get(), "the first one writes");
            for (Login one : all.subList(1, 4)) assertEquals(one.account, server.withAuthenticatedGlance(one.token, one.client, s -> s.accountId()));
            first.get(3, TimeUnit.SECONDS);
            assertEquals(clock.instant().minusSeconds(60), seen(all.get(1)), "not his, held");
            for (int i : new int[] { 0, 2, 3 }) assertEquals(clock.instant(), seen(all.get(i)));
        } finally { phones.shutdownNow(); }
        server.withAuthenticatedGlance(all.get(1).token, all.get(1).client, s -> s.accountId());
        assertEquals(clock.instant(), seen(all.get(1)));
    }

    /** Signed out between his read and the moment it is written with the others: his session stays ended, as it was. */
    @Test void aSessionEndedMeanwhileIsNotRenewedAmongTheOthers() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 3; i++) all.add(login(phone(20 + i)));
        clock.advance(60);
        var server = server(new JdbcTemplate(slowDisk(700, new java.util.concurrent.atomic.AtomicInteger(), new java.util.concurrent.atomic.AtomicInteger(),
                "UPDATE identity_session SET last_seen_at")));
        ExecutorService phones = Executors.newFixedThreadPool(3);
        try {
            Future<?> first = phones.submit(() -> server.withAuthenticatedGlance(all.getFirst().token, all.getFirst().client, s -> s.accountId()));
            Thread.sleep(200);
            for (Login one : all.subList(1, 3)) server.withAuthenticatedGlance(one.token, one.client, s -> s.accountId());
            sessions.revoke(all.get(1).token, all.get(1).client);
            Instant left = seen(all.get(1));
            first.get(5, TimeUnit.SECONDS);
            assertEquals(left, seen(all.get(1)));
            assertEquals(clock.instant(), seen(all.get(2)));
            assertInvalid(() -> server.withAuthenticatedGlance(all.get(1).token, all.get(1).client, s -> s.accountId()), "signed out");
        } finally { phones.shutdownNow(); }
    }

    /**
     * Founder, 16 December 2026 (2 500 people at once): sessions are renewed for everybody twice a second. Signed out during
     * the half second, a session stays ended, with its own deadline; the others are renewed though nobody comes any more.
     */
    @Test void aSessionEndedDuringThePauseIsNotRenewed() throws Exception {
        List<Login> all = new ArrayList<>();
        for (int i = 0; i < 3; i++) all.add(login(phone(20 + i)));
        clock.advance(60);
        var server = server(jdbc);
        server.renewalsApart(Duration.ofMillis(800));
        for (Login one : all) server.withAuthenticatedGlance(one.token, one.client, s -> s.accountId());
        assertEquals(clock.instant(), seen(all.getFirst()), "the first one at once");
        Instant before = clock.instant().minusSeconds(60);
        assertEquals(before, seen(all.get(1)), "the others at the end of the pause");
        sessions.revoke(all.get(1).token, all.get(1).client);
        Instant left = seen(all.get(1));
        String idle = "SELECT idle_expires_at FROM identity_session WHERE gate_hash=? AND account_id=?";
        var deadline = jdbc.queryForObject(idle, LocalDateTime.class, gate, all.get(1).account.toString());
        for (int i = 0; i < 100 && !clock.instant().equals(seen(all.get(2))); i++) Thread.sleep(50);
        assertEquals(clock.instant(), seen(all.get(2)));
        assertEquals(left, seen(all.get(1)));
        assertEquals(deadline, jdbc.queryForObject(idle, LocalDateTime.class, gate, all.get(1).account.toString()));
        assertInvalid(() -> server.withAuthenticatedGlance(all.get(1).token, all.get(1).client, s -> s.accountId()), "signed out");
    }

    /**
     * Measured with 2 500 people on 16 December 2026: while the disk was busy, seven connections out of ten waited for the
     * day's count of Google calls, the same row for everybody, and nothing was left for those who book or pay. One writes
     * the count for the others; nobody else waits, and no call is forgotten.
     */
    @Test void theCountOfGoogleCallsTakesOneConnectionAtMost() throws Exception {
        var calls = new MapsCalls(jdbc, gate, clock);
        calls.counted(MapsUsage.Kind.ROUTE_TIME);
        ExecutorService searches = Executors.newFixedThreadPool(8);
        try {
            List<Future<?>> counts = new ArrayList<>();
            try (Held somebodyElse = new Held("SELECT calls FROM maps_usage WHERE gate_hash=? FOR UPDATE", gate)) {
                for (int call = 0; call < 8; call++) {
                    var kind = call == 7 ? MapsUsage.Kind.ROUTE_PATH : MapsUsage.Kind.ROUTE_TIME;
                    counts.add(searches.submit(() -> calls.counted(kind)));
                }
                Thread.sleep(1000);
                assertEquals(1, counts.stream().filter(count -> !count.isDone()).count(), "one writes for the others");
            }
            for (Future<?> count : counts) count.get(5, TimeUnit.SECONDS);
        } finally { searches.shutdownNow(); }
        assertEquals(8, jdbc.queryForObject("SELECT calls FROM maps_usage WHERE gate_hash=? AND kind='route_time'", Integer.class, gate));
        assertEquals(1, jdbc.queryForObject("SELECT calls FROM maps_usage WHERE gate_hash=? AND kind='route_path'", Integer.class, gate));
    }

    /** The database cuts a connection in the middle of a reading: that screen is refused, the next one finds a clean connection. */
    @Test void aConnectionCutInTheMiddleIsNeverUsedAgain() {
        Login brice = login(phone(21));
        try (var one = new HikariDataSource()) {
            one.setJdbcUrl(required("WAKA_DB_URL")); one.setUsername(required("WAKA_DB_USER")); one.setPassword(required("WAKA_DB_PASSWORD"));
            one.setMaximumPoolSize(1); one.setConnectionTimeout(5000);
            var single = new JdbcTemplate(one); single.setQueryTimeout(5);
            var server = new PersistentSessionService(single, new DataSourceTransactionManager(one), new PersistedOtpProofVerifier(single,
                    new OtpCrypto(keys[0], keys[1], new SecureRandom()), clock), new SessionCrypto(keys[2], new SecureRandom()),
                    new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
            long[] cut = new long[1];
            assertEquals(SessionException.Code.SERVICE_UNAVAILABLE, assertThrows(SessionException.class,
                    () -> server.withAuthenticatedRead(brice.token, brice.client, s -> {
                        cut[0] = single.queryForObject("SELECT CONNECTION_ID()", Long.class);
                        jdbc.execute("KILL " + cut[0]);
                        return s.accountId();
                    })).code());
            long[] next = new long[1];
            assertEquals(brice.account, server.withAuthenticatedRead(brice.token, brice.client, s -> {
                next[0] = single.queryForObject("SELECT CONNECTION_ID()", Long.class);
                return s.accountId();
            }));
            assertNotEquals(cut[0], next[0]);
            // Nothing is left open on it: what is written next is kept at once.
            assertEquals(1, single.update("UPDATE identity_account SET phone_verified_at=? WHERE gate_hash=? AND id=?", sql(clock.instant().plusSeconds(7)), gate, brice.account.toString()));
            assertEquals(sql(clock.instant().plusSeconds(7)), jdbc.queryForObject("SELECT phone_verified_at FROM identity_account WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, brice.account.toString()));
        }
    }

    /**
     * Founder, 15 December 2026, second step: one request at a time goes through the queue, so each one only asks the
     * database there what it decides and writes. The connection is ready before, the screen it answers with is read after,
     * and so are the counts for the team.
     */
    @Test void aRequestHoldsTheQueueOnlyForWhatItDecides() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE);
        fund(aminata, 100_000);
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        UUID quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId();
        UUID search = counting.search(aminata.token, aminata.client, UUID.randomUUID(), quote).searchId();
        List<List<String>> held = held(asked);
        assertEquals(2, held.size(), "the search, then its first proposal");
        assertHeld(held.getFirst(), 9, "the search");
        assertTrue(held.getFirst().stream().noneMatch(sql -> sql.contains(" OR ")), "one index for each question, never all the searches read");
        // 19 since 19 December 2026: the account is still active before a ride is proposed to him (« Les 4 corrections »).
        assertHeld(held.get(1), 19, "the proposal");
        assertEquals(1, count("SELECT COUNT(*) FROM connection_city WHERE gate_hash=? AND source='ride'"), "her town is counted all the same");
        UUID proposal = counting.proposals(jean.token, jean.client).getFirst().proposalId();
        asked.clear();
        var taken = counting.respond(jean.token, jean.client, proposal, true);
        assertEquals("awaiting_payment", taken.state());
        assertHeld(held(asked).getFirst(), 22, "the answer");
        UUID ride = taken.reservationId();
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        String code = rides.ride(aminata.token, aminata.client, ride).boardingCode();
        for (var step : List.of("arrive", "board", "finish")) {
            asked.clear();
            String state = counting.driverAction(jean.token, jean.client, ride, step, "board".equals(step) ? code : null).state();
            assertEquals(switch (step) { case "arrive" -> "driver_arrived"; case "board" -> "boarded"; default -> "finished"; }, state);
            assertHeld(held(asked).getFirst(), "finish".equals(step) ? 18 : 6, step);
        }
        // Founder, 29 December 2026: the money moves with the client's answer, no longer with the end.
        asked.clear();
        counting.answerArrival(aminata.token, aminata.client, ride, true);
        assertHeld(held(asked).getFirst(), 27, "the yes of the client");
        assertEquals(search, rides.pastRides(aminata.token, aminata.client).isEmpty() ? null : search);
    }
    private static void assertHeld(List<String> asked, int most, String what) {
        assertTrue(asked.size() <= most, what + " asks " + asked.size() + ":\n" + String.join("\n", asked));
        assertTrue(asked.stream().noneMatch(sql -> sql.contains("ride_message") || sql.contains("connection_city")), what + " reads a screen or counts in the queue");
    }
    /** What was asked between the gate taken and the end of its transaction, for each passage. */
    private static List<List<String>> held(List<String> asked) {
        List<List<String>> passages = new ArrayList<>();
        List<String> current = null;
        synchronized (asked) {
            for (String sql : asked) {
                if (current == null && sql.contains("identity_session_gate")) current = new ArrayList<>();
                if (current == null) continue;
                if (sql.equals("commit") || sql.equals("rollback")) { passages.add(current); current = null; }
                else current.add(sql);
            }
        }
        return passages;
    }
    /** The same database; every question and every end of a transaction is written in {@code asked}. */
    private javax.sql.DataSource listened(List<String> asked) {
        return new org.springframework.jdbc.datasource.DelegatingDataSource(jdbc.getDataSource()) {
            @Override public java.sql.Connection getConnection() throws java.sql.SQLException {
                var real = super.getConnection();
                return (java.sql.Connection) java.lang.reflect.Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { java.sql.Connection.class },
                        (proxy, method, args) -> {
                            if (method.getName().equals("prepareStatement")) asked.add((String) args[0]);
                            if (method.getName().equals("commit") || method.getName().equals("rollback")) asked.add(method.getName());
                            try { return method.invoke(real, args); }
                            catch (java.lang.reflect.InvocationTargetException e) { throw e.getCause(); }
                        });
            }
        };
    }

    /** A price already given, asked again (an answer lost on the way): nobody waits for it. */
    @Test void aPriceAskedAgainIsReadWhileAnotherRequestIsInProgress() throws Exception {
        Login aminata = login(phone(20));
        UUID key = UUID.randomUUID();
        UUID quote = quotes.create(aminata.token, aminata.client, key, Mode.SHARED, 1, CENTRE, THERE).quoteId();
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            var again = quotes.create(aminata.token, aminata.client, key, Mode.SHARED, 1, CENTRE, THERE);
            assertEquals(quote, again.quoteId());
            assertTrue(again.idempotentReplay());
        }
    }

    /** A new price commits nobody to anything: it is kept beside the queue, and the search reads it again before deciding. */
    @Test void aNewPriceIsKeptWhileAnotherRequestIsInProgress() throws Exception {
        Login aminata = login(phone(20));
        UUID quote;
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId();
        }
        assertEquals("searching", rides.search(aminata.token, aminata.client, UUID.randomUUID(), quote).state());
    }

    /** The same request sent many times at once (a slow network, an impatient finger): one price, the same for all. */
    @Test void theSamePriceAskedManyTimesAtOnceIsKeptOnce() throws Exception {
        Login aminata = login(phone(20));
        UUID key = UUID.randomUUID();
        ExecutorService phones = Executors.newFixedThreadPool(8);
        try {
            CountDownLatch go = new CountDownLatch(1);
            List<Future<UUID>> all = new ArrayList<>();
            for (int i = 0; i < 8; i++) all.add(phones.submit(() -> {
                go.await();
                return quotes.create(aminata.token, aminata.client, key, Mode.SHARED, 1, CENTRE, THERE).quoteId();
            }));
            go.countDown();
            Set<UUID> given = new java.util.HashSet<>();
            for (Future<UUID> one : all) given.add(one.get(20, TimeUnit.SECONDS));
            assertEquals(1, given.size());
        } finally { phones.shutdownNow(); }
        assertEquals(1, count("SELECT COUNT(*) FROM quote WHERE gate_hash=?"));
        assertEquals(com.waka.mobility.quote.QuoteException.Code.IDEMPOTENCY_KEY_REUSED, assertThrows(com.waka.mobility.quote.QuoteException.class,
                () -> quotes.create(aminata.token, aminata.client, key, Mode.SHARED, 2, CENTRE, THERE)).code());
    }

    /** The account is suspended, or the session ended or out of time, while Google measures the road: no price is kept for it. */
    @Test void aPriceIsNotKeptForASessionEndedMeanwhile() {
        Login aminata = login(phone(20)), brice = login(phone(21)), odette = login(phone(22));
        for (Login one : List.of(aminata, brice, odette)) {
            var slow = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()),
                    new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), "launch-v1", (a, b) -> {
                        if (one == aminata) sessions.revoke(one.token, one.client);
                        else if (one == odette) clock.advance(1800);
                        else jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, one.account.toString());
                        return new BigDecimal("3000");
                    }, com.waka.geo.CircleServiceArea.LAUNCH, clock);
            assertInvalid(() -> slow.create(one.token, one.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE), "closed meanwhile");
        }
        assertEquals(0, count("SELECT COUNT(*) FROM quote WHERE gate_hash=?"));
    }

    /** Two get ready at once, the second one waits at the gate: what they decide never crosses. */
    @Test void theQueueStillServesOnePersonAtATime() throws Exception {
        Login aminata = login(phone(20));
        var inside = new java.util.concurrent.atomic.AtomicInteger();
        var most = new java.util.concurrent.atomic.AtomicInteger();
        var last = new AtomicReference<>(Instant.MIN);
        ExecutorService phones = Executors.newFixedThreadPool(12);
        try {
            List<Future<Integer>> all = new ArrayList<>();
            for (int i = 0; i < 60; i++) all.add(phones.submit(() -> sessions.withAuthenticatedSession(aminata.token, aminata.client, session -> {
                most.accumulateAndGet(inside.incrementAndGet(), Math::max);
                assertFalse(session.serverTime().isBefore(last.getAndSet(session.serverTime())), "time never goes back from one to the next");
                int before = jdbc.queryForObject("SELECT COALESCE(MAX(people),0) FROM connection_city_day WHERE gate_hash=?", Integer.class, gate);
                jdbc.update("INSERT INTO connection_city_day (gate_hash,day,city_code,kind,people) VALUES (?,'2026-10-29','YAOUNDE','passenger',?) ON DUPLICATE KEY UPDATE people=?",
                        gate, before + 1, before + 1);
                inside.decrementAndGet();
                return before + 1;
            })));
            Set<Integer> numbers = new java.util.HashSet<>();
            for (Future<Integer> one : all) numbers.add(one.get(30, TimeUnit.SECONDS));
            assertEquals(60, numbers.size(), "each one saw what the one before had kept");
        } finally { phones.shutdownNow(); }
        assertEquals(1, most.get());
    }

    /** Nobody else's ride, with or without the queue. */
    @Test void aReadGivesNothingOfSomebodyElse() {
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20)), brice = login(phone(21));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class, () -> rides.ride(brice.token, brice.client, ride)).code());
        UUID search = search(brice, 1);
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class,
                () -> rides.readSearch(aminata.token, aminata.client, search)).code());
        assertNull(rides.activeRide(brice.token, brice.client));
        assertEquals(List.of(), rides.driverRides(brice.token, brice.client));
    }

    /** Three minutes without paying: the ride leaves both screens at once, and its car is free for the next client. */
    @Test void anUnpaidRideStillEndsAtItsTime() {
        Login jean = driver(phone(10), "CE 655-AB");
        Login aminata = login(phone(20)), brice = login(phone(21));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        clock.advance(179);
        assertEquals(1, rides.driverRides(jean.token, jean.client).size());
        clock.advance(1);
        assertEquals(List.of(), rides.driverRides(jean.token, jean.client));
        assertNull(rides.activeRide(aminata.token, aminata.client));
        assertEquals("expired", rides.ride(aminata.token, aminata.client, ride).state());
        assertEquals("expired", jdbc.queryForObject("SELECT state FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString()));
        assertNotNull(accepted(brice, jean, Mode.SHARED, 1));
    }

    /**
     * Founder, 16 December 2026 (2 500 people at once): each screen asked whether a ride had run out of its three minutes to
     * pay. Asked once a second for everybody, and a ride still ends on the screens at its very time.
     */
    @Test void theRidesLeftUnpaidAreReadOnceForAllTheScreens() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB");
        Login aminata = login(phone(20)), brice = login(phone(21));
        UUID hers = accepted(aminata, jean, Mode.SHARED, 1), his = accepted(brice, paul, Mode.SHARED, 1);
        fund(brice, 100_000);
        assertTrue(pay.pay(brice.token, brice.client, UUID.randomUUID(), "ride", his, "credit", null, null).applied());
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.shareReadings(Duration.ZERO, Duration.ofSeconds(3), Duration.ofSeconds(30));
        for (Login one : List.of(aminata, brice)) counting.activeRide(one.token, one.client);
        for (Login one : List.of(jean, paul)) counting.driverRides(one.token, one.client);
        asked.clear();
        assertEquals("awaiting_payment", counting.ride(aminata.token, aminata.client, hers).state());
        counting.driverRides(paul.token, paul.client);
        assertEquals(0, asked.stream().filter(sql -> sql.contains("hold_expires_at<=")).count(), () -> "" + asked);
        // Who he is, his rides, the ride itself.
        asked.clear();
        counting.driverRides(paul.token, paul.client);
        assertEquals(3, asked.stream().filter(sql -> !sql.equals("commit")).count(), () -> "" + asked);
        clock.advance(178);
        assertEquals("awaiting_payment", counting.ride(aminata.token, aminata.client, hers).state());
        clock.advance(2);
        assertEquals("expired", counting.ride(aminata.token, aminata.client, hers).state(), "read two seconds ago, and over now");
        assertEquals(List.of(), counting.driverRides(jean.token, jean.client));
        assertEquals("confirmed", counting.ride(brice.token, brice.client, his).state(), "paid: nothing ends it");
    }

    /** Read « to be paid » with everybody's, then paid at the last second: the list kept a moment longer never ends a paid ride. */
    @Test void aRidePaidAtTheLastSecondStaysPaidWhateverWasReadBefore() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        fund(aminata, 100_000);
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var server = service(listened(asked));
        server.shareReadings(Duration.ZERO, Duration.ofSeconds(3), Duration.ofSeconds(30));
        clock.advance(178);
        assertEquals("awaiting_payment", server.ride(aminata.token, aminata.client, ride).state());
        clock.advance(1);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        clock.advance(1);
        asked.clear();
        assertEquals("confirmed", server.ride(aminata.token, aminata.client, ride).state());
        assertEquals(List.of("confirmed"), server.driverRides(jean.token, jean.client).stream().map(one -> one.state()).toList());
        assertEquals("confirmed", state(ride));
        assertTrue(asked.stream().noneMatch(sql -> sql.startsWith("SELECT client_account_id,driver_account_id,hold_expires_at")), "the list read before she paid");
    }

    /** A driver's old rides are not looked through again for each position: only the one he carries. */
    @Test void aDriversOldRidesAreNotLookedThroughForHisScreens() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        accepted(aminata, jean, Mode.SHARED, 1);
        List<String> asked = java.util.Collections.synchronizedList(new ArrayList<>());
        var counting = service(listened(asked));
        counting.presence(jean.token, jean.client, true, CENTRE);
        counting.driverRides(jean.token, jean.client);
        // A ride read by its own number looks through nothing.
        var his = asked.stream().filter(sql -> sql.contains("FROM ride_reservation") && sql.contains("driver_account_id=?") && sql.contains("state IN (")
                && !sql.contains("r.id=?")).toList();
        assertEquals(2, his.size(), () -> "" + asked);
        for (String sql : his) assertTrue(sql.contains("active_marker=1"), sql);
    }

    // ---- A driver's position ----

    @Test void aDriversPositionIsKeptWhileAnotherRequestIsInProgress() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        clock.advance(20);
        try (Held somebodyElse = new Held(QUEUE, gate)) {
            assertEquals(clock.instant(), rides.presence(jean.token, jean.client, true, THERE).positionAt());
        }
        assertEquals(0, THERE.latitude().compareTo(rides.freshDriverPositionLocked(jean.account, clock.instant(), Duration.ofSeconds(1)).latitude()));
    }

    /** He goes offline while his phone's previous position is still on its way: that position does not bring him back. */
    @Test void aLatePositionNeverBringsADriverBackOnline() {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        rides.presence(jean.token, jean.client, false, null);
        // Test data: he went offline one second after the position about to arrive was read.
        jdbc.update("UPDATE driver_presence SET updated_at=? WHERE gate_hash=? AND account_id=?", sql(clock.instant().plusSeconds(1)), gate, jean.account.toString());
        rides.presence(jean.token, jean.client, true, THERE);
        assertEquals("0:null", presence(jean));
    }

    /** The account is being closed while the driver's position arrives: nothing of him is written again. */
    @Test void aPositionArrivingDuringAnAccountClosingIsNotKept() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        ExecutorService phone = Executors.newSingleThreadExecutor();
        try {
            Future<Object> late = new TransactionTemplate(manager).execute(closing -> {
                jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", gate, jean.account.toString());
                Future<Object> sent = phone.submit(() -> {
                    try { return rides.presence(jean.token, jean.client, true, THERE); } catch (RuntimeException refused) { return refused; }
                });
                try { Thread.sleep(700); } catch (InterruptedException stop) { throw new IllegalStateException(stop); }
                assertFalse(sent.isDone(), "it waits for the closing");
                jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                        sql(clock.instant().plus(Duration.ofDays(30))), gate, jean.account.toString());
                jdbc.update("UPDATE driver_presence SET online=0,position_cipher=NULL,position_at=NULL WHERE gate_hash=? AND account_id=?", gate, jean.account.toString());
                return sent;
            });
            assertInstanceOf(SessionException.class, late.get(10, TimeUnit.SECONDS));
            assertEquals("0:null", presence(jean));
        } finally { phone.shutdownNow(); }
    }

    /** A driver who may no longer work is refused as before. */
    @Test void aDriverNoLongerApprovedCannotGoOnline() {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE);
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND account_id=?", gate, jean.account.toString());
        assertEquals(RideException.Code.DRIVER_NOT_ALLOWED, assertThrows(RideException.class,
                () -> rides.presence(jean.token, jean.client, true, THERE)).code());
    }

    /** Both phones are off: the ride nobody paid is ended all the same, and the car is free. */
    @Test void anUnpaidRideIsEndedEvenWhenNobodyAsks() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        clock.advance(179);
        assertEquals(0, rides.endUnpaidRides());
        assertEquals("awaiting_payment", state(ride));
        clock.advance(1);
        assertEquals(1, rides.endUnpaidRides());
        assertEquals("expired", state(ride));
        assertEquals(0, rides.endUnpaidRides());
    }

    /**
     * The client's payment is confirmed while his three minutes run out: the ride stays paid, and the launch offer it was
     * paid with stays reserved. It used to be given back to its budget, so the client could have used it twice.
     */
    @Test void theOfferOfARidePaidAtTheLastSecondIsNotGivenBack() throws Exception {
        LocalDateTime now = sql(clock.instant());
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,"
                + "budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'first_rides',NULL,'Première course moins chère',"
                + "'percent',50,50000,1,NULL,100000,0,?,?,'active',?,?,?)", gate, UUID.randomUUID().toString(), now.minusHours(1), now.plusDays(30),
                UUID.randomUUID().toString(), now, now);
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        String offer = "SELECT CONCAT(u.state,':',p.spent_xaf=u.discount_xaf) FROM promotion_use u JOIN promotion p ON p.gate_hash=u.gate_hash AND p.id=u.promotion_id WHERE u.gate_hash=?";
        assertEquals("reserved:1", jdbc.queryForObject(offer, String.class, gate));
        clock.advance(180);
        CountDownLatch confirmed = new CountDownLatch(1), sweeping = new CountDownLatch(1);
        ExecutorService two = Executors.newFixedThreadPool(2);
        try {
            var payment = two.submit(() -> new TransactionTemplate(manager).execute(status -> {
                jdbc.update("UPDATE ride_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, ride.toString());
                confirmed.countDown();
                try { sweeping.await(5, TimeUnit.SECONDS); Thread.sleep(700); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
                return null;
            }));
            assertTrue(confirmed.await(5, TimeUnit.SECONDS));
            var sweep = two.submit(() -> { sweeping.countDown(); return rides.endUnpaidRides(); });
            assertEquals(0, sweep.get(10, TimeUnit.SECONDS));
            payment.get(10, TimeUnit.SECONDS);
        } finally { two.shutdownNow(); }
        assertEquals("confirmed", state(ride));
        assertEquals("reserved:1", jdbc.queryForObject(offer, String.class, gate));
    }

    // ---- The read itself: the same checks as the queue, and nothing written ----

    @ParameterizedTest @ValueSource(booleans = { false, true })
    void aReadIsRefusedLikeEveryOtherRequest(boolean glance) {
        Login aminata = login(phone(20)), brice = login(phone(21)), chantal = login(phone(22));
        assertEquals(aminata.account, who(glance, aminata, aminata.client));
        assertInvalid(() -> who(glance, aminata, brice.client), "another phone");
        sessions.revoke(aminata.token, aminata.client);
        assertInvalid(() -> who(glance, aminata, aminata.client), "signed out");
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, brice.account.toString());
        assertInvalid(() -> who(glance, brice, brice.client), "suspended");
        clock.advance(1800);
        assertInvalid(() -> who(glance, chantal, chantal.client), "idle for too long");
        assertEquals("EXPIRED", jdbc.queryForObject("SELECT end_reason FROM identity_session WHERE gate_hash=? AND account_id=?", String.class,
                gate, chantal.account.toString()), "recorded, as the queue does");
    }
    private UUID who(boolean glance, Login login, String client) {
        return glance ? sessions.withAuthenticatedGlance(login.token, client, s -> s.accountId())
                : sessions.withAuthenticatedRead(login.token, client, s -> s.accountId());
    }

    /** Neither the queue, nor a request in progress on this very session, makes a glance wait. */
    @Test void aGlanceWaitsForNobodyAndKeepsTheSessionOpen() throws Exception {
        Login aminata = login(phone(20));
        try (Held somebodyElse = new Held(QUEUE, gate); Held herself = new Held("SELECT id FROM identity_session WHERE gate_hash=? FOR UPDATE", gate)) {
            assertEquals(aminata.account, who(true, aminata, aminata.client));
        }
        clock.advance(60);
        who(true, aminata, aminata.client);
        assertEquals(clock.instant(), seen(aminata), "renewed once a minute, like a read");
    }

    /** A phone that only reads stays signed in, and its session is written once a minute at most. */
    @Test void readingKeepsTheSessionOpenWithoutWritingEachTime() {
        Login aminata = login(phone(20));
        clock.advance(59);
        Instant told = sessions.withAuthenticatedRead(aminata.token, aminata.client, s -> s.idleExpiresAt());
        assertEquals(jdbc.queryForObject("SELECT idle_expires_at FROM identity_session WHERE gate_hash=? AND account_id=?", LocalDateTime.class,
                gate, aminata.account.toString()).toInstant(ZoneOffset.UTC), told, "the deadline told is the real one");
        assertEquals(0, Duration.between(seen(aminata), clock.instant()).compareTo(Duration.ofSeconds(59)), "not written yet");
        clock.advance(1);
        sessions.withAuthenticatedRead(aminata.token, aminata.client, s -> s.accountId());
        assertEquals(clock.instant(), seen(aminata));
        for (int i = 0; i < 4; i++) { clock.advance(1700); sessions.withAuthenticatedRead(aminata.token, aminata.client, s -> s.accountId()); }
        clock.advance(400);
        assertInvalid(() -> sessions.withAuthenticatedRead(aminata.token, aminata.client, s -> s.accountId()), "two hours at most, read or not");
    }

    /** A write forgotten in a read is refused by MySQL: it can never cross somebody else's request. */
    @Test void aReadCannotWrite() {
        Login aminata = login(phone(20));
        assertEquals(SessionException.Code.SERVICE_UNAVAILABLE, assertThrows(SessionException.class, () -> sessions.withAuthenticatedRead(
                aminata.token, aminata.client, s -> jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate,
                        s.accountId().toString()))).code());
        assertEquals("ACTIVE", jdbc.queryForObject("SELECT status FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, aminata.account.toString()));
        // Nor hold a row: a lock forgotten on the way fails at once in the tests, instead of making others wait.
        assertEquals(SessionException.Code.SERVICE_UNAVAILABLE, assertThrows(SessionException.class, () -> sessions.withAuthenticatedRead(
                aminata.token, aminata.client, s -> jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? FOR UPDATE", gate))).code());
    }

    /** Somebody else's request ends between two lines of a screen: the screen shows the state before it, whole. */
    @Test void aReadSeesOneStateFromStartToEnd() throws Exception {
        Login aminata = login(phone(20)), brice = login(phone(21));
        String statuses = "SELECT GROUP_CONCAT(status) FROM identity_account WHERE gate_hash=?";
        ExecutorService other = Executors.newSingleThreadExecutor();
        try {
            assertEquals(List.of("ACTIVE,ACTIVE", "ACTIVE,ACTIVE"), sessions.withAuthenticatedRead(aminata.token, aminata.client, s -> {
                String before = jdbc.queryForObject(statuses, String.class, gate);
                try {
                    other.submit(() -> jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, brice.account.toString()))
                            .get(5, TimeUnit.SECONDS);
                } catch (Exception failed) { throw new IllegalStateException(failed); }
                return List.of(before, jdbc.queryForObject(statuses, String.class, gate));
            }));
        } finally { other.shutdownNow(); }
        assertTrue(jdbc.queryForObject(statuses, String.class, gate).contains("DISABLED"));
    }

    // ---- Many people at once ----

    /**
     * Six clients look for a car at the same moment, three drivers refresh, send their position and accept all they are
     * offered: a car takes one ride at a time, a client gets one car, and nobody meets an error.
     */
    @Test void manyPeopleAtOnceNeverShareACarByMistake() throws Exception {
        List<Login> drivers = List.of(driver(phone(10), "CE 655-AB"), driver(phone(11), "CE 656-AB"), driver(phone(12), "CE 657-AB"));
        List<Login> clients = new ArrayList<>();
        for (int i = 0; i < 6; i++) clients.add(login(phone(20 + i)));
        for (Login d : drivers) rides.presence(d.token, d.client, true, CENTRE);
        List<UUID> quoted = new ArrayList<>();
        for (Login c : clients) quoted.add(quotes.create(c.token, c.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId());
        List<String> errors = new java.util.concurrent.CopyOnWriteArrayList<>();
        CountDownLatch go = new CountDownLatch(1), full = new CountDownLatch(drivers.size());
        long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(40);
        ExecutorService phones = Executors.newFixedThreadPool(12);
        try {
            List<Future<?>> running = new ArrayList<>();
            for (int i = 0; i < clients.size(); i++) {
                Login c = clients.get(i); UUID quote = quoted.get(i);
                running.add(phones.submit(() -> {
                    go.await();
                    UUID search = rides.search(c.token, c.client, UUID.randomUUID(), quote).searchId();
                    while (full.getCount() > 0 && System.nanoTime() < until) { rides.readSearch(c.token, c.client, search); rides.activeRide(c.token, c.client); }
                    return null;
                }));
            }
            for (Login d : drivers) {
                running.add(phones.submit(() -> {
                    go.await();
                    boolean taken = false;
                    while (full.getCount() > 0 && System.nanoTime() < until) {
                        for (var p : rides.proposals(d.token, d.client)) {
                            try { rides.respond(d.token, d.client, p.proposalId(), true); }
                            catch (RideException late) {
                                if (late.code() == RideException.Code.SERVICE_UNAVAILABLE) throw late;
                                // The car is taken: the client goes to the next one.
                                if (late.code() == RideException.Code.CAR_BUSY) rides.respond(d.token, d.client, p.proposalId(), false);
                            }
                        }
                        if (!taken && !rides.driverRides(d.token, d.client).isEmpty()) { taken = true; full.countDown(); }
                    }
                    return null;
                }));
                running.add(phones.submit(() -> {
                    go.await();
                    while (full.getCount() > 0 && System.nanoTime() < until) rides.presence(d.token, d.client, true, CENTRE);
                    return null;
                }));
            }
            go.countDown();
            for (Future<?> one : running) {
                try { one.get(60, TimeUnit.SECONDS); } catch (java.util.concurrent.ExecutionException failed) { errors.add(String.valueOf(failed.getCause())); }
            }
        } finally { phones.shutdownNow(); }
        assertEquals(List.of(), errors);
        assertEquals(3, count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND active_marker=1"), "each car has a ride");
        assertEquals(3, count("SELECT COUNT(DISTINCT driver_account_id) FROM ride_reservation WHERE gate_hash=? AND active_marker=1"), "one ride per car");
        assertEquals(3, count("SELECT COUNT(DISTINCT client_account_id) FROM ride_reservation WHERE gate_hash=? AND active_marker=1"), "one car per client");
    }

    /** Six clients on his way, three shared seats (30 December 2026), every answer sent at the same moment: three are taken, never four. */
    @Test void aSharedCarIsFilledToItsLastSeatAndNoFurther() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB");
        rides.presence(jean.token, jean.client, true, CENTRE, THERE);
        for (int i = 0; i < 6; i++) search(login(phone(20 + i)), 1);
        var proposals = rides.proposals(jean.token, jean.client);
        assertEquals(6, proposals.size());
        CountDownLatch go = new CountDownLatch(1);
        ExecutorService phones = Executors.newFixedThreadPool(8);
        try {
            List<Future<String>> answers = new ArrayList<>();
            for (var p : proposals) {
                answers.add(phones.submit(() -> {
                    go.await();
                    try { rides.respond(jean.token, jean.client, p.proposalId(), true); return "taken"; }
                    catch (RideException full) { return full.code().name(); }
                }));
            }
            Future<?> reading = phones.submit(() -> {
                go.await();
                for (int i = 0; i < 20; i++) {
                    int seats = rides.driverRides(jean.token, jean.client).stream().mapToInt(r -> r.seats()).sum();
                    assertTrue(seats <= 3, "a screen never shows four");
                    rides.presence(jean.token, jean.client, true, CENTRE, THERE);
                }
                return null;
            });
            go.countDown();
            List<String> said = new ArrayList<>();
            for (Future<String> one : answers) said.add(one.get(20, TimeUnit.SECONDS));
            reading.get(20, TimeUnit.SECONDS);
            assertEquals(3, said.stream().filter("taken"::equals).count(), said.toString());
            assertEquals(3, said.stream().filter("CAR_BUSY"::equals).count(), said.toString());
        } finally { phones.shutdownNow(); }
        assertEquals(3, count("SELECT SUM(seats) FROM ride_reservation WHERE gate_hash=? AND active_marker=1"));
    }

    // ---- What changed is told to the phones (founder, 15 December 2026: « Oui, après l'installation ») ----

    /** What each phone has heard so far: {@link #told} gives the parts of the screen to read again since the last time. */
    private final Map<UUID, String> marks = new ConcurrentHashMap<>();
    private Set<Part> told(Login who) {
        List<ScreenSignals.News> heard = new ArrayList<>();
        var waiting = signals.listen(who.account, marks.get(who.account), heard::add, heard::add);
        if (waiting != null) { assertTrue(waiting.leave()); return Set.of(); }
        marks.put(who.account, heard.getFirst().next());
        return heard.getFirst().parts();
    }

    @Test void theDriverIsToldOfAProposalAndTheClientOfTheAnswer() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB"), aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE);
        for (Login one : List.of(jean, paul, aminata)) told(one);
        UUID search = search(aminata, 1);
        assertEquals(Set.of(Part.PROPOSALS), told(jean));
        assertEquals(Set.of(), told(aminata), "her own phone has the answer already");
        assertEquals(Set.of(), told(paul), "a driver who is offered nothing hears nothing");
        rides.readSearch(aminata.token, aminata.client, search);
        assertEquals(Set.of(), told(jean), "reading the search again proposes nothing new");
        rides.respond(jean.token, jean.client, rides.proposals(jean.token, jean.client).getFirst().proposalId(), false);
        assertEquals(Set.of(Part.RIDES), told(aminata), "refused: her phone asks for the next driver at once");
        rides.presence(paul.token, paul.client, true, CENTRE);
        rides.readSearch(aminata.token, aminata.client, search);
        assertEquals(Set.of(Part.PROPOSALS), told(paul));
        rides.respond(paul.token, paul.client, rides.proposals(paul.token, paul.client).getFirst().proposalId(), true);
        assertEquals(Set.of(Part.RIDES), told(aminata));
        assertEquals(Set.of(Part.RIDES), told(paul), "his other phone too");
        assertEquals(Set.of(), told(jean));
    }

    @Test void aDriverIsToldWhenTheClientGivesUpOrAsksForSomethingElse() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE);
        UUID search = search(aminata, 1);
        told(jean);
        rides.cancelSearch(aminata.token, aminata.client, search);
        assertEquals(Set.of(Part.PROPOSALS), told(jean));
        assertEquals(List.of(), rides.proposals(jean.token, jean.client));
        rides.cancelSearch(aminata.token, aminata.client, search);
        assertEquals(Set.of(), told(jean), "cancelled once");
        clock.advance(61);
        rides.presence(jean.token, jean.client, true, CENTRE);
        UUID second = search(aminata, 1);
        assertEquals(Set.of(Part.PROPOSALS), told(jean));
        // The driver's answer has run out, the search goes on: he has no card any more, nothing to tell him.
        clock.advance(31);
        rides.cancelSearch(aminata.token, aminata.client, second);
        assertEquals(Set.of(), told(jean));
    }

    @Test void bothPartiesAreToldOfEachStepOfTheirRide() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20)), brice = login(phone(21));
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        for (Login one : List.of(jean, aminata, brice)) told(one);
        fund(aminata, 100_000);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        assertEquals(Set.of(Part.RIDES), told(jean), "paid");
        assertEquals(Set.of(Part.RIDES), told(aminata));
        for (String step : List.of("arrive", "board", "finish")) {
            String code = "board".equals(step) ? rides.ride(aminata.token, aminata.client, ride).boardingCode() : null;
            rides.driverAction(jean.token, jean.client, ride, step, code);
            assertEquals(Set.of(Part.RIDES), told(aminata), step);
            assertEquals(Set.of(Part.RIDES), told(jean), step);
        }
        rides.answerArrival(aminata.token, aminata.client, ride, true);
        assertEquals(Set.of(Part.RIDES), told(jean), "his share is paid: his screen says it without a touch");
        assertEquals(Set.of(Part.RIDES), told(aminata), "and the money leaves hers");
        assertEquals(Set.of(), told(brice), "nobody else");
        // A step asked again changes nothing, a wrong code neither.
        rides.driverAction(jean.token, jean.client, ride, "finish", null);
        assertEquals(Set.of(), told(aminata));
    }

    @Test void bothPartiesAreToldWhenARideEndsOtherwise() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        UUID first = accepted(aminata, jean, Mode.SHARED, 1);
        told(jean); told(aminata);
        rides.cancelByClient(aminata.token, aminata.client, first);
        assertEquals(Set.of(Part.RIDES), told(jean));
        clock.advance(61);
        UUID second = accepted(aminata, jean, Mode.SHARED, 1);
        told(jean); told(aminata);
        rides.driverAction(jean.token, jean.client, second, "cancel", null);
        assertEquals(Set.of(Part.RIDES), told(aminata));
        clock.advance(61);
        accepted(aminata, jean, Mode.SHARED, 1);
        told(jean); told(aminata);
        assertEquals(0, rides.endUnpaidRides());
        assertEquals(Set.of(), told(aminata));
        clock.advance(181);
        assertEquals(1, rides.endUnpaidRides());
        assertEquals(Set.of(Part.RIDES), told(aminata), "nobody paid in time");
        assertEquals(Set.of(Part.RIDES), told(jean));
    }

    /** A ride nobody closes is ended by the server two hours later: the two phones show it at once, as when somebody touches a button. */
    @Test void bothPartiesAreToldOfARideTheServerEndsByItself() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20)), paul = driver(phone(11), "CE 656-AB"), brice = login(phone(21));
        UUID left = accepted(aminata, jean, Mode.SHARED, 1);
        fund(aminata, 100_000);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", left, "credit", null, null).applied());
        rides.driverAction(jean.token, jean.client, left, "arrive", null);
        rides.driverAction(jean.token, jean.client, left, "board", rides.ride(aminata.token, aminata.client, left).boardingCode());
        rides.presence(jean.token, jean.client, false, null);
        UUID never = accepted(brice, paul, Mode.SHARED, 1);
        fund(brice, 100_000);
        assertTrue(pay.pay(brice.token, brice.client, UUID.randomUUID(), "ride", never, "credit", null, null).applied());
        for (Login one : List.of(jean, aminata, paul, brice)) told(one);
        clock.advance(8_400);
        var closed = rides.closeForgotten(clock.instant());
        assertEquals(List.of(1, 1), List.of(closed.finished(), closed.refunded()), closed.toString());
        for (Login one : List.of(jean, aminata)) assertEquals(Set.of(Part.RIDES), told(one), "finished by the server");
        for (Login one : List.of(paul, brice)) assertEquals(Set.of(Part.RIDES), told(one), "refunded by the server");
        rides.closeForgotten(clock.instant());
        for (Login one : List.of(jean, aminata, paul, brice)) assertEquals(Set.of(), told(one), "once");
    }

    @Test void aMessageAndAMeetingPointAreToldToTheOther() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        var chat = new RideChatService(sessions, jdbc, new PrivateFileStore(storage, keys[7], keys[8], "cle-1", new SecureRandom()), crypto());
        chat.useSignals(signals);
        UUID ride = accepted(aminata, jean, Mode.SHARED, 1);
        told(jean); told(aminata);
        UUID key = UUID.randomUUID();
        chat.send(aminata.token, aminata.client, ride, key, "Je suis devant la pharmacie");
        assertEquals(Set.of(Part.RIDES), told(jean));
        chat.send(aminata.token, aminata.client, ride, key, "Je suis devant la pharmacie");
        assertEquals(Set.of(), told(jean), "the same message sent again");
        chat.sendPhoto(jean.token, jean.client, ride, UUID.randomUUID(), "image/jpeg", jpeg);
        assertEquals(Set.of(Part.RIDES), told(aminata));
        GeoPoint corner = new GeoPoint(new BigDecimal("3.8485"), new BigDecimal("11.5025"));
        rides.proposeMeetingPoint(aminata.token, aminata.client, ride, corner);
        assertEquals(Set.of(Part.RIDES), told(jean));
        rides.answerMeetingPoint(jean.token, jean.client, ride, true, corner);
        assertEquals(Set.of(Part.RIDES), told(aminata));
    }

    /** The client follows the car on her map: told when it has moved, not while it waits at a red light. */
    @Test void theClientIsToldWhenHerCarMoves() {
        Login jean = driver(phone(10), "CE 655-AB"), paul = driver(phone(11), "CE 656-AB"), aminata = login(phone(20));
        accepted(aminata, jean, Mode.SHARED, 1);
        told(aminata); told(jean);
        rides.presence(jean.token, jean.client, true, CENTRE);
        assertEquals(Set.of(), told(aminata), "the same place");
        GeoPoint further = new GeoPoint(new BigDecimal("3.8484"), new BigDecimal("11.502"));
        rides.presence(jean.token, jean.client, true, further);
        assertEquals(Set.of(Part.RIDES), told(aminata));
        assertEquals(Set.of(), told(jean), "his own phone knows where it is");
        rides.presence(paul.token, paul.client, true, further);
        assertEquals(Set.of(), told(aminata), "a car that is not hers");
    }

    @Test void nothingIsToldWhenTheRequestIsUndone() {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE);
        search(aminata, 1);
        var proposal = rides.proposals(jean.token, jean.client).getFirst();
        told(jean); told(aminata);
        assertThrows(IllegalStateException.class, () -> new TransactionTemplate(manager).execute(status -> {
            signals.changedOnceKept(aminata.account, Part.RIDES);
            throw new IllegalStateException("undone");
        }));
        assertEquals(Set.of(), told(aminata));
        // His last position is too old: the answer is refused, and nobody is told anything.
        jdbc.update("UPDATE driver_presence SET position_at=? WHERE gate_hash=? AND account_id=?", sql(clock.instant().minusSeconds(120)), gate, jean.account.toString());
        assertThrows(RideException.class, () -> rides.respond(jean.token, jean.client, proposal.proposalId(), true));
        assertEquals(Set.of(), told(aminata));
        assertEquals(Set.of(), told(jean));
    }

    /** What a phone hears is already there when it reads: the signal leaves after the change is kept. */
    @Test void thePhoneThatReadsAtOnceSeesTheChange() throws Exception {
        Login jean = driver(phone(10), "CE 655-AB"), aminata = login(phone(20));
        rides.presence(jean.token, jean.client, true, CENTRE);
        told(jean);
        var seen = new java.util.concurrent.ArrayBlockingQueue<Integer>(1);
        ExecutorService phone = Executors.newSingleThreadExecutor();
        try {
            assertNotNull(signals.listen(jean.account, marks.get(jean.account), news -> fail("nothing new yet"),
                    news -> phone.submit(() -> seen.add(rides.proposals(jean.token, jean.client).size()))));
            search(aminata, 1);
            assertEquals(1, seen.poll(5, TimeUnit.SECONDS));
        } finally { phone.shutdownNow(); }
    }

    /** Checked when a phone asks, and again before it hears something. */
    @Test void aSessionEndedExpiredOrSuspendedHearsNothingMore() {
        Login aminata = login(phone(20)), brice = login(phone(21)), chantal = login(phone(22));
        var opened = List.of(aminata, brice, chantal).stream().map(one -> sessions.withAuthenticatedRead(one.token, one.client, session -> session)).toList();
        for (var one : opened) assertTrue(sessions.stillOpen(one));
        sessions.revoke(aminata.token, aminata.client);
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, brice.account.toString());
        assertFalse(sessions.stillOpen(opened.get(0)), "signed out");
        assertFalse(sessions.stillOpen(opened.get(1)), "suspended");
        assertTrue(sessions.stillOpen(opened.get(2)));
        Instant before = seen(chantal);
        clock.advance(1799);
        assertTrue(sessions.stillOpen(opened.get(2)));
        assertEquals(before, seen(chantal), "asking renews nothing");
        clock.advance(1);
        assertFalse(sessions.stillOpen(opened.get(2)), "idle for too long");
        // A session of one account never answers for another.
        assertFalse(sessions.stillOpen(new PersistentSessionService.AuthenticatedSession(aminata.account, opened.get(2).sessionId(),
                opened.get(2).absoluteExpiresAt(), opened.get(2).idleExpiresAt(), opened.get(2).serverTime())));
    }

    /** The rides served from another access to the same database. */
    private PersistentRideService service(javax.sql.DataSource source) {
        var random = new SecureRandom();
        var other = new JdbcTemplate(source); other.setQueryTimeout(5);
        var server = new PersistentSessionService(other, new DataSourceTransactionManager(source), new PersistedOtpProofVerifier(other,
                new OtpCrypto(keys[0], keys[1], random), clock), new SessionCrypto(keys[2], random),
                new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(other);
        var drivers = new PersistentDriverApplicationService(server, other, new DataSourceTransactionManager(source),
                new AdmissionCrypto(keys[5], keys[6], "cle-1", random), Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        return new PersistentRideService(server, other, drivers, new PersistentQuoteService(server, other, new ProfileCrypto(keys[9], keys[10], "cle-1", random),
                fares, "launch-v1", (a, b) -> new BigDecimal("3000"), com.waka.geo.CircleServiceArea.LAUNCH, clock), fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
    }
    private UUID search(Login client, int seats) {
        var quote = quotes.create(client.token, client.client, UUID.randomUUID(), Mode.SHARED, seats, CENTRE, THERE);
        return rides.search(client.token, client.client, UUID.randomUUID(), quote.quoteId()).searchId();
    }
    /** Online or not, and the time of the position kept. */
    private String presence(Login driver) {
        return jdbc.queryForObject("SELECT CONCAT(online,':',COALESCE(position_at,'null')) FROM driver_presence WHERE gate_hash=? AND account_id=?",
                String.class, gate, driver.account.toString());
    }
    private int count(String sql) { return jdbc.queryForObject(sql, Integer.class, gate); }
    private Instant seen(Login who) {
        return jdbc.queryForObject("SELECT last_seen_at FROM identity_session WHERE gate_hash=? AND account_id=?", LocalDateTime.class,
                gate, who.account.toString()).toInstant(ZoneOffset.UTC);
    }
    private static void assertInvalid(org.junit.jupiter.api.function.Executable read, String why) {
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class, read, why).code(), why);
    }
    private String state(UUID ride) {
        return jdbc.queryForObject("SELECT state FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString());
    }
    private ProfileCrypto crypto() { return new ProfileCrypto(keys[9], keys[10], "cle-1", new SecureRandom()); }

    // ---- Helpers ----

    private UUID accepted(Login rider, Login driver, Mode mode, int seats) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), mode, seats, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        return rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
    }
    private UUID boarded(Login rider, Login driver, Mode mode, int seats) {
        UUID id = accepted(rider, driver, mode, seats);
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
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
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }
    private static String phone(int n) { return "+23767" + String.format("%07d", 1_000_000 + n); }
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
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
