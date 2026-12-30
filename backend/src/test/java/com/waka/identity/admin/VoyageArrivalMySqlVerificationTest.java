package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentException;
import com.waka.finance.PaymentProvider;
import com.waka.finance.PaymentService;
import com.waka.geo.GeoPoint;
import com.waka.geo.RoutePathProvider;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.mobility.voyage.VoyageLiveService;
import com.waka.mobility.voyage.VoyagePlaces;
import com.waka.mobility.voyage.VoyageRoads;
import com.waka.mobility.voyage.VoyageSchedule;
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
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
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
 * Real opt-in MySQL/V106, founder's decisions of 22 December 2026: a part of the driver's money at boarding, the rest once both
 * said that they have arrived; and where the passengers join the car, together or at home.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class VoyageArrivalMySqlVerificationTest {
    private static final GeoPoint YAOUNDE = point("3.864", "11.517"), EDEA = point("3.8", "10.13"), DOUALA = point("4.05", "9.7");
    private record Login(char[] token, UUID account) { }
    private static final List<String> WAIVED = List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE",
            "PUBLIC_TRANSPORT_CARD");
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private PersistentDriverApplicationService applications;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private VehiclePhotoService photos;
    private PersistentProfileService profiles;
    private PersistentVoyageService voyages;
    private VoyageLiveService live;
    private Instant start;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login agent, paul, amina, stranger;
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
        DataSourceTransactionManager manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[13][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        // Long sessions: the daily limit is counted over hours of the test clock.
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(3), Duration.ofDays(2)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofHours(12), Duration.ofDays(1), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        AdmissionCrypto admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "test-key", random);
        PrivateFileStore store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock,
                DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[9], keys[10], "test-key", random),
                Duration.ofSeconds(600), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, profiles, new ProfileCrypto(keys[11], keys[12], "test-key", random), clock);
        live = new VoyageLiveService(sessions, jdbc, new VoyageRoads(RoutePathProvider.STRAIGHT, clock),
                new ProfileCrypto(keys[11], keys[12], "test-key", random), clock);
        // Founder, 22 December 2026: the times come from the places and the engine, an hour of road between two of them.
        var places = new VoyagePlaces(new java.io.ByteArrayInputStream(String.join("\n",
                String.join("\t", "yde", "Yaoundé", "", "Centre", "3.864", "11.517", "100", "osm", "ville"),
                String.join("\t", "eda", "Edéa", "", "Littoral", "3.799", "10.126", "100", "osm", "ville"),
                String.join("\t", "dla", "Douala", "", "Littoral", "4.05", "9.7", "100", "osm", "ville"),
                String.join("\t", "nkb", "Nkolbisson", "", "Centre", "3.87", "11.45", "40", "osm", "village"))
                .getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        voyages.useSchedule(new VoyageSchedule(sessions, places, new VoyageRoads(new RoutePathProvider() {
            @Override public String encodedPath(List<GeoPoint> stops) { throw new AssertionError(); }
            @Override public Road road(GeoPoint from, GeoPoint to) throws com.waka.geo.RouteDistanceProvider.RouteUnavailableException {
                if (engineDown) throw new com.waka.geo.RouteDistanceProvider.RouteUnavailableException();
                return new Road(100_000, legSeconds, "_p~iF~ps|U");
            }
        }, clock, 60, 2_000), clock));
        live.usePlaces(places);
        live.useAlerts(phones);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        // Paul drives a 16-seat minibus (15 passengers, 4 offered for the city), Amina a 5-seat car; an account without any
        // driver file, and an examiner.
        paul = login("+2376" + "0".repeat(7) + "5");
        amina = login("+2376" + "0".repeat(7) + "6");
        stranger = login("+2376" + "0".repeat(7) + "7");
        agent = login("+2376" + "0".repeat(7) + "8");
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS, AdminFunction.ASSISTANCE));
        adminToken = openSession(agent);
        approve(paul, "CE 3187 TX", 16);
        approve(amina, "LT 2045 KA", 5);
        profiles.patch(paul.token, client, UUID.randomUUID(), 1, "Paul Etoa");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                // The declarations first: they reference the accounts.
                for (String table : List.of("driver_piece_review", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "refund_request", "incident_message", "incident", "ledger_entry", "payment", "driver_trial", "voyage_late_notice", "voyage_live", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "voyage_vehicle_seats", "identity_profile_command", "identity_profile",
                        "admission_declaration", "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision",
                        "driver_document", "vehicle_photo", "driver_application_command", "driver_application", "admin_session", "admin_totp",
                        "admin_grant", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account",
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

    /** Paul's trip: Yaoundé, Edéa, Douala; three hours from now. */
    private PersistentVoyageService.VoyageView trip(int shortBreaks, int mealBreaks) {
        start = clock.instant().plus(Duration.ofHours(3));
        return voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(3))),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4,
                Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000), shortBreaks, mealBreaks);
    }

    private int legSeconds = 3_600;
    private boolean engineDown;
    private static VoyageSchedule.StopInput at(String place, String detail, int wait) { return new VoyageSchedule.StopInput(place, detail, wait); }
    private static final Map<String, Integer> PRICES = Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000);

    /** Paul's trip chosen in the list: Yaoundé (gare de Mvan), half an hour at Edéa, Douala; leaving at {@code departure}. */
    private PersistentVoyageService.VoyageView planned(UUID key, Instant departure, int wait) {
        start = departure;
        return voyages.publishPlanned(paul.token, client, key, departure, List.of(at("yde", "gare de Mvan", 0), at("eda", null, wait),
                at("dla", null, 0)), 4, PRICES, 0, 0);
    }
    private Instant inThreeHours() { return clock.instant().plus(Duration.ofHours(3)).truncatedTo(java.time.temporal.ChronoUnit.MINUTES); }

    private final List<String> told = new java.util.concurrent.CopyOnWriteArrayList<>();
    private final com.waka.notifications.ClientAlerts phones = new com.waka.notifications.ClientAlerts() {
        @Override public void driverNear(UUID who, int minutes) { }
        @Override public void driverArrived(UUID who) { }
        @Override public void voyageArrived(UUID who, Instant dueAt) { told.add("arrivé " + who + " " + dueAt); }
        @Override public void voyageAtStop(UUID who, String place, Instant leavesAt) { told.add("escale " + who + " " + place + " " + leavesAt); }
        @Override public void voyageLate(UUID who, String place, int minutes, Instant expectedAt) {
            told.add("retard " + who + " " + place + " " + minutes + " " + expectedAt);
        }
    };
    private void until(Instant when) { clock.advance(Duration.between(clock.instant(), when).getSeconds()); }
    private Instant minutes(long after) { return start.plus(Duration.ofMinutes(after)); }

    private UUID seat(Login who, UUID voyage, int from, int to, String state) {
        UUID id = voyages.reserve(who.token, client, UUID.randomUUID(), voyage, from, to, 1).reservationId();
        if (!state.equals("awaiting_payment")) state(id, state);
        return id;
    }
    private void state(UUID reservation, String state) {
        jdbc.update("UPDATE voyage_reservation SET state=?,boarded_at=IF(?='boarded',created_at,NULL) WHERE gate_hash=? AND id=?",
                state, state, gate, reservation.toString());
    }

    /** A seat really paid: its price waits in the ledger, as after a Mobile Money payment. */
    private UUID paidSeat(Login who, UUID voyage, int from, int to) {
        UUID id = seat(who, voyage, from, to, "confirmed");
        long price = jdbc.queryForObject("SELECT total_xaf FROM voyage_reservation WHERE gate_hash=? AND id=?", Long.class, gate, id.toString());
        Ledger.post(jdbc, gate, "paid:" + id, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.hold("voyage", id.toString()), price)));
        return id;
    }
    /** What the person's app says of each seat whose money waits; every amount is the price of the seat. */
    private Map<UUID, String> kept(Login who) {
        var view = new PaymentService(sessions, jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), new FakeProvider(),
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock).held(who.token, client);
        long sum = 0;
        var seats = new java.util.HashMap<UUID, String>();
        for (var item : view.items()) {
            assertEquals("voyage", item.kind());
            assertEquals(held(item.reservationId()), item.amountXaf());
            sum += item.amountXaf();
            seats.put(item.reservationId(), item.state());
        }
        assertEquals(sum, view.totalXaf());
        return seats;
    }
    private long held(UUID reservation) { return Ledger.balance(jdbc, gate, Ledger.hold("voyage", reservation.toString())); }
    private String stateOf(UUID reservation) {
        return jdbc.queryForObject("SELECT state FROM voyage_reservation WHERE gate_hash=? AND id=?", String.class, gate, reservation.toString());
    }

    /** The car stands at {@code at} from now until {@code when}, seen every five minutes. */
    private void waits(UUID voyage, GeoPoint at, Instant when) {
        live.moved(paul.token, client, voyage, at);
        while (clock.instant().isBefore(when)) {
            until(clock.instant().plusSeconds(300).isBefore(when) ? clock.instant().plusSeconds(300) : when);
            live.moved(paul.token, client, voyage, at);
        }
    }
    private static long retry(VoyageException.Code code, Runnable operation) {
        var refusal = assertThrows(VoyageException.class, operation::run);
        assertEquals(code, refusal.code());
        return refusal.retryAfterSeconds();
    }
    private UUID book(Login who, UUID voyage) { return voyages.reserve(who.token, client, UUID.randomUUID(), voyage, 0, 1, 1).reservationId(); }
    /** Amina's own trip, two days ahead: another voyage of another driver. */
    private UUID aminasTrip() {
        Instant leaves = clock.instant().plus(Duration.ofDays(2));
        return voyages.publish(amina.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Bafoussam", leaves),
                new PersistentVoyageService.Stop("Kribi", leaves.plus(Duration.ofHours(6)))), 4, Map.of("0-1", 5000)).voyageId();
    }
    private void mobileMoney(UUID reservation, Login who, String state, Instant at) {
        jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,target_id,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,"
                + "state,request_mac,created_at) VALUES (?,?,?,'voyage',?,'cm.mtn',5000,5000,0,175,?,SHA2(UUID(),256),?)", gate,
                UUID.randomUUID().toString(), who.account.toString(), reservation.toString(), state,
                java.time.LocalDateTime.ofInstant(at, ZoneOffset.UTC));
    }

    private PersistentVoyageService.VoyageView leaving(Instant at, String from, String to) {
        return voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop(from, at),
                new PersistentVoyageService.Stop(to, at.plus(Duration.ofHours(5)))), 4, Map.of("0-1", 5000));
    }
    private static List<UUID> ids(PersistentVoyageService.SearchPage page) { return page.voyages().stream().map(f -> f.voyage().voyageId()).toList(); }

    // ---- The money ----

    private long earned() { return Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())); }
    private long credit(Login who) { return Ledger.balance(jdbc, gate, Ledger.account(who.account.toString())); }
    private String code(Login who, UUID seat) {
        return voyages.myReservations(who.token, client).stream().filter(r -> r.reservationId().equals(seat)).findFirst().orElseThrow().boardingCode();
    }
    private PersistentVoyageService.Arrival arrival(Login who, UUID seat) {
        return voyages.myReservations(who.token, client).stream().filter(r -> r.reservationId().equals(seat)).findFirst().orElseThrow().arrival();
    }
    private PersistentVoyageService.PassengerView passenger(UUID voyage, UUID seat) {
        return voyages.passengers(paul.token, client, voyage).stream().filter(p -> p.reservationId().equals(seat)).findFirst().orElseThrow();
    }
    /** Paul's voyage has left with this passenger on board, his code given. */
    private UUID onBoard(Login who, UUID voyage, int from, int to) {
        UUID seat = paidSeat(who, voyage, from, to);
        voyages.board(paul.token, client, voyage, code(who, seat));
        return seat;
    }
    private com.waka.notifications.DriverAlerts alerts() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        voyages.useAlerts(alerts);
        return alerts;
    }

    /** From here the server seals what it writes, as when it starts on ouimoon.com. */
    private com.waka.finance.LedgerGuard watch() {
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        return com.waka.finance.LedgerGuard.open(jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), gate, key, clock);
    }
    /** What the server says every night of its own lines: nothing forged, withdrawals open, a new checkpoint. */
    private void nightIsQuiet(com.waka.finance.LedgerGuard guard) {
        clock.advance(601);
        var night = guard.check(true);
        assertEquals(0, night.suspicions());
        assertNotNull(night.checkpoint());
        assertFalse(guard.paused());
    }

    /** « 30 % de sa part » at boarding, everything else once the passenger said that he has arrived. */
    @Test void aPartIsPaidAtBoardingAndTheRestWhenThePassengerConfirms() {
        var alerts = alerts();
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2);
        assertNull(arrival(stranger, seat), "not on board yet");
        assertEquals(new PersistentVoyageService.Waiting(0, 0), voyages.waiting(paul.token, client));
        refused(VoyageException.Code.NOT_ON_ROAD, () -> voyages.confirmArrival(stranger.token, client, seat), "he has not given his code");
        long before = earned();
        until(start);
        live.depart(paul.token, client, voyage);
        String code = code(stranger, seat);
        var boarded = voyages.board(paul.token, client, voyage, code);
        assertEquals(List.of("boarded", 5400), List.of(boarded.state(), boarded.driverXaf()));
        assertEquals(new PersistentVoyageService.Arrival("riding", null, null, null, 1620), boarded.arrival());
        assertEquals(before + 1620, earned(), "30 % of 5 400");
        assertEquals(4380, held(seat));
        assertEquals(new PersistentVoyageService.Waiting(3780, 1), voyages.waiting(paul.token, client));
        assertEquals(new PersistentVoyageService.Waiting(0, 0), voyages.waiting(amina.token, client), "another driver");
        assertEquals(new PersistentVoyageService.Waiting(0, 0), voyages.waiting(stranger.token, client), "nor the passenger");
        assertEquals(Map.of(seat, "riding"), kept(stranger));
        try { voyages.board(paul.token, client, voyage, code); } catch (VoyageException already) { /* either answer, no money */ }
        assertEquals(before + 1620, earned(), "the same code again gives nothing more");

        assertEquals(new PersistentVoyageService.Arrival("riding", null, null, false, null), arrival(stranger, seat));
        refused(VoyageException.Code.TOO_EARLY, () -> voyages.confirmArrival(stranger.token, client, seat), "the car has just left");
        assertEquals(4380, held(seat));
        until(start.plus(Duration.ofHours(4)).plusSeconds(600));
        live.arrive(paul.token, client, voyage);
        assertEquals(List.of("arrivé " + stranger.account + " " + clock.instant().plus(Duration.ofHours(4))), told);
        assertEquals("asked", arrival(stranger, seat).state());
        assertEquals(Map.of(seat, "asked"), kept(stranger));
        assertEquals("asked", passenger(voyage, seat).arrival().state());
        for (Login other : List.of(agent, amina, paul)) {
            refused(VoyageException.Code.NOT_FOUND, () -> voyages.confirmArrival(other.token, client, seat), "somebody else, another driver, the driver himself");
        }
        assertEquals(before + 1620, earned());

        assertEquals("paid", voyages.confirmArrival(stranger.token, client, seat).arrival().state());
        assertEquals(before + 5400, earned());
        assertEquals(0, held(seat));
        assertEquals(0, credit(stranger));
        assertEquals("paid", voyages.confirmArrival(stranger.token, client, seat).arrival().state(), "a second tap");
        clock.advance(Duration.ofHours(30).toSeconds());
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 5400, earned(), "once only");
        assertEquals(new PersistentVoyageService.Waiting(0, 0), voyages.waiting(paul.token, client));
        assertEquals(Map.of(), kept(stranger));
        org.mockito.Mockito.verify(alerts).voyageSeatPaid(paul.account, 3780);
    }

    /**
     * Founder, 29 December 2026 (« si il y'a un problème son argent sera re crédité sur son compte »): the passenger reads on
     * his seat what the assistance gave back, and the driver what is left of his share; a refund refused changes nothing.
     */
    @Test void aRefundAfterTheArrivalIsReadByBoth() {
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId(), seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(4)).plusSeconds(600));
        live.arrive(paul.token, client, voyage);
        voyages.confirmArrival(stranger.token, client, seat);
        assertEquals(0, back(seat));
        assertEquals(5400, passenger(voyage, seat).driverXaf());
        UUID incident = incidents.report(stranger.token, client, UUID.randomUUID(), seat, "other", "Il a roulé trop vite tout le long.").incidentId();
        refund(incident, seat, "rejected", 900, null);
        assertEquals(0, back(seat), "a refund refused gives nothing");
        assertEquals(5400, passenger(voyage, seat).driverXaf());
        refund(incident, seat, "approved", 900, 600);
        refund(incident, seat, "approved", 100, 0);
        assertEquals(1000, back(seat), "both came back");
        assertEquals(1000, voyages.confirmArrival(stranger.token, client, seat).refundXaf(), "the same words everywhere");
        var left = passenger(voyage, seat);
        assertEquals(4800, left.driverXaf(), "only what was taken from him");
        assertEquals(1620, left.arrival().advanceXaf());
        refund(incident, seat, "approved", 4800, 4800);
        var nothing = passenger(voyage, seat);
        assertEquals(0, nothing.driverXaf());
        assertEquals(0, nothing.arrival().advanceXaf(), "never an advance above what is left");
        assertEquals(5800, back(seat));
    }
    private int back(UUID seat) {
        return voyages.myReservations(stranger.token, client).stream().filter(r -> r.reservationId().equals(seat)).findFirst().orElseThrow().refundXaf();
    }
    /** A refund decided on this seat, as FINANCE leaves it: approved (with the driver's part) or rejected. */
    private void refund(UUID incident, UUID seat, String state, int amount, Integer taken) {
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        String message = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,text_cipher,request_mac,payload_mac,created_at) "
                + "SELECT gate_hash,?,incident_id,author_account_id,'assistance','decision','refund_review','SPEEDING_REPORTED',key_id,text_cipher,?,payload_mac,? FROM incident_message "
                + "WHERE gate_hash=? AND incident_id=? AND kind='report'", message, message.replace("-", "").repeat(2), now, gate, incident.toString());
        jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,voyage_reservation_id,client_account_id,driver_account_id,amount_xaf,fault,state,"
                + "version,decision_message_id,decided_by,decided_reason_code,decided_at,settled_by,settled_reason_code,settled_at,driver_taken_xaf,revenue_taken_xaf) "
                + "VALUES (?,?,?,'voyage',?,?,?,?,'driver',?,1,?,?,'SPEEDING_REPORTED',?,?,?,?,?,?)", gate, UUID.randomUUID().toString(), incident.toString(), seat.toString(),
                stranger.account.toString(), paul.account.toString(), amount, state, message, agent.account.toString(), now, agent.account.toString(),
                taken == null ? "NOT_JUSTIFIED" : null, now, taken, taken == null ? null : amount - taken);
    }

    /** « Après 4 heures »: never sooner than four hours after the planned arrival when the car was not seen there. */
    @Test void aSilentPassengerIsCountedFourHoursAfterTheArrival() {
        alerts();
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        clock.advance(300);
        live.arrive(paul.token, client, voyage); // five minutes after the departure
        Instant due = start.plus(Duration.ofHours(8)).truncatedTo(java.time.temporal.ChronoUnit.SECONDS);
        assertEquals(due, arrival(stranger, seat).dueAt().truncatedTo(java.time.temporal.ChronoUnit.SECONDS), "the planned arrival, then four hours");
        until(due.minusSeconds(1));
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 1620, earned());
        clock.advance(2);
        assertEquals(1, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 5400, earned());
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(clock.instant().plus(Duration.ofHours(48)), live.disputeDeadline(stranger.token, client, seat).disputeUntil(),
                "he may still contest, from the payment");
    }

    /** A car seen at the arrival ahead of its time: the four hours start there. */
    @Test void aCarSeenAtTheArrivalStartsTheFourHoursAtOnce() {
        UUID voyage = trip(0, 0).voyageId();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(3)));
        live.moved(paul.token, client, voyage, DOUALA);
        assertEquals("asked", arrival(stranger, seat).state(), "he may confirm without waiting for his driver");
        live.arrive(paul.token, client, voyage);
        assertEquals(clock.instant().plus(Duration.ofHours(4)), arrival(stranger, seat).dueAt());
    }

    /** The arrival touched by mistake is taken back with the departure. */
    @Test void anArrivalTakenBackPaysNobody() {
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        live.arrive(paul.token, client, voyage);
        live.depart(paul.token, client, voyage);
        assertEquals("riding", arrival(stranger, seat).state());
        assertNull(arrival(stranger, seat).dueAt());
        until(start.plus(Duration.ofHours(9)));
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 1620, earned());
        until(start.plus(Duration.ofHours(28)).plusSeconds(1));
        assertEquals(1, voyages.settleUnsettled(clock.instant()), "never declared again: a day after the planned arrival, as before");
        assertEquals(before + 5400, earned());
    }

    /** At a stopover, those who get off there are asked, and nobody else. */
    @Test void aStopoverAsksOnlyThoseWhoGetOffThere() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        UUID edea = onBoard(stranger, voyage, 0, 1), douala = onBoard(agent, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(90));
        live.stopArrived(paul.token, client, voyage, 1);
        assertEquals("asked", arrival(stranger, edea).state());
        assertEquals("riding", arrival(agent, douala).state());
        assertEquals(1, told.stream().filter(line -> line.startsWith("arrivé")).count());
        voyages.confirmArrival(stranger.token, client, edea);
        refused(VoyageException.Code.TOO_EARLY, () -> voyages.confirmArrival(agent.token, client, douala));
        assertEquals(0, held(edea));
        assertEquals(4380, held(douala));
    }

    /** « Reprise au chauffeur »: reported, the money waits for a person, who gives everything back, the advance too. */
    @Test void aReportStopsThePaymentAndARefundTakesTheAdvanceBack() {
        var alerts = alerts();
        var assistance = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages);
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(2)));
        incidents.report(stranger.token, client, UUID.randomUUID(), seat, "other", "Il nous a laissés sur la route, voiture en panne.");
        live.arrive(paul.token, client, voyage);
        assertEquals("asked", passenger(voyage, seat).arrival().state(), "the driver is never told about the report");
        assertEquals(Map.of(seat, "disputed"), kept(stranger));
        // What he received has already left: a withdrawal of all his earnings.
        Ledger.post(jdbc, gate, "essai-retrait:" + seat, clock.instant(), List.of(new Ledger.Line(Ledger.earnings(paul.account.toString()), "provider:fake", before + 1620)));
        assertEquals(0, earned());
        until(start.plus(Duration.ofHours(30)));
        assertEquals(0, voyages.settleUnsettled(clock.instant()), "a person decides");
        char[] agentSession = reopen(agent);
        var waiting = assistance.unsettled(agent.token, client, agentSession);
        assertEquals(List.of(seat), waiting.stream().map(PersistentVoyageService.UnsettledSeat::reservationId).toList());
        assertNotNull(waiting.getFirst().boardedAt());
        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, seat, "absent", "MISSED_THE_CAR"));
        assistance.settle(agent.token, client, agentSession, seat, "client", "BREAKDOWN");
        assertEquals("cancelled_by_driver", stateOf(seat));
        assertEquals(6000, credit(stranger), "the whole price");
        org.mockito.Mockito.verify(alerts).voyageAdvanceBack(paul.account, 1620);
        assertEquals(-1620, earned(), "his next gains fill it");
        assertEquals(0, held(seat));
        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, seat, "client", "BREAKDOWN"));
        assertEquals(6000, credit(stranger), "refunded once");
        assertEquals(new PersistentVoyageService.Waiting(0, 0), voyages.waiting(paul.token, client));

        UUID next = trip(0, 0).voyageId();
        UUID other = onBoard(agent, next, 0, 2);
        until(start);
        live.depart(paul.token, client, next);
        assertEquals(0, earned(), "the next advance fills the hole first");
        until(start.plus(Duration.ofHours(4)));
        voyages.confirmArrival(agent.token, client, other);
        assertEquals(3780, earned());
    }

    /** The night check of the accounts knows the advance, the rest and the advance taken back. */
    @Test void theNightCheckAcceptsTheAdvanceTheRestAndTheTakeBack() {
        var guard = watch();
        var assistance = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages);
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId();
        UUID happy = onBoard(amina, voyage, 0, 2), sorry = onBoard(stranger, voyage, 0, 2);
        assertEquals(2 * 1620, Ledger.spendable(jdbc, gate, Ledger.earnings(paul.account.toString())), "the advance can be spent");
        nightIsQuiet(guard);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(4)));
        voyages.confirmArrival(amina.token, client, happy);
        incidents.report(stranger.token, client, UUID.randomUUID(), sorry, "other", "Il nous a laissés sur la route, voiture en panne.");
        assistance.settle(agent.token, client, reopen(agent), sorry, "client", "BREAKDOWN");
        assertEquals(5400, Ledger.spendable(jdbc, gate, Ledger.earnings(paul.account.toString())));
        assertEquals(6000, Ledger.spendable(jdbc, gate, Ledger.account(stranger.account.toString())));
        nightIsQuiet(guard);
        var told = guard.look().told();
        assertTrue(told.stream().allMatch(line -> line.contains("sans_sceau=0")), told::toString);
    }

    /** He reported, then says all the same that he has arrived: his word pays the driver. */
    @Test void aPassengerWhoReportedMayStillConfirm() {
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        incidents.report(stranger.token, client, UUID.randomUUID(), seat, "safety", "Il conduit trop vite depuis le départ.");
        until(start.plus(Duration.ofHours(4)));
        live.arrive(paul.token, client, voyage);
        voyages.confirmArrival(stranger.token, client, seat);
        assertEquals(before + 5400, earned());
    }

    /** The confirmation, twice at the same moment, and the payment of the four hours: the driver is paid once. */
    @Test void twoConfirmationsAndTheSweepPayOnce() throws Exception {
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(4)));
        live.arrive(paul.token, client, voyage);
        clock.advance(Duration.ofHours(4).toSeconds() + 1);
        var pool = java.util.concurrent.Executors.newFixedThreadPool(3);
        try {
            var gun = new java.util.concurrent.CountDownLatch(1);
            var all = new ArrayList<java.util.concurrent.Future<?>>();
            for (int i = 0; i < 2; i++) all.add(pool.submit(() -> { gun.await(); return voyages.confirmArrival(stranger.token.clone(), client, seat); }));
            all.add(pool.submit(() -> { gun.await(); return voyages.settleUnsettled(clock.instant()); }));
            gun.countDown();
            for (var one : all) one.get(60, java.util.concurrent.TimeUnit.SECONDS);
        } finally { pool.shutdownNow(); }
        assertEquals(before + 5400, earned());
        assertEquals(0, held(seat));
    }

    /** Seen at the arrival, « Je suis arrivé » forgotten: the end of the voyage by itself asks the passenger and starts the hours. */
    @Test void aForgottenArrivalStillAsksThePassenger() {
        alerts();
        for (boolean phoneOff : new boolean[] { false, true }) {
            told.clear();
            UUID voyage = trip(0, 0).voyageId();
            long before = earned();
            UUID seat = onBoard(stranger, voyage, 0, 2);
            until(start);
            live.depart(paul.token, client, voyage);
            until(start.plus(Duration.ofHours(4)));
            live.moved(paul.token, client, voyage, DOUALA);
            if (phoneOff) {
                until(start.plus(Duration.ofHours(16)).plusSeconds(60));
                live.sweep();
            } else {
                clock.advance(46 * 60);
                refused(VoyageException.Code.NOT_ON_ROAD, () -> live.moved(paul.token, client, voyage, DOUALA));
            }
            Instant due = clock.instant().plus(Duration.ofHours(4));
            assertEquals(List.of("arrivé " + stranger.account + " " + due), told, "phone off: " + phoneOff);
            assertEquals(due, arrival(stranger, seat).dueAt());
            live.arrive(paul.token, client, voyage);
            live.sweep();
            assertEquals(1, told.size(), "asked once");
            until(due.plusSeconds(1));
            assertEquals(1, voyages.settleUnsettled(clock.instant()));
            assertEquals(before + 5400, earned());
        }
    }

    /** The code typed after « Je suis arrivé »: his hours start then, and he is asked. */
    @Test void aCodeTypedAfterTheArrivalStartsTheHours() {
        alerts();
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2);
        long before = earned();
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofHours(4)));
        live.arrive(paul.token, client, voyage);
        assertEquals(List.of(), told);
        voyages.board(paul.token, client, voyage, code(stranger, seat));
        Instant due = clock.instant().plus(Duration.ofHours(4));
        assertEquals(due, arrival(stranger, seat).dueAt());
        live.sweep();
        live.sweep();
        assertEquals(List.of("arrivé " + stranger.account + " " + due), told);
        until(due.plusSeconds(1));
        assertEquals(1, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 5400, earned());
    }

    /** Started after the planned arrival: never paid by itself, never forgotten either. */
    @Test void aVoyageStartedAfterItsArrivalGoesToTheAssistance() {
        alerts();
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start.plus(Duration.ofHours(5)));
        live.depart(paul.token, client, voyage);
        live.arrive(paul.token, client, voyage);
        assertNull(arrival(stranger, seat).dueAt());
        live.sweep();
        assertEquals(List.of("arrivé " + stranger.account + " null"), told, "asked, without any promise");
        until(start.plus(Duration.ofHours(30)));
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 1620, earned());
        assertEquals(List.of(seat), toSettle());
    }
    private List<UUID> toSettle() {
        return new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages).unsettled(agent.token, client, reopen(agent))
                .stream().map(PersistentVoyageService.UnsettledSeat::reservationId).toList();
    }

    /** A false position at the arrival, a few minutes after the departure: no hour gained, and the question at the right time. */
    @Test void aFalsePositionPaysNobodySooner() {
        UUID voyage = trip(0, 0).voyageId();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        clock.advance(600);
        live.moved(paul.token, client, voyage, DOUALA);
        live.arrive(paul.token, client, voyage);
        Instant due = arrival(stranger, seat).dueAt();
        assertFalse(due.isBefore(start.plus(Duration.ofHours(8)).minusSeconds(1)), "the planned arrival, then four hours");
        live.sweep();
        assertEquals(List.of(), told, "he is still in the car");
        until(start.plus(Duration.ofHours(4)).plusSeconds(1));
        live.sweep();
        live.sweep();
        assertEquals(List.of("arrivé " + stranger.account + " " + due), told);
    }

    /** « Je suis arrivé », then the voyage cancelled: nobody is paid by himself behind the assistance. */
    @Test void anArrivalThenACancellationPaysNobodyByItself() {
        var alerts = alerts();
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        live.arrive(paul.token, client, voyage);
        voyages.cancel(paul.token, client, voyage, "BREAKDOWN");
        org.mockito.Mockito.verify(alerts).voyageCancelledOnBoard(stranger.account);
        until(start.plus(Duration.ofHours(40)));
        live.sweep();
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        assertEquals(before + 1620, earned());
        assertEquals(List.of(seat), toSettle());
    }

    /** Cancelled before the departure, somebody already on board: everything comes back, the driver's advance too. */
    @Test void aVoyageThatNeverLeftGivesEverythingBack() {
        var alerts = alerts();
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        voyages.cancel(paul.token, client, voyage, "BREAKDOWN");
        voyages.cancel(paul.token, client, voyage, "BREAKDOWN");
        assertEquals(List.of("cancelled_by_driver", 6000L, before, 0L), List.of(stateOf(seat), credit(stranger), earned(), held(seat)));
        org.mockito.Mockito.verify(alerts).voyageCancelled(stranger.account, 6000);
        org.mockito.Mockito.verify(alerts).voyageAdvanceBack(paul.account, 1620);
        org.mockito.Mockito.verify(alerts, org.mockito.Mockito.never()).voyageCancelledOnBoard(org.mockito.ArgumentMatchers.any());
        assertEquals(List.of(), toSettle());
    }

    /** A code obtained days ahead gives no money: three hours before the stop at the soonest. */
    @Test void nobodyBoardsDaysAhead() {
        Instant leaves = clock.instant().plus(Duration.ofHours(30));
        UUID voyage = leaving(leaves, "Yaoundé", "Douala").voyageId();
        UUID seat = paidSeat(stranger, voyage, 0, 1);
        long before = earned();
        String code = code(stranger, seat);
        refused(VoyageException.Code.TOO_EARLY, () -> voyages.board(paul.token, client, voyage, code));
        assertEquals(List.of("confirmed", before, 5000L), List.of(stateOf(seat), earned(), held(seat)));
        until(leaves.minus(Duration.ofHours(3)).plusSeconds(1));
        assertEquals("boarded", voyages.board(paul.token, client, voyage, code).state());
        assertEquals(before + 1350, earned());
    }

    /** The driver's words for his stops are erased a few days after the voyage. */
    @Test void theMeetingPlacesAreErasedAfterwards() {
        var meetings = meetings(alerts());
        UUID voyage = trip(0, 0).voyageId();
        meetings.meet(paul.token, client, voyage, 0, "Devant la pharmacie de Mvan");
        assertEquals(0, meetings.sweep(start.plus(Duration.ofDays(2))));
        assertEquals(1, meetings.sweep(start.plus(Duration.ofDays(3)).plusSeconds(1)));
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_meeting WHERE gate_hash=?"));
    }

    /** A voyage cancelled under way with somebody on board: neither paid nor refunded by itself. */
    @Test void aVoyageCancelledUnderWayWaitsForTheAssistance() {
        alerts();
        UUID voyage = trip(0, 0).voyageId();
        long before = earned();
        UUID seat = onBoard(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        voyages.cancel(paul.token, client, voyage, "BREAKDOWN");
        assertEquals(before + 1620, earned());
        until(start.plus(Duration.ofHours(40)));
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        var waiting = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages).unsettled(agent.token, client, reopen(agent));
        assertEquals(List.of(seat), waiting.stream().map(PersistentVoyageService.UnsettledSeat::reservationId).toList());
    }

    // ---- Where the passengers join the car ----

    private com.waka.mobility.voyage.VoyageMeetingService meetings(com.waka.notifications.DriverAlerts alerts) {
        var service = new com.waka.mobility.voyage.VoyageMeetingService(sessions, jdbc, new ProfileCrypto(keys[11], keys[12], "test-key", new SecureRandom()));
        service.useAlerts(alerts);
        return service;
    }

    @Test void theDriverSaysWhereEverybodyMeets() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        var meetings = meetings(alerts);
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2), further = paidSeat(agent, voyage, 1, 2);
        UUID unpaid = seat(amina, voyage, 0, 2, "awaiting_payment");
        for (Login other : List.of(amina, stranger, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> meetings.meet(other.token, client, voyage, 0, "Devant la pharmacie de Mvan"), "not his voyage");
            refused(VoyageException.Code.NOT_FOUND, () -> meetings.mine(other.token, client, voyage), "not his voyage");
        }
        for (String wrong : new String[] { null, "", "  ", "ab", "x".repeat(161), "Pharmacie\u202e" }) {
            refused(VoyageException.Code.INVALID_REQUEST, () -> meetings.meet(paul.token, client, voyage, 0, wrong), String.valueOf(wrong));
        }
        for (String contact : List.of("Appelle-moi au 677 12 34 56", "paul@exemple.cm")) {
            refused(VoyageException.Code.CONTACT_BLOCKED, () -> meetings.meet(paul.token, client, voyage, 0, contact), contact);
        }
        refused(VoyageException.Code.INVALID_REQUEST, () -> meetings.meet(paul.token, client, voyage, 2, "Akwa, rond-point"), "nobody boards at the arrival");
        assertEquals("Devant la pharmacie de Mvan", meetings.meet(paul.token, client, voyage, 0, "  Devant la   pharmacie de Mvan ").meetings().getFirst().place());
        meetings.meet(paul.token, client, voyage, 0, "Devant la pharmacie de Mvan");
        org.mockito.Mockito.verify(alerts).voyageMeetingSet(stranger.account);
        org.mockito.Mockito.verifyNoMoreInteractions(alerts);
        assertEquals("Devant la pharmacie de Mvan", meetings.of(stranger.token, client, seat).place());
        assertNull(meetings.of(agent.token, client, further).place(), "his own stop");
        refused(VoyageException.Code.NOT_FOUND, () -> meetings.of(amina.token, client, unpaid), "not paid");
        refused(VoyageException.Code.NOT_FOUND, () -> meetings.of(amina.token, client, seat), "somebody else's seat");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_meeting WHERE gate_hash=? AND CONVERT(place_cipher USING latin1) LIKE '%pharmacie%'"), "encrypted");
        for (int i = 2; i <= 10; i++) meetings.meet(paul.token, client, voyage, 0, "Devant la pharmacie, porte " + i);
        refused(VoyageException.Code.RATE_LIMITED, () -> meetings.meet(paul.token, client, voyage, 0, "Encore ailleurs"), "ten times at most");
        until(start);
        live.depart(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> meetings.meet(paul.token, client, voyage, 0, "Trop tard"), "the car has left");
        assertEquals("Edéa, station Total", meetings.meet(paul.token, client, voyage, 1, "Edéa, station Total").meetings().getLast().place());
    }

    /** « il doit donner son code voilà c'est très important »: picked up at home, he boards with the same code. */
    @Test void aPassengerIsPickedUpAtHomeAndGivesHisCodeThere() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        var meetings = meetings(alerts);
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2);
        String home = "Biyem-Assi, carrefour Acacias, portail bleu";
        for (Login other : List.of(amina, paul, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> meetings.ask(other.token, client, seat, home), "somebody else's seat");
            refused(VoyageException.Code.NOT_FOUND, () -> meetings.withdraw(other.token, client, seat), "somebody else's seat");
        }
        refused(VoyageException.Code.CONTACT_BLOCKED, () -> meetings.ask(stranger.token, client, seat, "Portail bleu, 699887766"));
        assertEquals("asked", meetings.ask(stranger.token, client, seat, home).pickup().state());
        meetings.ask(stranger.token, client, seat, home);
        org.mockito.Mockito.verify(alerts).voyagePickupAsked(paul.account);
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_pickup WHERE gate_hash=? AND CONVERT(place_cipher USING latin1) LIKE '%Acacias%'"), "encrypted");
        assertEquals(home, meetings.mine(paul.token, client, voyage).pickups().getFirst().place());

        Instant at = start.minus(Duration.ofMinutes(40)).truncatedTo(java.time.temporal.ChronoUnit.MINUTES);
        for (Login other : List.of(amina, stranger, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> meetings.answer(other.token, client, voyage, seat, true, at), "not his voyage");
        }
        UUID another = trip(0, 0).voyageId();
        refused(VoyageException.Code.NOT_FOUND, () -> meetings.answer(paul.token, client, another, seat, true, at), "a seat of another voyage");
        refused(VoyageException.Code.INVALID_REQUEST, () -> meetings.answer(paul.token, client, voyage, seat, true, start.plusSeconds(120)), "after the departure");
        refused(VoyageException.Code.INVALID_REQUEST, () -> meetings.answer(paul.token, client, voyage, seat, true, clock.instant().minusSeconds(3600)), "in the past");
        refused(VoyageException.Code.INVALID_REQUEST, () -> meetings.answer(paul.token, client, voyage, seat, true, null), "without a time");
        meetings.answer(paul.token, client, voyage, seat, true, at);
        meetings.answer(paul.token, client, voyage, seat, true, at);
        org.mockito.Mockito.verify(alerts).voyagePickupAnswered(stranger.account, at);
        var seen = meetings.of(stranger.token, client, seat);
        assertEquals(List.of("accepted", at, home), List.of(seen.pickup().state(), seen.pickup().pickupAt(), seen.pickup().place()));
        assertFalse(seen.askable());

        // The driver promised to come: waiting at the stop is no proof that this passenger is absent.
        until(start);
        live.depart(paul.token, client, voyage);
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(12)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, seat));
        assertEquals("boarded", voyages.board(paul.token, client, voyage, code(stranger, seat)).state());
        assertEquals(1, meetings.sweep(clock.instant()));
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_pickup WHERE gate_hash=? AND place_cipher IS NOT NULL"), "his home is forgotten");
        assertEquals(List.of(), meetings.mine(paul.token, client, voyage).pickups());
    }

    @Test void aPickupIsRefusedWithdrawnOrTooLate() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        var meetings = meetings(alerts);
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2), other = paidSeat(agent, voyage, 0, 2);
        meetings.ask(stranger.token, client, seat, "Nkolbisson, école publique");
        meetings.answer(paul.token, client, voyage, seat, false, null);
        org.mockito.Mockito.verify(alerts).voyagePickupAnswered(stranger.account, null);
        var refused = meetings.of(stranger.token, client, seat);
        assertEquals("refused", refused.pickup().state());
        assertNull(refused.pickup().place(), "erased with the refusal");
        assertTrue(refused.askable(), "somewhere nearer, perhaps");
        for (int i = 2; i <= 5; i++) meetings.ask(stranger.token, client, seat, "Carrefour numéro " + i);
        refused(VoyageException.Code.RATE_LIMITED, () -> meetings.ask(stranger.token, client, seat, "Encore un"), "five times at most");
        assertEquals("withdrawn", meetings.withdraw(stranger.token, client, seat).pickup().state());
        meetings.withdraw(stranger.token, client, seat);
        org.mockito.Mockito.verify(alerts).voyagePickupWithdrawn(paul.account);
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_pickup WHERE gate_hash=? AND place_cipher IS NOT NULL"));
        until(start.minus(Duration.ofMinutes(29)));
        refused(VoyageException.Code.DEPARTED, () -> meetings.ask(agent.token, client, other, "Chez moi, à Mvan"), "half an hour before at the latest");
    }

    private int count(String sql) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate);
        return value == null ? 0 : value;
    }

    private static GeoPoint point(String latitude, String longitude) { return new GeoPoint(new BigDecimal(latitude), new BigDecimal(longitude)); }
    private static void refused(AdminException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(AdminException.class, operation::run).code());
    }
    private static void refused(VoyageException.Code code, Runnable operation) { refused(code, operation, code.name()); }
    private static void refused(VoyageException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(VoyageException.class, operation::run, reason).code(), reason);
    }

    private static VehicleFields car(String plate, int total) { return new VehicleFields("Toyota", "Hiace", 2019, "Blanc", plate, total, 4, "holder"); }

    private void approve(Login driver, String plate, int total) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car(plate, total));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : applications.requirements(driver.token, client, app)) {
            if (requirement.requiredForSubmission()) {
                documents.upload(driver.token, client, app, requirement.code(), UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
            }
        }
        IdentityVideoFixtures.accepted(jdbc, gate, driver.account, clock.instant());
        applications.submit(driver.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : WAIVED) waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET",
                null, detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null)
                        .map(r -> EndDates.accepted(r)).toList(), waivers);
        clock.advance(61);
    }

    private byte[] secret;
    private char[] openSession(Login who) {
        secret = decode(admin.enroll(who.token, client).secret());
        admin.confirmEnrollment(who.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        return reopen(who);
    }
    private char[] reopen(Login who) {
        try (var grant = admin.open(who.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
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
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId()); }
    }

    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class FakeProvider implements PaymentProvider {
        private final Map<String, Status> statuses = new java.util.HashMap<>();
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            return new Started("fk-" + reference);
        }
        @Override public Status payment(String reference) { return statuses.getOrDefault(reference, new Status(State.PENDING, null, null)); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) {
            return new Started("fk-" + reference);
        }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
        void paid(UUID id, long amount) { statuses.put("fk-" + id, new Status(State.SUCCEEDED, amount, "XAF")); }
    }

    private static final class CapturingGateway implements SmsGateway {
        private char[] code;
        @Override public Submission send(SmsMessage message) {
            if (code != null) Arrays.fill(code, '\0');
            code = message.code(); return Submission.ACCEPTED;
        }
    }

    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-11T08:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
