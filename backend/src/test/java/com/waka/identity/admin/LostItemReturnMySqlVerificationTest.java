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
import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.LostItemReturns;
import com.waka.mobility.incident.LostItemReturns.AdminReturn;
import com.waka.mobility.incident.LostItemReturns.ReturnView;
import com.waka.mobility.incident.ReturnException;
import com.waka.mobility.incident.ReturnException.Code;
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
 * K116 (founder, 31 December 2026): the paid return of something forgotten in the car, on the real MySQL. « Tout le trajet pour revenir
 * déposer son colis est aux frais du client […] c'est l'application qui va se charger de calculer »: the VIP price, one way, frozen by
 * the server; the money kept until the driver types the client's code; where he is shown only while he comes back, once it is paid.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class LostItemReturnMySqlVerificationTest {
    /** Each person signs in from their own phone (client instance). */
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    /** Where the driver found it, where the client waits, and a third place. */
    private static final GeoPoint ELSEWHERE = new GeoPoint(new BigDecimal("3.881234"), new BigDecimal("11.547891"));
    private static final GeoPoint HOME = new GeoPoint(new BigDecimal("3.835217"), new BigDecimal("11.489463"));
    private static final GeoPoint FURTHER = new GeoPoint(new BigDecimal("3.8215"), new BigDecimal("11.5305"));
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
    private LostItemReturns returns;
    /** What the maps answer, and every trip they were asked for. */
    private volatile int metres = 4_500;
    private final java.util.concurrent.atomic.AtomicInteger secondsOfTheTrip = new java.util.concurrent.atomic.AtomicInteger(600);
    private final List<List<GeoPoint>> routed = new CopyOnWriteArrayList<>();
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
        keys = new byte[28][32];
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
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, "launch-v11",
                new com.waka.geo.RouteDistanceProvider() {
                    @Override public BigDecimal roadDistanceMetres(GeoPoint a, GeoPoint b) { return roadRoute(a, b).metres(); }
                    @Override public RoadRoute roadRoute(GeoPoint a, GeoPoint b) {
                        routed.add(List.of(a, b));
                        return new RoadRoute(BigDecimal.valueOf(metres), null, secondsOfTheTrip.get());
                    }
                }, com.waka.geo.ServedAreas.LAUNCH, clock);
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
        rides.clientsSeeRoadsOf(stops -> "road");
        returns = new LostItemReturns(sessions, admin, jdbc, quotes, rides, incidents, new ProfileCrypto(keys[25], keys[26], "cle-1", random), random);
        returns.useAlerts(alerts);
        incidents.useAnswerAlerts(alerts.answers());
        pay.useServicePaid((purpose, id) -> {
            if ("ride".equals(purpose)) rides.paid(id);
            else if ("voyage".equals(purpose)) voyages.paid(id);
            else if ("return".equals(purpose)) returns.paid(id);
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
                for (String table : List.of("driver_piece_review", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "lost_item_return", "refund_request", "incident_message", "incident", "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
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

    // ---- The whole way ----

    /** « Tout le trajet pour revenir déposer son colis est aux frais du client […] il va juste payer » : 4.5 km, 900 F, 765 F for the driver. */
    @Test void theClientPaysAndTheDriverIsPaidWithTheCode() throws Exception {
        Trip t = left();
        ReturnView asked = only(t.aminata);
        assertEquals(List.of("asked", "client", "ride", t.ride), List.of(asked.state(), asked.viewerRole(), asked.reservationKind(), asked.reservationId()));
        assertEquals(t.incident, asked.incidentId());
        assertEquals("driver", only(t.paul).viewerRole());
        assertEquals(1, told(t.paul).stream().filter(a -> a.startsWith("report_answer")).count(), told(t.paul).toString());
        pushes.clear();

        paulIsAt(t.paul, THERE);
        assertEquals("found", returns.answer(t.paul.token, t.paul.client, t.id, true, ELSEWHERE).state());
        assertEquals(List.of("lost_item_return | Ton chauffeur a ton objet | Choisis où le récupérer et vois le prix du retour dans Ouimoon."), told(t.aminata));
        ReturnView found = look(t.aminata, t.id);
        assertEquals(3, found.placesLeft());
        assertNull(found.priceXaf());

        ReturnView priced = price(t, HOME);
        assertEquals(List.of(ELSEWHERE, HOME), routed.getLast(), "from where his phone was when he found it");
        assertEquals(List.of("priced", 900L, 5, 10, 2), List.of(priced.state(), priced.priceXaf(), priced.distanceKm(), priced.minutes(), priced.placesLeft()));
        assertEquals(clock.instant().plus(Duration.ofMinutes(10)), priced.priceExpiresAt());
        assertEquals(HOME, priced.place());
        assertEquals(false, priced.afterCurrentRide());
        assertEquals(List.of(900L, 135L, 765L), jdbc.queryForObject("SELECT price_xaf,commission_xaf,driver_xaf FROM lost_item_return WHERE gate_hash=? AND id=?",
                (rs, n) -> List.of(rs.getLong(1), rs.getLong(2), rs.getLong(3)), gate, t.id.toString()));

        pushes.clear();
        long before = credit(t.aminata), gained = earnings(t.paul), ours = revenue();
        assertTrue(paid(t).applied());
        assertEquals(before - 900, credit(t.aminata));
        assertEquals(900, heldFor(t.id));
        assertEquals(gained, earnings(t.paul), "nothing for him before the object is handed over");
        assertEquals(one("return", t.id, 900, "paid"), kept(t.aminata));
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(t.paul));
        assertEquals(List.of("return_paid | Ton client a payé ton retour | Tu gagnes 765 F dès qu’il te donne son code. Tu peux partir maintenant."), told(t.paul));
        ReturnView his = look(t.paul, t.id);
        assertEquals(List.of("paid", 765L, HOME, 10), List.of(his.state(), his.driverXaf(), his.place(), his.codeTriesLeft()));
        assertNull(his.priceXaf());
        assertNull(his.code());
        String code = look(t.aminata, t.id).code();
        assertTrue(code.matches("[0-9]{6}"));
        assertNull(look(t.aminata, t.id).driverPosition(), "paid, but he has not left yet");

        paulIsAt(t.paul, ELSEWHERE);
        assertEquals("on_way", drive(t, "leave", null).state());
        assertEquals(ELSEWHERE, look(t.aminata, t.id).driverPosition(), "« Seulement pendant le retour »");
        assertEquals("road", returns.driverWay(t.aminata.token, t.aminata.client, t.id).path());
        paulIsAt(t.paul, HOME);
        assertEquals(clock.instant().plus(Duration.ofMinutes(10)), drive(t, "arrive", null).waitUntil());
        assertEquals(HOME, look(t.aminata, t.id).driverPosition());
        assertEquals("delivered", drive(t, "hand_over", code).state());
        assertEquals(gained + 765, earnings(t.paul));
        assertEquals(ours + 135, revenue());
        assertEquals(0, heldFor(t.id));
        assertEquals(List.of("earn:" + t.paul.account + "=765", "waka:revenue=135"), released(t.id));
        ReturnView over = look(t.aminata, t.id);
        assertEquals("code", over.endedBy());
        for (Object gone : new Object[] { over.place(), over.code(), over.driverPosition(), over.waitUntil() }) assertNull(gone);
        assertNothingKeptOfThePlaces(t.id);
        assertEquals(new PaymentService.HeldView(0, List.of()), kept(t.aminata));
        assertEquals(List.of("lost_item_return | Objet remis, merci | Tes 765 F sont dans tes gains."), told(t.paul).subList(1, 2));
        assertEquals(List.of("return_coming", "return_coming", "lost_item_return"), pushes.stream().filter(p -> p.phone().equals(device(t.aminata))).map(Push::kind).toList());

        // Once handed over, the same trip never opens a second one.
        report(t.aminata, t.ride, "lost_item");
        assertEquals(1, count("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=?"));
        assertEquals("delivered", drive(t, "hand_over", code).state(), "typed again: nothing more");
        assertEquals(gained + 765, earnings(t.paul));
        assertNoMoneyInHolds();
    }

    // ---- Rights ----

    @Test void nobodyElseReadsOrTouchesAReturnAndEachKeepsToHisOwnPart() {
        Trip t = left();
        Login samuel = driver(phone(11), "CE 802-CD"), sandrine = login(phone(21));
        found(t);
        price(t, HOME);
        for (Login other : List.of(samuel, sandrine)) {
            assertEquals(List.of(), returns.mine(other.token, other.client));
            assertRefused(Code.NOT_FOUND, () -> look(other, t.id));
            assertRefused(Code.NOT_FOUND, () -> returns.answer(other.token, other.client, t.id, false, null));
            assertRefused(Code.NOT_FOUND, () -> returns.price(other.token, other.client, t.id, THERE));
            assertRefused(Code.NOT_FOUND, () -> returns.driverWay(other.token, other.client, t.id));
            for (String action : List.of("leave", "arrive", "give_up", "client_absent", "problem")) {
                assertRefused(Code.NOT_FOUND, () -> returns.driverAction(other.token, other.client, t.id, action, null));
            }
            assertRefused(Code.NOT_FOUND, () -> returns.driverAction(other.token, other.client, t.id, "hand_over", "123456"));
            for (String action : List.of("cancel", "problem")) assertRefused(Code.NOT_FOUND, () -> returns.clientAction(other.token, other.client, t.id, action));
            fund(other, 5_000);
            assertEquals(payRefused(other, UUID.randomUUID()), payRefused(other, t.id), "as one that does not exist");
            assertEquals(5_000, credit(other));
        }
        // The driver is not the client, nor the client the driver.
        fund(t.paul, 5_000);
        assertEquals(payRefused(t.paul, UUID.randomUUID()), payRefused(t.paul, t.id));
        assertRefused(Code.NOT_FOUND, () -> returns.price(t.paul.token, t.paul.client, t.id, THERE));
        assertRefused(Code.NOT_FOUND, () -> returns.driverWay(t.paul.token, t.paul.client, t.id));
        assertRefused(Code.NOT_FOUND, () -> returns.clientAction(t.paul.token, t.paul.client, t.id, "cancel"));
        assertRefused(Code.NOT_FOUND, () -> returns.answer(t.aminata.token, t.aminata.client, t.id, false, null));
        paid(t);
        for (String action : List.of("leave", "arrive", "give_up", "problem")) assertRefused(Code.NOT_FOUND, () -> returns.driverAction(t.aminata.token, t.aminata.client, t.id, action, null));
        assertRefused(Code.NOT_FOUND, () -> returns.driverAction(t.aminata.token, t.aminata.client, t.id, "hand_over", look(t.aminata, t.id).code()));
        assertEquals("paid", look(t.aminata, t.id).state());
        assertEquals(900, heldFor(t.id));
        // Without the assistance's session, nothing of the team's side.
        for (Login other : List.of(samuel, t.aminata, t.paul)) {
            char[] none = "A".repeat(43).toCharArray();
            assertThrows(AdminException.class, () -> returns.followed(other.token, other.client, none));
            assertThrows(AdminException.class, () -> returns.decide(other.token, other.client, none, t.id, "client", "AGREED_BY_PHONE"));
        }
    }

    // ---- Where the driver is ----

    /** « Seulement pendant le retour »: not a coordinate, not the code, not the exact distance before the payment. */
    @Test void beforeThePaymentNothingSaysWhereTheDriverIs() {
        Trip t = left();
        paulIsAt(t.paul, ELSEWHERE);
        var words = new ArrayList<String>();
        words.add(json(look(t.aminata, t.id)));
        found(t);
        words.add(json(look(t.aminata, t.id)));
        roadIs(4_449);
        secondsOfTheTrip.set(601);
        words.add(json(price(t, HOME)));
        words.add(json(returns.mine(t.aminata.token, t.aminata.client)));
        for (String text : words) {
            for (String secret : List.of("driverPosition", ELSEWHERE.latitude().toPlainString(), ELSEWHERE.longitude().toPlainString(), "\"code\"", "4449", "601", "start", "driverXaf")) {
                assertFalse(text.contains(secret), secret);
            }
        }
        ReturnView priced = look(t.aminata, t.id);
        assertEquals(List.of(4, 15), List.of(priced.distanceKm(), priced.minutes()), "to the kilometre, and by five minutes");
        assertNull(returns.driverWay(t.aminata.token, t.aminata.client, t.id).path());
        // The driver learns neither the place nor the price before it is paid.
        String his = json(look(t.paul, t.id));
        for (String secret : List.of("place", HOME.latitude().toPlainString(), "priceXaf", "driverXaf", "distanceKm", "code")) assertFalse(his.contains(secret), secret);
        // Nor does the assistance ever read a place or the code.
        String team = json(returns.followed(agent.token, agent.client, adminToken));
        for (String secret : List.of("latitude", HOME.latitude().toPlainString(), ELSEWHERE.latitude().toPlainString(), "\"code\"", t.aminata.account.toString(), t.paul.account.toString())) {
            assertFalse(team.contains(secret), secret);
        }
        // Encrypted in the base too.
        byte[] kept = jdbc.queryForObject("SELECT CONCAT(start_cipher,place_cipher) FROM lost_item_return WHERE gate_hash=?", byte[].class, gate);
        assertFalse(new String(kept, java.nio.charset.StandardCharsets.ISO_8859_1).contains(ELSEWHERE.latitude().toPlainString()));
        paid(t);
        assertNull(look(t.aminata, t.id).driverPosition(), "paid, he has not left");
        drive(t, "leave", null);
        assertEquals(ELSEWHERE, look(t.aminata, t.id).driverPosition());
        drive(t, "problem", null);
        assertNull(look(t.aminata, t.id).driverPosition(), "no longer coming");
        assertNull(returns.driverWay(t.aminata.token, t.aminata.client, t.id).path());
    }

    /** Three places, and no more, tell nobody where he is; the start never follows his phone. */
    @Test void threePlacesAtMostAndTheStartNeverFollowsHim() {
        Trip t = left();
        paulIsAt(t.paul, ELSEWHERE);
        found(t);
        paulIsAt(t.paul, THERE);
        for (GeoPoint place : List.of(HOME, CENTRE, FURTHER)) {
            price(t, place);
            assertEquals(ELSEWHERE, routed.getLast().getFirst(), "where he was when he answered, not where he drives");
        }
        assertEquals(0, look(t.aminata, t.id).placesLeft());
        int measured = routed.size();
        assertRefused(Code.TOO_MANY_PLACES, () -> price(t, new GeoPoint(new BigDecimal("3.861"), new BigDecimal("11.511"))));
        assertEquals(FURTHER, look(t.aminata, t.id).place(), "the last price still holds");
        price(t, HOME);
        price(t, CENTRE);
        price(t, HOME);
        assertRefused(Code.TOO_MANY_PRICES, () -> price(t, CENTRE));
        assertEquals(6, count("SELECT pricings FROM lost_item_return WHERE gate_hash=?"));
        assertTrue(routed.size() - measured <= 3);
        // « Je ne l'ai pas trouvé » then found again elsewhere: another answer, three places again.
        returns.answer(t.paul.token, t.paul.client, t.id, false, null);
        assertEquals("not_found", look(t.aminata, t.id).state());
        assertRefused(Code.RETURN_CHANGED, () -> price(t, HOME));
        assertNothingKeptOfThePlaces(t.id);
        found(t);
        assertEquals(3, look(t.aminata, t.id).placesLeft());
    }

    // ---- The price ----

    @Test void thePriceIsTheServersFrozenTenMinutesThenAskedAgain() {
        Trip t = left();
        found(t);
        ReturnView first = price(t, HOME);
        clock.advance(300);
        roadIs(9_000);
        ReturnView again = price(t, HOME);
        assertEquals(List.of(900L, first.priceExpiresAt()), List.of(again.priceXaf(), again.priceExpiresAt()), "the same place: the same price, no longer");
        assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(t.aminata.token, t.aminata.client, UUID.randomUUID(), "return", t.id, "credit", null, 100), "no amount from a phone");
        clock.advance(300);
        ReturnView late = look(t.aminata, t.id);
        assertEquals("found", late.state());
        assertNull(late.priceXaf());
        assertNotNull(payRefused(t.aminata, t.id), "a price that has run out is not paid");
        assertEquals(0, heldFor(t.id));
        ReturnView fresh = price(t, HOME);
        assertNotEquals(900L, fresh.priceXaf());
        long before = credit(t.aminata);
        assertTrue(paid(t).applied());
        assertEquals(before - fresh.priceXaf(), credit(t.aminata));
        assertRefused(Code.RETURN_CHANGED, () -> price(t, CENTRE));
        assertRefused(Code.RETURN_CHANGED, () -> returns.answer(t.paul.token, t.paul.client, t.id, false, null));
        assertNotNull(payRefused(t.aminata, t.id), "paid once");
        assertEquals(before - fresh.priceXaf(), credit(t.aminata));
    }

    /** The grid in force (launch-v11), then the same pace beyond 60 km: « Calculer le prix quand même ». */
    @Test void thePriceFollowsTheGridAndGoesOnBeyondSixtyKilometres() {
        Trip t = left();
        found(t);
        long[][] expected = { { 0, 700, 105, 595 }, { 4_500, 900, 135, 765 }, { 60_000, 8_550, -1, -1 }, { 60_500, 8_550, -1, -1 }, { 60_800, 8_700, -1, -1 }, { 120_000, 16_650, -1, -1 } };
        for (long[] line : expected) {
            roadIs((int) line[0]);
            jdbc.update("UPDATE lost_item_return SET pricings=0,price_expires_at=? WHERE gate_hash=? AND state='priced'", LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate);
            assertEquals(line[1], price(t, HOME).priceXaf(), line[0] + " m");
            var parts = jdbc.queryForMap("SELECT commission_xaf,driver_xaf FROM lost_item_return WHERE gate_hash=?", gate);
            long ours = ((Number) parts.get("commission_xaf")).longValue(), his = ((Number) parts.get("driver_xaf")).longValue();
            assertEquals(line[1], ours + his);
            assertTrue(his * 100 >= 85 * line[1] - 100, line[0] + " m: " + his);
            if (line[2] >= 0) assertEquals(List.of(line[2], line[3]), List.of(ours, his));
        }
        roadIs(2_000_001);
        jdbc.update("UPDATE lost_item_return SET price_expires_at=? WHERE gate_hash=?", LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate);
        assertEquals(com.waka.mobility.quote.QuoteException.Code.DISTANCE_OUT_OF_RANGE,
                assertThrows(com.waka.mobility.quote.QuoteException.class, () -> price(t, HOME)).code());
    }

    /** « Juste après sa course en cours »: the trip starts where that ride ends, and he leaves once it is over. */
    @Test void withARideUnderWayTheReturnStartsAtItsArrival() {
        Trip t = left();
        Login sandrine = login(phone(21)), marthe = login(phone(22));
        fund(sandrine, 10_000);
        fund(marthe, 10_000);
        UUID current = boarded(sandrine, t.paul);
        returns.answer(t.paul.token, t.paul.client, t.id, true, ELSEWHERE);
        ReturnView priced = price(t, HOME);
        assertEquals(THERE, routed.getLast().getFirst(), "the arrival of his ride, not his phone");
        assertEquals(true, priced.afterCurrentRide());
        pushes.clear();
        paid(t);
        assertTrue(told(t.paul).getFirst().endsWith("Pars juste après ta course en cours."));
        assertRefused(Code.RIDE_IN_PROGRESS, () -> drive(t, "leave", null));
        assertNull(look(t.aminata, t.id).driverPosition(), "somebody else is on board: his way stays theirs");
        end(t.paul, current, THERE);
        // Nobody else before the object is back.
        assertEquals(0, asked(marthe, t.paul), "paid");
        assertEquals("on_way", drive(t, "leave", null).state());
        assertEquals(0, asked(marthe, t.paul), "on his way");
        paulIsAt(t.paul, HOME);
        drive(t, "arrive", null);
        assertEquals(0, asked(marthe, t.paul), "there");
        drive(t, "hand_over", look(t.aminata, t.id).code());
        assertEquals(1, asked(marthe, t.paul), "handed over: he works again");
    }

    // ---- Again, and at the same time ----

    @Test void askedPaidGivenUpOrHandedOverAtTheSameTimeCountsOnce() throws Exception {
        Trip t = left();
        found(t);
        var both = together(() -> price(t, HOME).priceXaf(), () -> price(t, HOME).priceXaf(), () -> price(t, HOME).priceXaf());
        assertEquals(Set.of("900"), Set.copyOf(both));
        assertEquals(2, look(t.aminata, t.id).placesLeft());
        long before = credit(t.aminata);
        var paid = together(() -> paid(t).applied(), () -> paid(t).applied(), () -> paid(t).applied());
        assertTrue(paid.contains("true"));
        assertEquals(before - 900, credit(t.aminata), paid.toString());
        assertEquals(900, heldFor(t.id));
        UUID key = UUID.randomUUID();
        // Both give up in the same second: one refund.
        var ended = together(() -> drive(t, "give_up", null).state(), () -> returns.clientAction(t.aminata.token, t.aminata.client, t.id, "cancel").state(), () -> drive(t, "give_up", null).state());
        assertTrue(ended.contains("refunded"));
        assertEquals(before, credit(t.aminata), ended.toString());
        assertEquals(1, released(t.id).size());
        assertNoMoneyInHolds();

        ReturnView second = open(t);
        Trip u = new Trip(t.paul, t.aminata, t.ride, t.incident, second.returnId());
        assertEquals("asked", second.state());
        found(u);
        price(u, HOME);
        paid(u);
        drive(u, "leave", null);
        String code = look(u.aminata, u.id).code();
        long gained = earnings(u.paul);
        var handed = together(() -> drive(u, "hand_over", code).state(), () -> drive(u, "hand_over", code).state(),
                () -> returns.clientAction(u.aminata.token, u.aminata.client, u.id, "cancel").state(), () -> drive(u, "hand_over", code).state());
        assertTrue(handed.contains("delivered"), handed.toString());
        assertEquals(gained + 765, earnings(u.paul));
        assertEquals(before - 900, credit(u.aminata));
        assertNoMoneyInHolds();
    }

    // ---- The code ----

    @Test void tenWrongCodesThenTheAssistanceDecides() {
        Trip t = onHisWay();
        String right = look(t.aminata, t.id).code(), wrong = right.equals("111111") ? "222222" : "111111";
        for (String shape : new String[] { "12345", "1234567", "12345a", "", null }) {
            assertRefused(Code.INVALID_REQUEST, () -> drive(t, "hand_over", shape));
        }
        for (int left = 9; left >= 1; left--) {
            assertRefused(Code.WRONG_CODE, () -> drive(t, "hand_over", wrong));
            assertEquals(left, look(t.paul, t.id).codeTriesLeft());
        }
        pushes.clear();
        assertRefused(Code.CODE_LOCKED, () -> drive(t, "hand_over", wrong));
        assertRefused(Code.CODE_LOCKED, () -> drive(t, "hand_over", right));
        assertEquals("disputed", look(t.paul, t.id).state());
        assertNull(look(t.aminata, t.id).code());
        assertEquals(1, told(t.paul).size());
        assertEquals(1, told(t.aminata).size());
        assertEquals(900, heldFor(t.id));
        assertEquals(one("return", t.id, 900, "disputed"), kept(t.aminata));
        long gained = earnings(t.paul);
        AdminReturn decided = returns.decide(agent.token, agent.client, adminToken, t.id, "driver", "HANDED_OVER");
        assertEquals(List.of("delivered", 10, "code_locked", "assistance"), List.of(decided.state(), decided.codeFailures(), decided.disputeReason(), decided.endReason()));
        assertEquals(gained + 765, earnings(t.paul));
        assertEquals(List.of("ASSISTANCE", "HANDED_OVER", "TO_DRIVER"), jdbc.queryForObject("SELECT actor_scope,reason_code,outcome FROM audit_event WHERE object_ref=? AND event_type='LOST_ITEM_RETURN_DECIDED'",
                (rs, n) -> List.of(rs.getString(1), rs.getString(2), rs.getString(3)), t.id.toString()));
        for (String outcome : List.of("driver", "client")) {
            assertRefused(Code.RETURN_CHANGED, () -> returns.decide(agent.token, agent.client, adminToken, t.id, outcome, "HANDED_OVER"));
        }
        assertNoMoneyInHolds();
    }

    // ---- Given up, absent, a problem ----

    @Test void givenUpBeforeLeavingEverythingComesBackAndNeverAfter() {
        Trip t = left();
        found(t);
        long before = credit(t.aminata);
        price(t, HOME);
        paid(t);
        pushes.clear();
        assertEquals("refunded", drive(t, "give_up", null).state());
        assertEquals("driver", look(t.aminata, t.id).endedBy());
        assertEquals(before, credit(t.aminata));
        assertEquals(List.of("lost_item_return | Ton chauffeur ne peut pas revenir | Tes 900 F sont revenus sur ton crédit Ouimoon. L’assistance peut t’aider."), told(t.aminata));
        assertNothingKeptOfThePlaces(t.id);
        assertEquals("refunded", drive(t, "give_up", null).state());
        assertEquals(before, credit(t.aminata), "given back once");
        assertRefused(Code.RETURN_CHANGED, () -> drive(t, "leave", null));

        Trip u = new Trip(t.paul, t.aminata, t.ride, t.incident, open(t).returnId());
        found(u);
        price(u, HOME);
        paid(u);
        assertEquals("refunded", returns.clientAction(u.aminata.token, u.aminata.client, u.id, "cancel").state());
        assertEquals(before, credit(u.aminata));
        assertTrue(told(u.paul).getLast().startsWith("return_paid | Ton client a annulé ton retour"));

        Trip v = new Trip(t.paul, t.aminata, t.ride, t.incident, open(t).returnId());
        found(v);
        price(v, HOME);
        paid(v);
        drive(v, "leave", null);
        assertRefused(Code.RETURN_CHANGED, () -> drive(v, "give_up", null));
        assertRefused(Code.RETURN_CHANGED, () -> returns.clientAction(v.aminata.token, v.aminata.client, v.id, "cancel"));
        assertEquals(900, heldFor(v.id));
        assertEquals("disputed", returns.clientAction(v.aminata.token, v.aminata.client, v.id, "problem").state());
        assertRefused(Code.RETURN_CHANGED, () -> drive(v, "hand_over", "123456"));
        returns.decide(agent.token, agent.client, adminToken, v.id, "client", "NEVER_CAME");
        assertEquals(before, credit(v.aminata));
        assertEquals("assistance", look(v.aminata, v.id).endedBy());
        assertNoMoneyInHolds();
    }

    @Test void theDriverWaitsTenMinutesThenTheAssistanceDecides() {
        Trip t = onHisWay();
        assertRefused(Code.RETURN_CHANGED, () -> drive(t, "client_absent", null));
        drive(t, "arrive", null);
        clock.advance(599);
        assertRefused(Code.TOO_EARLY, () -> drive(t, "client_absent", null));
        assertRefused(Code.RETURN_CHANGED, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "driver", "CLIENT_ABSENT"));
        clock.advance(1);
        assertEquals("disputed", drive(t, "client_absent", null).state());
        assertEquals("disputed", drive(t, "client_absent", null).state());
        Login marthe = login(phone(22));
        fund(marthe, 10_000);
        assertEquals(1, asked(marthe, t.paul), "the assistance decides, he goes back to work");
        // They meet after all: the code still ends it.
        String code = look(t.aminata, t.id).code();
        long gained = earnings(t.paul);
        assertEquals("delivered", drive(t, "hand_over", code).state());
        assertEquals(gained + 765, earnings(t.paul));
        assertRefused(Code.RETURN_CHANGED, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "client", "CLIENT_ABSENT"));
    }

    @Test void twoHoursAfterThePaymentTheAssistanceMaySettleItButNeverToASuspendedClient() {
        Trip t = onHisWay();
        // Two hours, and the time of the road: a long way back is not late while he drives.
        int road = jdbc.queryForObject("SELECT trip_seconds FROM lost_item_return WHERE gate_hash=? AND id=?", Integer.class, gate, t.id.toString());
        assertTrue(road > 0);
        older(t, "paid_at", 7_200);
        assertFalse(returns.followed(agent.token, agent.client, adminToken).getFirst().decidable());
        assertEquals(0, waiting());
        older(t, "paid_at", road - 1);
        assertFalse(returns.followed(agent.token, agent.client, adminToken).getFirst().decidable());
        assertRefused(Code.RETURN_CHANGED, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "client", "NEVER_CAME"));
        assertEquals(0, waiting());
        clock.advance(1);
        assertEquals(1, waiting());
        AdminReturn late = returns.followed(agent.token, agent.client, adminToken).getFirst();
        assertTrue(late.decidable() && late.waitsForAssistance());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, t.aminata.account.toString());
        assertEquals(AdminException.Code.ACCOUNT_NOT_ACTIVE, assertThrows(AdminException.class, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "client", "NEVER_CAME")).code());
        assertEquals(900, heldFor(t.id));
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, t.aminata.account.toString());
        for (String reason : new String[] { null, "", "ok", "avec un texte libre" }) {
            assertThrows(AdminException.class, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "client", reason));
        }
        assertThrows(AdminException.class, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "both", "NEVER_CAME"));
        assertEquals("refunded", returns.decide(agent.token, agent.client, adminToken, t.id, "client", "NEVER_CAME").state());
    }

    // ---- Mobile Money ----

    /** The phone is confirmed after the price changed, or after the client gave up: the money is hers, in her credit. */
    @Test void aMobileMoneyPaymentPaysOnlyThePriceItWasAskedFor() {
        Trip t = left();
        found(t);
        price(t, HOME);
        var waiting = pay.pay(t.aminata.token, t.aminata.client, UUID.randomUUID(), "return", t.id, "cm.orange", phone(20), null);
        assertFalse(waiting.applied());
        // Another price meanwhile would make what his phone still asks pay nothing.
        assertRefused(Code.PAYMENT_PENDING, () -> price(t, CENTRE));
        // « Tu n'as rien payé » would be false a minute later.
        assertRefused(Code.PAYMENT_PENDING, () -> returns.clientAction(t.aminata.token, t.aminata.client, t.id, "cancel"));
        assertEquals("priced", look(t.aminata, t.id).state());
        assertEquals(900, price(t, HOME).priceXaf(), "the same place, the same price");
        clock.advance(601);
        assertRefused(Code.PAYMENT_PENDING, () -> price(t, HOME));
        clock.advance(300);
        roadIs(9_000);
        long now = price(t, HOME).priceXaf(), before = credit(t.aminata);
        assertNotEquals(900, now);
        confirm(waiting);
        assertEquals(before + 900, credit(t.aminata), "kept for her");
        assertEquals(0, heldFor(t.id));
        assertEquals("priced", look(t.aminata, t.id).state());

        clock.advance(601);
        price(t, HOME);
        var good = pay.pay(t.aminata.token, t.aminata.client, UUID.randomUUID(), "return", t.id, "cm.orange", phone(20), null);
        pushes.clear();
        confirm(good);
        assertEquals(now, heldFor(t.id));
        assertEquals("paid", look(t.aminata, t.id).state());
        assertEquals(1, told(t.paul).size(), "told by the round that confirms, once");
        confirm(good);
        assertEquals(now, heldFor(t.id));
        drive(t, "give_up", null);
        assertEquals(before + 900 + now, credit(t.aminata));
        assertNoMoneyInHolds();
    }

    /** He said that he has it: he is told that nobody will pay him to come. Before that, there is nothing to tell. */
    @Test void stoppedBeforePayingTheDriverWhoHasItIsTold() {
        Trip t = left();
        pushes.clear();
        assertEquals("cancelled", returns.clientAction(t.aminata.token, t.aminata.client, t.id, "cancel").state());
        assertEquals(List.of(), told(t.paul));
        Trip u = new Trip(t.paul, t.aminata, t.ride, t.incident, open(t).returnId());
        found(u);
        price(u, HOME);
        pushes.clear();
        assertEquals("cancelled", returns.clientAction(u.aminata.token, u.aminata.client, u.id, "cancel").state());
        returns.clientAction(u.aminata.token, u.aminata.client, u.id, "cancel");
        assertEquals(List.of("lost_item_return | Ton client a arrêté sa demande | Il n’y a pas de retour à faire. Garde son objet : l’assistance peut t’appeler."), told(u.paul));
        assertNoMoneyInHolds();
    }

    // ---- Danger ----

    @Test void aDangerEndsEverythingBetweenTheTwo() {
        Trip t = left();
        found(t);
        price(t, HOME);
        pushes.clear();
        report(t.aminata, t.ride, "safety");
        assertEquals("cancelled", look(t.aminata, t.id).state());
        assertEquals("client", look(t.paul, t.id).endedBy(), "he reads an ordinary end");
        assertFalse(json(look(t.paul, t.id)).contains("danger") || json(look(t.aminata, t.id)).contains("danger"));
        assertNothingKeptOfThePlaces(t.id);
        assertEquals(List.of(), told(t.paul), "nobody is told of the report");
        assertNotNull(payRefused(t.aminata, t.id));
        assertRefused(Code.DANGER_REPORTED, () -> openAs(t.incident));
        report(t.aminata, t.ride, "lost_item");
        assertEquals(1, count("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=?"), "no new one either");
        assertTrue(returns.followed(agent.token, agent.client, adminToken).getFirst().dangerReported());

        // Reported by the driver, or once it is paid: the money stays kept, nobody goes.
        clock.advance(61);
        Trip u = left(driver(phone(11), "CE 802-CD"), login(phone(21)));
        found(u);
        price(u, HOME);
        paid(u);
        drive(u, "leave", null);
        String code = look(u.aminata, u.id).code();
        pushes.clear();
        report(u.paul, u.ride, "safety");
        assertEquals("disputed", look(u.aminata, u.id).state());
        assertNull(look(u.aminata, u.id).code());
        assertNull(look(u.aminata, u.id).driverPosition());
        assertNull(look(u.paul, u.id).place());
        assertRefused(Code.RETURN_CHANGED, () -> drive(u, "hand_over", code));
        assertEquals(List.of(), told(u.aminata));
        assertEquals(900, heldFor(u.id));
        assertEquals("danger", returns.followed(agent.token, agent.client, adminToken).getFirst().disputeReason());
        returns.decide(agent.token, agent.client, adminToken, u.id, "client", "DANGER_REPORTED");
        assertNoMoneyInHolds();
    }

    /** Reported on another trip of the same two: nobody comes back to the other either. */
    @Test void aDangerOnAnotherTripOfTheSameTwoCountsToo() {
        Trip t = left();
        UUID second = over(t.aminata, t.paul);
        found(t);
        price(t, HOME);
        report(t.paul, second, "safety");
        assertEquals("cancelled", look(t.aminata, t.id).state());
        assertEquals("danger", returns.followed(agent.token, agent.client, adminToken).getFirst().endReason());
        assertTrue(returns.followed(agent.token, agent.client, adminToken).getFirst().dangerReported());
        assertRefused(Code.DANGER_REPORTED, () -> openAs(t.incident));
        UUID third = over(t.aminata, t.paul);
        report(t.aminata, third, "lost_item");
        assertEquals(1, count("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=?"), "no new one");
        // Somebody else left something with the same driver: that one goes on.
        Trip other = left(t.paul, login(phone(21)));
        assertEquals("asked", look(other.aminata, other.id).state());
    }

    /** Two clients of the same driver: he goes to one of them, then to the other. */
    @Test void oneReturnAtATime() {
        Trip t = left(), u = left(t.paul, login(phone(21)));
        found(t);
        found(u);
        price(t, HOME);
        price(u, HOME);
        long before = credit(u.aminata);
        assertEquals(Boolean.FALSE, look(u.aminata, u.id).afterCurrentRide());
        paid(t);
        assertEquals(Boolean.TRUE, look(u.aminata, u.id).afterCurrentRide(), "never « il part dès que tu as payé »");
        assertRefused(Code.DRIVER_RETURNING, () -> price(u, CENTRE));
        assertNotNull(payRefused(u.aminata, u.id));
        assertEquals(List.of(before, 0L), List.of(credit(u.aminata), heldFor(u.id)));
        // Both paid in the same instant, whatever happened: the car still comes to one of them at a time.
        jdbc.update("UPDATE lost_item_return SET state='paid',paid_at=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC), gate, u.id.toString());
        drive(t, "leave", null);
        assertRefused(Code.RETURN_IN_PROGRESS, () -> drive(u, "leave", null));
        paulIsAt(t.paul, ELSEWHERE);
        assertNull(look(u.aminata, u.id).driverPosition(), "she never sees him go to somebody else");
        String code = look(t.aminata, t.id).code();
        drive(t, "arrive", null);
        assertEquals("delivered", drive(t, "hand_over", code).state());
        assertEquals("on_way", drive(u, "leave", null).state());
    }

    /** « Écris à l'assistance, elle t'aide » is true: three places and six prices again, from the same start. */
    @Test void theAssistanceGivesPlacesAgain() {
        Trip t = left();
        found(t);
        for (GeoPoint place : List.of(HOME, CENTRE, FURTHER)) price(t, place);
        GeoPoint fourth = new GeoPoint(new BigDecimal("3.861"), new BigDecimal("11.511"));
        assertRefused(Code.TOO_MANY_PLACES, () -> price(t, fourth));
        assertTrue(returns.followed(agent.token, agent.client, adminToken).getFirst().placesUsedUp());
        pushes.clear();
        // The driver saying it again gives nothing.
        found2(t);
        assertEquals(0, look(t.aminata, t.id).placesLeft());
        AdminReturn again = returns.answerFor(agent.token, agent.client, adminToken, t.id, true, null, "CLIENT_ASKED_FOR_A_PLACE");
        assertFalse(again.placesUsedUp());
        assertEquals(1, audits(t.id, "LOST_ITEM_RETURN_ANSWERED"));
        assertEquals(3, look(t.aminata, t.id).placesLeft());
        assertEquals(List.of(1, 0), List.of(told(t.aminata).size(), told(t.paul).size()));
        assertEquals("priced", look(t.aminata, t.id).state(), "her price still holds");
        price(t, fourth);
        assertEquals(ELSEWHERE, routed.getLast().getFirst(), "the start has not moved");
    }

    /** « Je suis arrivé » from anywhere: the assistance reads how far his phone was, and nobody else. */
    @Test void theAssistanceReadsHowFarHeWasWhenHeSaidHeHadArrived() {
        Trip t = onHisWay();
        paulIsAt(t.paul, ELSEWHERE);
        ReturnView his = drive(t, "arrive", null);
        int far = returns.followed(agent.token, agent.client, adminToken).getFirst().arrivedMetres();
        assertTrue(far > 7_000 && far < 9_500, "about 8 km: " + far);
        assertFalse(json(his).contains("arrivedMetres") || json(look(t.aminata, t.id)).contains("arrivedMetres"));
        drive(t, "hand_over", look(t.aminata, t.id).code());
        clock.advance(61);
        Trip u = left(driver(phone(11), "CE 802-CD"), login(phone(21)));
        found(u);
        price(u, HOME);
        paid(u);
        drive(u, "leave", null);
        drive(u, "arrive", null);
        assertNull(returns.followed(agent.token, agent.client, adminToken).getFirst().arrivedMetres(), "offline: not known, never zero");
    }

    /** What the administration reads of an end is one of the seven words of the contract. */
    @Test void theAssistanceReadsWhoGaveUp() {
        Trip t = left();
        returns.clientAction(t.aminata.token, t.aminata.client, t.id, "cancel");
        assertEquals("client", returns.followed(agent.token, agent.client, adminToken).getFirst().endReason());
        clock.advance(61);
        Trip u = left(driver(phone(11), "CE 802-CD"), login(phone(21)));
        found(u);
        price(u, HOME);
        paid(u);
        drive(u, "give_up", null);
        assertEquals("driver", returns.followed(agent.token, agent.client, adminToken).stream().filter(r -> r.returnId().equals(u.id)).findFirst().orElseThrow().endReason());
    }

    @Test void afterADangerNoReturnEverOpens() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        fund(aminata, 10_000);
        UUID ride = over(aminata, paul);
        report(paul, ride, "safety");
        UUID lost = report(aminata, ride, "lost_item");
        assertEquals(0, count("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=?"));
        assertRefused(Code.DANGER_REPORTED, () -> openAs(lost));
    }

    // ---- The assistance ----

    /** « Le service client se charge […] de contacter le chauffeur »: it answers for him, then follows. */
    @Test void theAssistanceAnswersForTheDriverItCalled() {
        Trip t = left();
        assertFalse(returns.followed(agent.token, agent.client, adminToken).getFirst().waitsForAssistance());
        assertEquals(0, waiting());
        older(t, "asked_at", 900);
        assertTrue(returns.followed(agent.token, agent.client, adminToken).getFirst().waitsForAssistance(), "fifteen minutes without an answer");
        assertEquals(1, waiting(), "and the team's bell says it");
        assertRefused(Code.POSITION_NEEDED, () -> returns.answerFor(agent.token, agent.client, adminToken, t.id, true, null, "CALLED_THE_DRIVER"));
        assertRefused(Code.POSITION_NEEDED, () -> returns.answer(t.paul.token, t.paul.client, t.id, true, null));
        AdminReturn answered = returns.answerFor(agent.token, agent.client, adminToken, t.id, true, ELSEWHERE, "CALLED_THE_DRIVER");
        assertEquals(List.of("found", "assistance"), List.of(answered.state(), answered.answeredBy()));
        assertEquals(0, waiting());
        assertEquals(1, audits(t.id, "LOST_ITEM_RETURN_ANSWERED"));
        returns.answerFor(agent.token, agent.client, adminToken, t.id, true, THERE, "CALLED_THE_DRIVER");
        assertEquals(1, audits(t.id, "LOST_ITEM_RETURN_ANSWERED"), "the same answer again");
        price(t, HOME);
        assertEquals(ELSEWHERE, routed.getLast().getFirst());
        assertRefused(Code.NOT_FOUND, () -> openAs(UUID.randomUUID()));
        assertRefused(Code.NOT_FOUND, () -> openAs(report(t.aminata, t.ride, "other")));
        assertEquals(t.id, openAs(t.incident).returnId(), "already open: the same one");
    }

    /** What to look for reaches the driver in one word; the client's own words stay with the assistance (K113). */
    @Test void theDriverReadsWhatToLookForAndNothingElse() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = over(aminata, paul), key = UUID.randomUUID();
        String words = "Mon téléphone noir, code 4 chiffres, à l'arrière.";
        assertThrows(IncidentException.class, () -> incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "behaviour", words, null, "phone"));
        assertThrows(IncidentException.class, () -> incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "ride", ride, "lost_item", words, null, "gold"));
        UUID incident = incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", words, null, "phone").incidentId();
        assertTrue(incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", words, null, "phone").idempotentReplay());
        assertEquals(IncidentException.Code.IDEMPOTENCY_KEY_REUSED, assertThrows(IncidentException.class,
                () -> incidents.report(aminata.token, aminata.client, key, "ride", ride, "lost_item", words, null, "bag")).code());
        assertEquals("phone", only(paul).object());
        assertEquals("phone", only(aminata).object());
        assertEquals("phone", returns.followed(agent.token, agent.client, adminToken).getFirst().object());
        assertEquals(incident, only(paul).incidentId());
        var read = incidents.mine(paul.token, paul.client).stream().flatMap(i -> i.messages().stream()).toList();
        assertFalse(read.isEmpty());
        assertTrue(read.stream().noneMatch(m -> m.text() != null && m.text().contains("noir")));
        // An older app says nothing of it: the driver reads « un objet ».
        assertNull(only(left(driver(phone(11), "CE 802-AB"), login(phone(21))).paul).object());
    }

    /** An agent never settles a trip of their own. */
    @Test void anAgentNeverActsOnTheirOwnTrip() {
        Login paul = driver(phone(10), "CE 801-AB");
        fund(agent, 10_000);
        Trip t = left(paul, agent);
        assertEquals(List.of(), returns.followed(agent.token, agent.client, adminToken));
        assertRefused(Code.NOT_FOUND, () -> openAs(t.incident));
        assertRefused(Code.NOT_FOUND, () -> returns.answerFor(agent.token, agent.client, adminToken, t.id, true, THERE, "CALLED_THE_DRIVER"));
        found(t);
        price(t, HOME);
        paid(t);
        older(t, "paid_at", 7_200);
        assertRefused(Code.NOT_FOUND, () -> returns.decide(agent.token, agent.client, adminToken, t.id, "client", "NEVER_CAME"));
        assertEquals(900, heldFor(t.id));
    }

    /** A voyage: its people have no way to write to each other, the assistance asks. */
    @Test void aVoyageIsAskedForByTheAssistance() {
        Login paul = driver(phone(10), "CE 801-AB"), aminata = login(phone(20));
        phones(paul, aminata);
        fund(aminata, 20_000);
        Instant start = clock.instant().plus(Duration.ofHours(3));
        UUID voyage = voyages.publish(paul.token, paul.client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 6000), 0, 0).voyageId();
        UUID seat = voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage, 0, 1, 1).reservationId();
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "voyage", seat, "credit", null, null).applied());
        UUID early = incidents.report(aminata.token, aminata.client, UUID.randomUUID(), "voyage", seat, "lost_item", "J'ai laissé mon sac bleu à l'arrière.", null).incidentId();
        assertEquals(0, count("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=?"), "never by itself for a voyage");
        assertRefused(Code.TRIP_NOT_OVER, () -> openAs(early));
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=? WHERE gate_hash=? AND id=?", LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, seat.toString());
        pushes.clear();
        UUID id = openAs(early).returnId();
        assertEquals(List.of("lost_item_return | Un objet oublié dans ta voiture ? | Regarde bien, puis réponds dans Ouimoon : si tu l’as, le client paie ton retour."), told(paul));
        Trip t = new Trip(paul, aminata, seat, early, id);
        assertEquals(List.of("voyage", seat), List.of(look(aminata, id).reservationKind(), look(aminata, id).reservationId()));
        roadIs(230_000);
        found(t);
        long price = price(t, HOME).priceXaf(), before = credit(aminata);
        assertTrue(price > 20_000, "Douala to Yaoundé, at the same pace: " + price);
        fund(aminata, 40_000);
        paid(t);
        assertEquals(before + 40_000 - price, credit(aminata));
        drive(t, "leave", null);
        drive(t, "hand_over", look(aminata, id).code());
        assertNull(jdbc.queryForObject("SELECT MAX(debit_account) FROM ledger_entry WHERE gate_hash=? AND journal='none'", String.class, gate));
        assertEquals(0, heldFor(id));
    }

    // ---- Accounts, time and what is erased ----

    @Test void noAccountClosesWhileTheMoneyIsKeptAndNothingStaysAfterwards() {
        Trip t = left();
        found(t);
        price(t, HOME);
        paid(t);
        for (Login who : List.of(t.aminata, t.paul)) {
            assertEquals(com.waka.identity.session.AccountDeletions.Blocker.RIDE_IN_PROGRESS, emails.deletionCheck(who.token, who.client).blocker());
        }
        drive(t, "give_up", null);
        assertNotEquals(com.waka.identity.session.AccountDeletions.Blocker.RIDE_IN_PROGRESS, emails.deletionCheck(t.aminata.token, t.aminata.client).blocker());
        Trip u = new Trip(t.paul, t.aminata, t.ride, t.incident, open(t).returnId());
        found(u);
        price(u, HOME);
        assertNotEquals(com.waka.identity.session.AccountDeletions.Blocker.RIDE_IN_PROGRESS, emails.deletionCheck(t.aminata.token, t.aminata.client).blocker(), "nothing is paid yet");
        LostItemReturns.closeAccountLocked(jdbc, gate, t.aminata.account.toString(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        assertEquals("cancelled", look(u.paul, u.id).state());
        assertEquals("client", look(u.paul, u.id).endedBy());
        assertNothingKeptOfThePlaces(u.id);
    }

    @Test void whereHeWasIsKeptADayAndAnUnpaidReturnThirtyDays() {
        Trip t = left();
        found(t);
        price(t, HOME);
        Instant answered = clock.instant();
        assertEquals(new LostItemReturns.Swept(0, 0), returns.sweep(answered.plus(Duration.ofHours(24)).minusSeconds(1)));
        assertEquals(new LostItemReturns.Swept(1, 0), returns.sweep(answered.plus(Duration.ofHours(24))));
        assertNothingKeptOfThePlaces(t.id);
        assertEquals(new LostItemReturns.Swept(0, 0), returns.sweep(answered.plus(Duration.ofHours(25))));
        pushes.clear();
        int measured = routed.size();
        ReturnView again = price(t, HOME);
        assertEquals("asked", again.state(), "nobody knows where he is any more: he is asked again");
        assertEquals(measured, routed.size());
        assertEquals(List.of("lost_item_return | As-tu toujours l’objet de ton client ? | Réponds dans Ouimoon : il veut payer ton retour."), told(t.paul));
        found(t);
        price(t, HOME);
        paid(t);
        assertEquals(new LostItemReturns.Swept(0, 0), returns.sweep(answered.plus(Duration.ofDays(60))), "paid: never by the clock");
        drive(t, "give_up", null);
        Trip u = new Trip(t.paul, t.aminata, t.ride, t.incident, open(t).returnId());
        assertEquals(new LostItemReturns.Swept(0, 1), returns.sweep(clock.instant().plus(Duration.ofDays(30))));
        assertEquals("cancelled", jdbc.queryForObject("SELECT state FROM lost_item_return WHERE gate_hash=? AND id=?", String.class, gate, u.id.toString()));
    }

    @Test void aSuspendedDriverIsNeitherPaidForNorPriced() {
        Trip t = left();
        found(t);
        price(t, HOME);
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, t.paul.account.toString());
        assertNotNull(payRefused(t.aminata, t.id));
        assertRefused(Code.DRIVER_UNAVAILABLE, () -> price(t, CENTRE));
        assertEquals(0, heldFor(t.id));
    }

    // ---- Changed in the base ----

    @Test void aPriceOrAShareChangedInTheBaseMovesNoMoney() {
        Trip t = left();
        watch();
        found(t);
        price(t, HOME);
        jdbc.update("UPDATE lost_item_return SET price_xaf=100,commission_xaf=15,driver_xaf=85 WHERE gate_hash=? AND id=?", gate, t.id.toString());
        assertNotNull(payRefused(t.aminata, t.id), "a price nobody calculated");
        jdbc.update("UPDATE lost_item_return SET price_xaf=900,commission_xaf=135,driver_xaf=765 WHERE gate_hash=? AND id=?", gate, t.id.toString());
        assertTrue(paid(t).applied());
        drive(t, "leave", null);
        jdbc.update("UPDATE lost_item_return SET commission_xaf=0,driver_xaf=900 WHERE gate_hash=? AND id=?", gate, t.id.toString());
        long spendable = Ledger.spendable(jdbc, gate, Ledger.earnings(t.paul.account.toString()));
        drive(t, "hand_over", look(t.aminata, t.id).code());
        assertEquals(spendable, Ledger.spendable(jdbc, gate, Ledger.earnings(t.paul.account.toString())), "written by hand: it cannot be withdrawn");
    }

    // ---- Helpers of this file ----

    /** A finished ride whose client left something in the car, and the return it opened. */
    private record Trip(Login paul, Login aminata, UUID ride, UUID incident, UUID id) { }
    private Trip left() { return left(driver(phone(10), "CE 801-AB"), login(phone(20))); }
    private Trip left(Login paul, Login aminata) {
        phones(paul, aminata);
        fund(aminata, 10_000);
        UUID ride = over(aminata, paul);
        UUID incident = report(aminata, ride, "lost_item");
        var opened = returns.mine(aminata.token, aminata.client);
        assertEquals(1, opened.size());
        // Offline: nothing says where he is until he says it himself.
        rides.presence(paul.token, paul.client, false, null);
        return new Trip(paul, aminata, ride, incident, opened.getFirst().returnId());
    }
    private UUID over(Login rider, Login driver) {
        UUID ride = boarded(rider, driver);
        end(driver, ride, THERE);
        answer(rider, ride, true);
        return ride;
    }
    private Trip onHisWay() {
        Trip t = left();
        found(t);
        price(t, HOME);
        paid(t);
        drive(t, "leave", null);
        return t;
    }
    private void paulIsAt(Login driver, GeoPoint where) { rides.presence(driver.token, driver.client, true, where); }
    private UUID report(Login who, UUID ride, String category) {
        return incidents.report(who.token, who.client, UUID.randomUUID(), "ride", ride, category, "J'ai laissé mon sac bleu à l'arrière.", null).incidentId();
    }
    private ReturnView only(Login who) {
        var all = returns.mine(who.token, who.client);
        assertEquals(1, all.size());
        assertEquals(all.getFirst(), look(who, all.getFirst().returnId()));
        return all.getFirst();
    }
    private ReturnView look(Login who, UUID id) { return returns.look(who.token, who.client, id); }
    private void found(Trip t) { assertEquals("found", returns.answer(t.paul.token, t.paul.client, t.id, true, ELSEWHERE).state()); }
    private void found2(Trip t) { assertEquals("priced", returns.answer(t.paul.token, t.paul.client, t.id, true, THERE).state()); }
    private ReturnView price(Trip t, GeoPoint place) { return returns.price(t.aminata.token, t.aminata.client, t.id, place); }
    private PaymentService.PaymentView paid(Trip t) { return pay.pay(t.aminata.token, t.aminata.client, UUID.randomUUID(), "return", t.id, "credit", null, null); }
    private com.waka.finance.PaymentException.Code payRefused(Login who, UUID id) {
        return assertThrows(com.waka.finance.PaymentException.class, () -> pay.pay(who.token, who.client, UUID.randomUUID(), "return", id, "credit", null, null)).code();
    }
    private void confirm(PaymentService.PaymentView waiting) {
        provider.statuses.put("fk-" + waiting.paymentId(), new com.waka.finance.PaymentProvider.Status(com.waka.finance.PaymentProvider.State.SUCCEEDED, (long) waiting.chargedXaf(), "XAF"));
        pay.refreshPayment(waiting.paymentId().toString());
    }
    private ReturnView drive(Trip t, String action, String code) { return returns.driverAction(t.paul.token, t.paul.client, t.id, action, code); }
    private AdminReturn openAs(UUID incident) { return returns.openFor(agent.token, agent.client, adminToken, incident, "ASKED_BY_THE_CLIENT"); }
    private ReturnView open(Trip t) { return look(t.aminata, openAs(t.incident).returnId()); }
    /** How many proposals this driver has once that client looks for a car. */
    private int asked(Login rider, Login driver) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.VIP, 1, CENTRE, THERE);
        var search = rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        int asked = rides.proposals(driver.token, driver.client).size();
        rides.cancelSearch(rider.token, rider.client, search.searchId());
        return asked;
    }
    private long heldFor(UUID id) { return Ledger.balance(jdbc, gate, Ledger.hold("return", id.toString())); }
    private long revenue() { return Ledger.balance(jdbc, gate, Ledger.REVENUE); }
    private List<String> released(UUID id) {
        return jdbc.query("SELECT credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no",
                (rs, n) -> rs.getString(1) + "=" + rs.getLong(2), gate, "release:" + Ledger.hold("return", id.toString()));
    }
    private int count(String sql) { return jdbc.queryForObject(sql, Integer.class, gate); }
    private int audits(UUID id, String event) { return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE object_ref=? AND event_type=?", Integer.class, id.toString(), event); }
    private int waiting() { return jdbc.queryForList(StaffNoticeKind.RETURN_WAITING.waiting, StaffNoticeKind.RETURN_WAITING.values(gate, clock.instant())).size(); }
    private void assertNothingKeptOfThePlaces(UUID id) {
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=? AND id=? AND start_cipher IS NULL AND place_cipher IS NULL "
                + "AND code_cipher IS NULL AND places IS NULL", Integer.class, gate, id.toString()));
    }
    private static void assertRefused(Code code, org.junit.jupiter.api.function.Executable action) { assertEquals(code, assertThrows(ReturnException.class, action).code()); }
    private static String json(Object value) { return tools.jackson.databind.json.JsonMapper.builder().build().writeValueAsString(value); }
    /** As if this had happened so many seconds before. */
    private void older(Trip t, String column, int seconds) {
        jdbc.update("UPDATE lost_item_return SET " + column + "=TIMESTAMPADD(SECOND,?," + column + ") WHERE gate_hash=? AND id=?", -seconds, gate, t.id.toString());
    }
    private com.waka.finance.LedgerGuard watch() {
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        return com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock);
    }
    /** What each answered, or the name of its refusal, all started in the same instant. */
    private List<String> together(java.util.concurrent.Callable<?>... calls) throws Exception {
        var pool = Executors.newFixedThreadPool(calls.length);
        try {
            var start = new CountDownLatch(1);
            var results = Arrays.stream(calls).map(call -> pool.submit(() -> {
                start.await();
                try { return String.valueOf(call.call()); }
                catch (ReturnException refused) { return refused.code().name(); }
                catch (com.waka.finance.PaymentException refused) { return refused.code().name(); }
            })).toList();
            start.countDown();
            var out = new ArrayList<String>();
            for (var result : results) out.add(result.get(30, TimeUnit.SECONDS));
            return out;
        } finally { pool.shutdownNow(); }
    }

    /** The road is another one from now on: what was measured this half day is forgotten. */
    private void roadIs(int now) {
        metres = now;
        ((Map<?, ?>) org.springframework.test.util.ReflectionTestUtils.getField(quotes, "roads")).clear();
    }
    private PersistentRideService.ArrivalView answer(Login who, UUID ride, boolean arrived) {
        return rides.answerArrival(who.token, who.client, ride, arrived);
    }
    /** The driver touches « Terminer » from there. */
    private void end(Login driver, UUID ride, GeoPoint where) {
        rides.presence(driver.token, driver.client, true, where);
        assertEquals("finished", rides.driverAction(driver.token, driver.client, ride, "finish", null).state());
    }
    private PaymentService.HeldView kept(Login who) { return pay.held(who.token, who.client); }
    private PaymentService.HeldView one(String kind, UUID id, long xaf, String state) { return new PaymentService.HeldView(xaf, List.of(item(kind, id, xaf, state))); }
    private PaymentService.HeldItem item(String kind, UUID id, long xaf, String state) {
        Instant at = jdbc.queryForObject("SELECT paid_at FROM lost_item_return WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, id.toString()).toInstant(ZoneOffset.UTC);
        return new PaymentService.HeldItem(kind, id, at, xaf, state);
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
