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
 * Real opt-in MySQL/V79, founder's decisions of 15 December 2026 (« Les passagers payés », « Les deux téléphones »): who may
 * see the car of a voyage, from when until when, and what is left of its position afterwards.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class VoyageLiveMySqlVerificationTest {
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
                for (String table : List.of("driver_piece_review", "incident_message", "incident", "ledger_entry", "payment", "driver_trial", "voyage_late_notice", "voyage_live", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "voyage_vehicle_seats", "identity_profile_command", "identity_profile",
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

    /** Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »). */
    @Test void theServerCalculatesEveryTimeFromTheDeparture() {
        var view = planned(UUID.randomUUID(), inThreeHours(), 30);
        assertEquals(List.of("Yaoundé, gare de Mvan", "Edéa", "Douala"), view.stops().stream().map(PersistentVoyageService.Stop::place).toList());
        assertEquals(List.of(start, start.plus(Duration.ofMinutes(100)), start.plus(Duration.ofMinutes(170))),
                view.stops().stream().map(PersistentVoyageService.Stop::plannedAt).toList(), "the time the car leaves each stop");
        assertEquals(List.of(new PersistentVoyageService.StopTimes(start, 0), new PersistentVoyageService.StopTimes(start.plus(Duration.ofMinutes(70)), 30),
                new PersistentVoyageService.StopTimes(start.plus(Duration.ofMinutes(170)), 0)), view.times(), "1 h of road and 10 min of margin");
        var row = jdbc.queryForMap("SELECT place_id,wait_minutes,arrives_at,planned_at,latitude,longitude,arrived_at,left_at FROM voyage_stop "
                + "WHERE gate_hash=? AND voyage_id=? AND stop_index=1", gate, view.voyageId().toString());
        assertEquals("eda", row.get("place_id"));
        assertEquals(30, ((Number) row.get("wait_minutes")).intValue());
        assertEquals(new BigDecimal("3.799000"), row.get("latitude"));
        assertNull(row.get("arrived_at"));
        assertNull(row.get("left_at"));
        assertEquals(view.times(), voyages.mine(paul.token, client).getFirst().times(), "read again the same");
        // Who boards at Edéa boards when the car leaves it: the money rules read that time, as before.
        var seat = voyages.reserve(stranger.token, client, UUID.randomUUID(), view.voyageId(), 1, 2, 1);
        assertEquals(start.plus(Duration.ofMinutes(100)), seat.boardingAt());
    }

    @Test void aVoyageOfBeforeShowsItsTimesAsTyped() {
        var view = trip(0, 0);
        assertEquals(view.stops().stream().map(s -> new PersistentVoyageService.StopTimes(s.plannedAt(), 0)).toList(), view.times());
    }

    @Test void anEngineThatDoesNotAnswerPublishesNothing() {
        engineDown = true;
        refused(VoyageException.Code.ROUTE_UNAVAILABLE, () -> planned(UUID.randomUUID(), inThreeHours(), 30));
        assertEquals(0, count("SELECT COUNT(*) FROM voyage WHERE gate_hash=?"));
    }

    @Test void theRulesOfAVoyageStillApply() {
        refused(VoyageException.Code.INVALID_REQUEST, () -> planned(UUID.randomUUID(), clock.instant().plus(Duration.ofMinutes(30)), 30),
                "an hour's notice at least");
        legSeconds = 30 * 3_600; // two roads not read yet (those of Edéa are kept for the day)
        refused(VoyageException.Code.INVALID_REQUEST, () -> voyages.publishPlanned(paul.token, client, UUID.randomUUID(), inThreeHours(),
                List.of(at("yde", null, 0), at("nkb", null, 30), at("dla", null, 0)), 4, PRICES, 0, 0), "48 hours at most");
        legSeconds = 3_600;
        refused(VoyageException.Code.UNKNOWN_PLACE, () -> voyages.publishPlanned(paul.token, client, UUID.randomUUID(), inThreeHours(),
                List.of(at("yde", null, 0), at("bafoussam", null, 0)), 4, Map.of("0-1", 3000), 0, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> voyages.publishPlanned(paul.token, client, UUID.randomUUID(), inThreeHours(),
                List.of(at("yde", null, 0), at("dla", null, 0)), 4, PRICES, 0, 0), "a price for each pair of stops, no more");
        refused(VoyageException.Code.DRIVER_NOT_ALLOWED, () -> voyages.publishPlanned(stranger.token, client, UUID.randomUUID(), inThreeHours(),
                List.of(at("yde", null, 0), at("dla", null, 0)), 4, Map.of("0-1", 3000), 0, 0));
        assertEquals(0, count("SELECT COUNT(*) FROM voyage WHERE gate_hash=?"));
    }

    @Test void theSameKeyGivesTheSameVoyageEvenIfTheRoadChanged() {
        UUID key = UUID.randomUUID();
        Instant departure = inThreeHours();
        var first = planned(key, departure, 30);
        legSeconds = 4_000;
        var again = planned(key, departure, 30);
        assertEquals(first.voyageId(), again.voyageId());
        assertTrue(again.idempotentReplay());
        assertEquals(first.times(), again.times());
        refused(VoyageException.Code.IDEMPOTENCY_KEY_REUSED, () -> planned(key, departure, 45));
        assertEquals(1, count("SELECT COUNT(*) FROM voyage WHERE gate_hash=?"));
    }

    // ---- Founder, 22 December 2026: « un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une escale » ----

    private final List<String> told = new java.util.concurrent.CopyOnWriteArrayList<>();
    private final com.waka.notifications.ClientAlerts phones = new com.waka.notifications.ClientAlerts() {
        @Override public void driverNear(UUID who, int minutes) { }
        @Override public void driverArrived(UUID who) { }
        @Override public void voyageAtStop(UUID who, String place, Instant leavesAt) { told.add("escale " + who + " " + place + " " + leavesAt); }
        @Override public void voyageLate(UUID who, String place, int minutes, Instant expectedAt) {
            told.add("retard " + who + " " + place + " " + minutes + " " + expectedAt);
        }
    };
    private void until(Instant when) { clock.advance(Duration.between(clock.instant(), when).getSeconds()); }
    private Instant minutes(long after) { return start.plus(Duration.ofMinutes(after)); }

    @Test void onlyItsDriverMarksAStopoverAndOnlyOnTheRoad() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        paidSeat(stranger, voyage, 1, 2);
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.stopArrived(paul.token, client, voyage, 1), "before the departure");
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.stopLeft(paul.token, client, voyage, 1), "before the departure");
        until(start);
        live.depart(paul.token, client, voyage);
        for (Login other : List.of(amina, stranger, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> live.stopArrived(other.token, client, voyage, 1), "another driver, a passenger");
            refused(VoyageException.Code.NOT_FOUND, () -> live.stopLeft(other.token, client, voyage, 1), "another driver, a passenger");
        }
        for (int index : new int[] { 0, 2, 3, -1 }) {
            refused(VoyageException.Code.INVALID_REQUEST, () -> live.stopArrived(paul.token, client, voyage, index), "the departure, the arrival, no stop");
            refused(VoyageException.Code.INVALID_REQUEST, () -> live.stopLeft(paul.token, client, voyage, index), "the departure, the arrival, no stop");
        }
        live.arrive(paul.token, client, voyage);
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.stopArrived(paul.token, client, voyage, 1), "the voyage is over");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_stop WHERE gate_hash=? AND (arrived_at IS NOT NULL OR left_at IS NOT NULL)"));
        assertTrue(told.isEmpty());
    }

    @Test void aSecondTapChangesNothing() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        paidSeat(stranger, voyage, 1, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(90));
        live.stopArrived(paul.token, client, voyage, 1);
        clock.advance(300);
        assertEquals(minutes(90), live.stopArrived(paul.token, client, voyage, 1).timings().get(1).arrivedAt());
        until(minutes(125));
        live.stopLeft(paul.token, client, voyage, 1);
        clock.advance(300);
        var timing = live.stopLeft(paul.token, client, voyage, 1).timings().get(1);
        assertEquals(List.of(minutes(90), minutes(125)), List.of(timing.arrivedAt(), timing.leftAt()));
        assertEquals(1, told.stream().filter(line -> line.startsWith("escale")).count());
    }

    @Test void aDelayMovesTheTimesThatFollow() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        UUID seat = paidSeat(stranger, voyage, 0, 2);
        until(minutes(5));
        assertEquals(minutes(175), live.depart(paul.token, client, voyage).timings().get(2).expectedArrival(), "left 5 minutes late");
        until(minutes(90));
        var timings = live.stopArrived(paul.token, client, voyage, 1).timings();
        assertEquals(List.of(minutes(90), minutes(120), minutes(190)),
                List.of(timings.get(1).expectedArrival(), timings.get(1).expectedLeave(), timings.get(2).expectedArrival()), "20 minutes late at Edéa");
        assertEquals(timings, live.follow(stranger.token, client, seat).timings(), "the passenger reads the same times");
        until(minutes(110));
        timings = live.stopLeft(paul.token, client, voyage, 1).timings();
        assertEquals(minutes(180), timings.get(2).expectedArrival(), "left 10 minutes late");
        assertEquals(new VoyageLiveService.StopTiming(minutes(170), minutes(170), 0, null, null, minutes(180), minutes(180)), timings.get(2));
        assertEquals(minutes(170), voyages.mine(paul.token, client).getFirst().stops().get(2).plannedAt(), "the planned times themselves never change");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_late_notice WHERE gate_hash=?"), "under 15 minutes nobody is told");
        assertTrue(told.isEmpty());
    }

    @Test void anEarlyCarNeverMovesTheTimesEarlier() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        until(minutes(-20));
        live.depart(paul.token, client, voyage);
        until(minutes(60));
        var timings = live.stopArrived(paul.token, client, voyage, 1).timings();
        assertEquals(List.of(minutes(60), minutes(100), minutes(170)),
                List.of(timings.get(1).expectedArrival(), timings.get(1).expectedLeave(), timings.get(2).expectedArrival()));
        until(minutes(90));
        assertEquals(minutes(170), live.stopLeft(paul.token, client, voyage, 1).timings().get(2).expectedArrival());
    }

    @Test void theStopoverTellsWhoBoardsThereAndTheDelayWhoStillTravels() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        paidSeat(stranger, voyage, 1, 2);
        seat(agent, voyage, 0, 2, "boarded");
        seat(amina, voyage, 1, 2, "awaiting_payment");
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(95));
        live.stopArrived(paul.token, client, voyage, 1);
        assertEquals(List.of("escale " + stranger.account + " Edéa " + minutes(125)), told,
                "the paid passenger who boards there alone, with the place of the list and the time the car leaves again");
        told.clear();
        until(minutes(125));
        live.stopLeft(paul.token, client, voyage, 1);
        assertEquals(Set.of("retard " + stranger.account + " Douala 25 " + minutes(195), "retard " + agent.account + " Douala 25 " + minutes(195)),
                Set.copyOf(told));
        assertEquals(2, told.size());
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_late_notice WHERE gate_hash=?"));
        clock.advance(60);
        live.stopLeft(paul.token, client, voyage, 1);
        assertEquals(2, told.size(), "once per stopover");
    }

    /** Final review, 22 December 2026: Edéa crossed without a word, the driver at Douala ends his voyage; nobody is told late. */
    @Test void aStopoverTheCarAlreadyPassedChangesNothingAndTellsNobody() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        paidSeat(stranger, voyage, 1, 2);
        seat(agent, voyage, 0, 2, "boarded");
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(170));
        live.moved(paul.token, client, voyage, DOUALA);
        assertEquals(2, live.mine(paul.token, client, voyage).reachedIndex());
        assertNull(live.stopArrived(paul.token, client, voyage, 1).timings().get(1).arrivedAt(), "too late to say it reached Edéa");
        clock.advance(60);
        assertNull(live.stopLeft(paul.token, client, voyage, 1).timings().get(1).leftAt(), "too late to say it left Edéa");
        assertTrue(told.isEmpty(), "nobody is told of a stopover already behind");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_late_notice WHERE gate_hash=?"));
    }

    @Test void aVoyageOfBeforeIsFollowedAsBefore() {
        UUID voyage = trip(0, 0).voyageId();
        UUID seat = paidSeat(stranger, voyage, 1, 2);
        assertEquals(List.of(new VoyageLiveService.StopTiming(start, start, 0, null, null, start, start),
                new VoyageLiveService.StopTiming(minutes(180), minutes(180), 0, null, null, minutes(180), minutes(180)),
                new VoyageLiveService.StopTiming(minutes(240), minutes(240), 0, null, null, minutes(240), minutes(240))),
                live.follow(stranger.token, client, seat).timings(), "its typed times, without any stopover");
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(200));
        var timings = live.stopArrived(paul.token, client, voyage, 1).timings();
        assertEquals(List.of(minutes(200), minutes(260)), List.of(timings.get(1).expectedLeave(), timings.get(2).expectedArrival()));
        assertEquals(List.of("escale " + stranger.account + " null " + minutes(200)), told, "a place the driver typed never reaches a lock screen");
    }

    @Test void aVillageIsNoticedByItsOwnPoint() {
        start = inThreeHours();
        UUID voyage = voyages.publishPlanned(paul.token, client, UUID.randomUUID(), start, List.of(at("yde", null, 0), at("nkb", null, 15),
                at("dla", null, 0)), 4, PRICES, 0, 0).voyageId();
        until(start);
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, YAOUNDE);
        assertEquals(0, live.mine(paul.token, client, voyage).reachedIndex());
        clock.advance(600);
        live.moved(paul.token, client, voyage, point("3.87", "11.468"));
        assertEquals(0, live.mine(paul.token, client, voyage).reachedIndex(), "2 km from Nkolbisson: not there yet");
        clock.advance(600);
        live.moved(paul.token, client, voyage, point("3.875", "11.455"));
        assertEquals(1, live.mine(paul.token, client, voyage).reachedIndex(), "within 1.5 km of the village");
    }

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

    /** Founder, 15 December 2026: a passenger driven to Douala without giving his code cancelled and got 70 % back. */
    @Test void onceTheCarHasLeftAPaidSeatIsNoLongerCancelled() {
        UUID voyage = trip(0, 0).voyageId();
        UUID before = paidSeat(stranger, voyage, 0, 2), aboard = paidSeat(stranger, voyage, 0, 2);
        clock.advance(Duration.ofMinutes(179).toSeconds());
        UUID unpaid = seat(agent, voyage, 0, 2, "awaiting_payment");
        var cancelled = voyages.cancelReservation(stranger.token, client, before);
        assertEquals(List.of("cancelled_by_client", 4200, 30), List.of(cancelled.state(), cancelled.refundXaf(), cancelled.feePercent()),
                "the car is still there: the late fee, as before");
        live.depart(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(stranger.token, client, aboard));
        assertEquals(cancelled.refundXaf(), voyages.cancelReservation(stranger.token, client, before).refundXaf(), "cancelled before: the same answer");
        assertEquals("cancelled_by_client", voyages.cancelReservation(agent.token, client, unpaid).state(), "nothing was paid: it simply ends");
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(10)));
        live.arrive(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(stranger.token, client, aboard));
        clock.advance(Duration.ofDays(1).toSeconds());
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(stranger.token, client, aboard));
        assertEquals("confirmed", stateOf(aboard));
        assertEquals(6000, held(aboard), "not a franc has moved");
        // The driver still settles it: the code given late, or the absence of who missed the car.
        assertEquals("no_show", voyages.markNoShow(paul.token, client, voyage, aboard).state());
        assertEquals(0, held(aboard));
    }

    /** Founder, 15 December 2026, « Tout lui rendre après 1 h »: counted from each passenger's own stop, only if the driver never started. */
    @Test void anHourAfterADepartureThatNeverCameEverythingIsGivenBack() {
        UUID voyage = trip(0, 0).voyageId();
        UUID tooSoon = paidSeat(stranger, voyage, 0, 2), patient = paidSeat(agent, voyage, 0, 2), further = paidSeat(stranger, voyage, 1, 2);
        long paul0 = Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString()));
        clock.advance(Duration.between(clock.instant(), start.plus(Duration.ofHours(1))).toSeconds() - 1);
        assertEquals(30, voyages.cancelReservation(stranger.token, client, tooSoon).feePercent(), "59 minutes: the price of before");
        assertEquals(paul0 + 900, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        clock.advance(1);
        var back = voyages.cancelReservation(agent.token, client, patient);
        assertEquals("cancelled_by_client", back.state());
        assertEquals(0, back.feePercent());
        assertEquals(6000, back.refundXaf());
        assertEquals(6000, voyages.cancelReservation(agent.token, client, patient).refundXaf(), "once");
        assertEquals(0, held(patient));
        assertEquals(paul0 + 900, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())), "nothing for a car that never left");
        // His own stop comes three hours later: his hour has not begun.
        assertEquals(30, voyages.cancelReservation(stranger.token, client, further).feePercent());
    }

    /** A driver late by two hours who did leave: the passenger of the first stop no longer cancels at all. */
    @Test void aLateDepartureIsADepartureAllTheSame() {
        UUID voyage = trip(0, 0).voyageId();
        UUID seat = paidSeat(stranger, voyage, 0, 2);
        clock.advance(Duration.between(clock.instant(), start.plus(Duration.ofHours(2))).toSeconds());
        live.depart(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(stranger.token, client, seat));
        assertEquals(6000, held(seat));
    }

    @Test void aPassengerFurtherOnCancelsUntilTheCarEntersHisTown() {
        UUID voyage = trip(0, 0).voyageId();
        UUID early = paidSeat(stranger, voyage, 1, 2), late = paidSeat(agent, voyage, 1, 2);
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, YAOUNDE);
        clock.advance(Duration.ofHours(2).toSeconds());
        assertEquals("cancelled_by_client", voyages.cancelReservation(stranger.token, client, early).state(), "the car is not there yet");
        live.moved(paul.token, client, voyage, EDEA);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(agent.token, client, late));
        clock.advance(Duration.ofHours(1).toSeconds());
        live.moved(paul.token, client, voyage, DOUALA);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(agent.token, client, late));
        assertEquals(3000, held(late));
    }

    /** Location turned off, no town is ever noticed: the planned time closes the cancellation all the same, as early as the car left (20 minutes). */
    @Test void aCarThatTellsNoPositionLeavesEachStopAtItsPlannedTime() {
        UUID voyage = trip(0, 0).voyageId();
        UUID early = paidSeat(stranger, voyage, 1, 2), late = paidSeat(agent, voyage, 1, 2);
        clock.advance(Duration.ofMinutes(160).toSeconds());
        live.depart(paul.token, client, voyage);
        clock.advance(Duration.ofHours(3).toSeconds() - 1);
        assertEquals("cancelled_by_client", voyages.cancelReservation(stranger.token, client, early).state());
        clock.advance(1);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(agent.token, client, late));
        assertEquals(3000, held(late));
    }

    /** A driver who starts, tells a false position and ends at once keeps nobody from cancelling at the price of before. */
    @Test void aVoyageEndedTooSoonTakesNoCancellationAway() {
        start = clock.instant().plus(Duration.ofHours(3));
        UUID voyage = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé", start),
                new PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(14))),
                new PersistentVoyageService.Stop("Douala", start.plus(Duration.ofHours(16)))), 4,
                Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000), 0, 0).voyageId();
        UUID free = paidSeat(stranger, voyage, 1, 2), reduced = paidSeat(agent, voyage, 1, 2), last = paidSeat(stranger, voyage, 1, 2);
        clock.advance(Duration.ofMinutes(150).toSeconds());
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, DOUALA);
        live.arrive(paul.token, client, voyage);
        assertEquals(0, voyages.cancelReservation(stranger.token, client, free).feePercent(), "14 hours before: free, as always");
        clock.advance(Duration.ofMinutes(30 + 11 * 60).toSeconds());
        assertEquals(15, voyages.cancelReservation(agent.token, client, reduced).feePercent(), "3 hours before");
        clock.advance(1);
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(stranger.token, client, last));
    }

    /** A payment confirmed while the departure is being written waits for it, then sees it. */
    @Test void aPaymentConfirmedDuringTheDepartureWaitsForIt() throws Exception {
        var provider = new FakeProvider();
        var manager = new DataSourceTransactionManager(jdbc.getDataSource());
        var payments = new PaymentService(sessions, jdbc, manager, provider,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId();
        clock.advance(Duration.ofMinutes(160).toSeconds());
        UUID seat = seat(agent, voyage, 0, 2, "awaiting_payment");
        var payment = payments.pay(agent.token, client, UUID.randomUUID(), "voyage", seat, "cm.mtn", "677777777", null);
        provider.paid(payment.paymentId(), payment.chargedXaf());
        var confirmation = new Thread(() -> payments.refreshPayment(payment.paymentId().toString()));
        new org.springframework.transaction.support.TransactionTemplate(manager).executeWithoutResult(tx -> {
            jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, voyage.toString());
            confirmation.start();
            try { confirmation.join(1500); } catch (InterruptedException e) { throw new IllegalStateException(e); }
            assertTrue(confirmation.isAlive(), "the confirmation waits for the departure");
            jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?)", gate, voyage.toString(),
                    java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        });
        confirmation.join(10_000);
        assertFalse(confirmation.isAlive());
        assertEquals("awaiting_payment", stateOf(seat));
        assertEquals(6000, payments.wallet(agent.token, client).creditXaf());
    }

    @Test void aStopOutsideTheListIsLeftAtItsPlannedTime() {
        start = clock.instant().plus(Duration.ofHours(3));
        UUID voyage = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé", start),
                new PersistentVoyageService.Stop("Carrefour des Palmiers", start.plus(Duration.ofHours(1))),
                new PersistentVoyageService.Stop("Douala", start.plus(Duration.ofHours(4)))), 4,
                Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000), 0, 0).voyageId();
        UUID early = paidSeat(stranger, voyage, 1, 2), late = paidSeat(agent, voyage, 1, 2);
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        clock.advance(Duration.ofMinutes(59).toSeconds());
        assertEquals("cancelled_by_client", voyages.cancelReservation(stranger.token, client, early).state());
        clock.advance(Duration.ofMinutes(1).toSeconds());
        refused(VoyageException.Code.DEPARTED, () -> voyages.cancelReservation(agent.token, client, late));
    }

    /** The Mobile Money answer may come after the car has left: the money stays his, never in a seat he cannot take. */
    @Test void aPaymentArrivingAfterTheDepartureStaysInHisCredit() {
        var provider = new FakeProvider();
        var payments = new PaymentService(sessions, jdbc, new DataSourceTransactionManager(jdbc.getDataSource()), provider,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID voyage = trip(0, 0).voyageId();
        clock.advance(Duration.ofMinutes(160).toSeconds());
        UUID onTime = seat(stranger, voyage, 0, 2, "awaiting_payment"), late = seat(agent, voyage, 0, 2, "awaiting_payment"),
                further = seat(amina, voyage, 1, 2, "awaiting_payment");
        var first = payments.pay(stranger.token, client, UUID.randomUUID(), "voyage", onTime, "cm.mtn", "677777777", null);
        provider.paid(first.paymentId(), first.chargedXaf());
        payments.refreshPayment(first.paymentId().toString());
        assertEquals("confirmed", stateOf(onTime));
        var waiting = payments.pay(agent.token, client, UUID.randomUUID(), "voyage", late, "cm.mtn", "677777777", null);
        live.depart(paul.token, client, voyage);
        provider.paid(waiting.paymentId(), waiting.chargedXaf());
        payments.refreshPayment(waiting.paymentId().toString());
        assertEquals("awaiting_payment", stateOf(late));
        assertEquals(6000, payments.wallet(agent.token, client).creditXaf());
        assertEquals(0, held(late));
        assertEquals(PaymentException.Code.NOT_PAYABLE, assertThrows(PaymentException.class,
                () -> payments.pay(agent.token, client, UUID.randomUUID(), "voyage", late, "credit", null, null)).code());
        var later = payments.pay(amina.token, client, UUID.randomUUID(), "voyage", further, "cm.mtn", "677777777", null);
        provider.paid(later.paymentId(), later.chargedXaf());
        payments.refreshPayment(later.paymentId().toString());
        assertEquals("confirmed", stateOf(further), "the car has not reached Edéa");
    }

    /** Founder, 15 December 2026 (« Payer le chauffeur après 24 h »). */
    @Test void aPaidSeatNobodySettledIsPaidToTheDriverADayAfterTheArrival() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        voyages.useAlerts(alerts);
        UUID voyage = trip(0, 0).voyageId();
        UUID forgotten = paidSeat(stranger, voyage, 0, 2), absent = paidSeat(agent, voyage, 0, 2), toEdea = paidSeat(agent, voyage, 0, 1);
        UUID parked = trip(0, 0).voyageId();
        UUID neverLeft = paidSeat(stranger, parked, 0, 2);
        assertNull(live.disputeDeadline(stranger.token, client, forgotten).disputeUntil(), "nothing to contest yet");
        assertEquals(Map.of(forgotten, "paid", neverLeft, "paid"), kept(stranger));
        assertEquals(Map.of(absent, "paid", toEdea, "paid"), kept(agent));
        assertEquals(Map.of(), kept(paul), "the driver does not see what his passengers paid");
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(10)));
        voyages.markNoShow(paul.token, client, voyage, absent);
        assertEquals(Map.of(toEdea, "paid"), kept(agent), "an absence is shared out at once");
        long before = Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString()));

        until(start.plus(Duration.ofHours(27)).minusSeconds(1));
        assertEquals(0, voyages.settleUnsettled(clock.instant()));
        clock.advance(1);
        assertEquals(1, voyages.settleUnsettled(clock.instant()), "Edéa, reached a day ago");
        assertEquals("boarded", stateOf(toEdea));
        assertEquals("confirmed", stateOf(forgotten), "Douala, planned an hour later");
        assertEquals(6000, held(forgotten));
        assertEquals(Map.of(forgotten, "leaving", neverLeft, "disputed"), kept(stranger), "never boarded, nothing reported: the driver will have it");
        clock.advance(Duration.ofHours(1).toSeconds());
        Instant settled = clock.instant();
        assertEquals(1, voyages.settleUnsettled(settled));
        assertEquals("boarded", stateOf(forgotten));
        assertEquals(0, held(forgotten));
        assertEquals(Map.of(neverLeft, "disputed"), kept(stranger));
        assertEquals(before + 2700 + 5400, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())), "nothing goes back by itself");

        assertEquals(settled.plus(Duration.ofHours(48)), live.disputeDeadline(stranger.token, client, forgotten).disputeUntil());
        refused(VoyageException.Code.NOT_FOUND, () -> live.disputeDeadline(agent.token, client, forgotten));
        refused(VoyageException.Code.ALREADY_BOARDED, () -> voyages.cancelReservation(stranger.token, client, forgotten));
        refused(VoyageException.Code.NOT_PAID, () -> voyages.markNoShow(paul.token, client, voyage, forgotten));

        clock.advance(Duration.ofHours(2).toSeconds());
        assertEquals(0, voyages.settleUnsettled(clock.instant()), "once only");
        assertEquals(before + 2700 + 5400, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        assertEquals("no_show", stateOf(absent));
        assertEquals("confirmed", stateOf(neverLeft), "a voyage never started pays nobody");
        assertEquals(6000, held(neverLeft));
        org.mockito.Mockito.verify(alerts).voyageCounted(stranger.account);
        org.mockito.Mockito.verify(alerts).voyageCounted(agent.account);
    }

    /** Founder, 15 December 2026 (« Payer, sauf si signalé », « L'assistance décide »). */
    @Test void aReportOrAVoyageNeverStartedWaitsForTheAssistance() {
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        voyages.useAlerts(alerts);
        var assistance = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages);
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom()), clock);
        UUID driven = trip(0, 0).voyageId(), parked = trip(0, 0).voyageId(), late = trip(0, 0).voyageId();
        UUID reported = paidSeat(stranger, driven, 0, 2), missed = paidSeat(stranger, driven, 0, 2), neverLeft = paidSeat(stranger, parked, 0, 2), tooLate = paidSeat(stranger, late, 0, 2);
        UUID agentsOwn = paidSeat(agent, parked, 0, 2);
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, driven);
        var report = incidents.report(stranger.token, client, UUID.randomUUID(), reported, "other", "Le chauffeur est parti sans moi.");
        // « Seule l'assistance lit ce signalement »: refusing the absence never tells the driver about it.
        incidents.report(stranger.token, client, UUID.randomUUID(), missed, "safety", "Il conduit trop vite et refuse de s'arrêter.");
        assertEquals(Map.of(reported, "disputed", missed, "disputed", neverLeft, "paid", tooLate, "paid"), kept(stranger));
        // The assistance answers the same day: its answer moves no money, so the driver is still not paid by himself.
        incidents.decide(agent.token, client, adminToken, UUID.randomUUID(), report.incidentId(), 1, "no_action", "DRIVER_LEFT_EARLY", null);
        // Neither can the driver take his 30 % with « Absent »: not from a car that never left, not after a report.
        waits(driven, YAOUNDE, start.plus(Duration.ofMinutes(10)));
        refused(VoyageException.Code.NOT_ON_ROAD, () -> voyages.markNoShow(paul.token, client, driven, reported));
        refused(VoyageException.Code.NOT_ON_ROAD, () -> voyages.markNoShow(paul.token, client, driven, missed));
        refused(VoyageException.Code.NOT_ON_ROAD, () -> voyages.markNoShow(paul.token, client, parked, neverLeft));
        until(start.plus(Duration.ofHours(5)));
        live.depart(paul.token, client, late); // an hour after the arrival he announced: nobody travelled with him
        assertEquals(Map.of(reported, "disputed", missed, "disputed", neverLeft, "disputed", tooLate, "disputed"), kept(stranger),
                "answered or not, and from a car that never left in time: a person decides");
        refused(VoyageException.Code.NOT_ON_ROAD, () -> voyages.markNoShow(paul.token, client, late, tooLate));
        long paul0 = Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString()));

        clock.advance(Duration.ofHours(23).toSeconds() - 1);
        char[] agentSession = reopen(agent);
        assertEquals(List.of(), assistance.unsettled(agent.token, client, agentSession));
        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "driver", "VOYAGE_DONE"));
        clock.advance(1);
        assertEquals(0, voyages.settleUnsettled(clock.instant()), "none of the four is paid by itself");
        var waiting = assistance.unsettled(agent.token, client, agentSession);
        assertEquals(Set.of(reported, missed, neverLeft, tooLate), waiting.stream().map(PersistentVoyageService.UnsettledSeat::reservationId)
                .collect(java.util.stream.Collectors.toSet()), "never the agent's own seat");
        for (var seat : waiting) {
            assertEquals(Set.of(reported, missed).contains(seat.reservationId()), seat.reported());
            assertEquals(seat.reservationId().equals(neverLeft), seat.startedAt() == null);
            assertEquals(6000, seat.totalXaf());
        }

        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, agentsOwn, "client", "NEVER_LEFT"));
        refused(AdminException.Code.INVALID_REQUEST, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "ouimoon", "NEVER_LEFT"));
        refused(AdminException.Code.INVALID_REQUEST, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "client", "jamais parti"));
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, stranger.account.toString());
        refused(AdminException.Code.ACCOUNT_NOT_ACTIVE, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "client", "NEVER_LEFT"));
        refused(AdminException.Code.ACCOUNT_NOT_ACTIVE, () -> assistance.settle(agent.token, client, agentSession, tooLate, "absent", "MISSED_THE_CAR"));
        assertEquals(6000, held(neverLeft));
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, stranger.account.toString());

        // Nobody misses a car that never left.
        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "absent", "MISSED_THE_CAR"));
        assertEquals(6000, held(neverLeft));
        assistance.settle(agent.token, client, agentSession, neverLeft, "client", "NEVER_LEFT");
        assertEquals("cancelled_by_driver", stateOf(neverLeft));
        assertEquals(Set.of(reported, missed, tooLate), kept(stranger).keySet(), "given back");
        assertEquals(6000, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())));
        refused(AdminException.Code.NOT_FOUND, () -> assistance.settle(agent.token, client, agentSession, neverLeft, "driver", "VOYAGE_DONE"));
        assistance.settle(agent.token, client, agentSession, tooLate, "driver", "VOYAGE_DONE");
        assertEquals("boarded", stateOf(tooLate));
        assertEquals(paul0 + 5400, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        assertEquals(6000, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())), "refunded once");
        org.mockito.Mockito.verify(alerts).voyageCounted(stranger.account);
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='VOYAGE_SEAT_SETTLED' AND object_ref IN (?,?)",
                Integer.class, neverLeft.toString(), tooLate.toString()));

        assertEquals(0, voyages.settleUnsettled(clock.instant()), "a report, even answered, is settled by a person");
        assistance.settle(agent.token, client, agentSession, reported, "client", "DRIVER_LEFT_EARLY");
        assertEquals(12000, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())));
        assertEquals(paul0 + 5400, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())), "the driver takes nothing from it");
        org.mockito.Mockito.verify(alerts, org.mockito.Mockito.times(2)).voyageRefunded(stranger.account, 6000);
        // A passenger who missed the car keeps the rule of an absence: 30 %, half of it for the driver.
        assistance.settle(agent.token, client, agentSession, missed, "absent", "MISSED_THE_CAR");
        assertEquals("no_show", stateOf(missed));
        assertEquals(16200, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())));
        assertEquals(paul0 + 6300, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        org.mockito.Mockito.verify(alerts).voyageAbsent(stranger.account, 4200L);
        assertEquals(List.of(), assistance.unsettled(agent.token, client, agentSession));
    }

    /** The seats to settle are the assistance's alone. */
    @Test void anotherFunctionNeverSettlesASeat() {
        var assistance = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages);
        UUID parked = trip(0, 0).voyageId(), seat = paidSeat(stranger, parked, 0, 2);
        clock.advance(Duration.ofHours(31).toSeconds());
        char[] agentSession = reopen(agent);
        jdbc.update("UPDATE admin_grant SET revoked_at=?,revoked_by=account_id,revoke_reason='LEFT_THE_DESK' WHERE gate_hash=? AND admin_function='ASSISTANCE'", java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate);
        refused(AdminException.Code.NOT_AUTHORIZED, () -> assistance.unsettled(agent.token, client, agentSession));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> assistance.settle(agent.token, client, agentSession, seat, "driver", "VOYAGE_DONE"));
        assertEquals(6000, held(seat));
    }

    /** The driver declares an absence at the very moment the seat would be paid to him: one of the two only. */
    @Test void theSettlementWaitsForADecisionBeingWritten() throws Exception {
        UUID voyage = trip(0, 0).voyageId();
        UUID seat = paidSeat(stranger, voyage, 0, 2);
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        clock.advance(Duration.ofHours(29).toSeconds());
        var settled = new java.util.concurrent.atomic.AtomicInteger(-1);
        var sweep = new Thread(() -> settled.set(voyages.settleUnsettled(clock.instant())));
        new org.springframework.transaction.support.TransactionTemplate(new DataSourceTransactionManager(jdbc.getDataSource())).executeWithoutResult(tx -> {
            jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, voyage.toString());
            sweep.start();
            try { sweep.join(1500); } catch (InterruptedException e) { throw new IllegalStateException(e); }
            assertTrue(sweep.isAlive(), "the settlement waits for the driver");
            state(seat, "no_show");
        });
        sweep.join(10_000);
        assertEquals(0, settled.get());
        assertEquals("no_show", stateOf(seat));
        assertEquals(6000, held(seat));
    }

    /** A car may leave half an hour early: nobody books a seat he could neither take nor cancel. */
    @Test void aSeatInACarAlreadyGoneIsNoLongerSold() {
        UUID voyage = trip(0, 0).voyageId();
        clock.advance(Duration.ofMinutes(160).toSeconds());
        live.depart(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage, 0, 2, 1));
        assertEquals("awaiting_payment", voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage, 1, 2, 1).state(),
                "the car has not reached Edéa");
        live.arrive(paul.token, client, voyage);
        refused(VoyageException.Code.DEPARTED, () -> voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage, 1, 2, 1), "a voyage already ended");
        live.depart(paul.token, client, voyage);
        clock.advance(Duration.ofMinutes(150).toSeconds());
        live.moved(paul.token, client, voyage, EDEA);
        refused(VoyageException.Code.DEPARTED, () -> voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage, 1, 2, 1));
    }

    @Test void theRoadIsReadFromTownToTownWithTheBreaksTheDriverAnnounced() {
        var voyage = trip(2, 1);
        var road = live.road(stranger.token, client, voyage.voyageId());
        assertEquals(2, road.shortBreaks());
        assertEquals(1, road.mealBreaks());
        assertEquals(List.of("0-1", "1-2"), road.legs().stream().map(l -> l.fromIndex() + "-" + l.toIndex()).toList());
        for (var leg : road.legs()) assertTrue(leg.metres() > 40_000 && leg.seconds() > 2_000 && !leg.path().isEmpty());
        assertEquals("DOUALA", live.townRoad(stranger.token, client, "EDEA", "DOUALA").toCity());
        refused(VoyageException.Code.INVALID_REQUEST, () -> live.townRoad(stranger.token, client, "EDEA", "EDEA"));
        refused(VoyageException.Code.NOT_FOUND, () -> live.road(stranger.token, client, UUID.randomUUID()));
        refused(VoyageException.Code.INVALID_REQUEST, () -> trip(7, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> trip(0, -1));
        assertEquals(0, live.road(stranger.token, client, trip(0, 0).voyageId()).shortBreaks(), "no break announced");
        // The same key with other breaks is another listing.
        UUID key = UUID.randomUUID();
        var stops = List.of(new PersistentVoyageService.Stop("Dschang", start), new PersistentVoyageService.Stop("Bafoussam", start.plusSeconds(7200)));
        voyages.publish(paul.token, client, key, stops, 4, Map.of("0-1", 1500), 1, 0);
        refused(VoyageException.Code.IDEMPOTENCY_KEY_REUSED, () -> voyages.publish(paul.token, client, key, stops, 4, Map.of("0-1", 1500), 0, 1));
        voyages.cancel(paul.token, client, voyage.voyageId(), "BREAKDOWN");
        refused(VoyageException.Code.NOT_FOUND, () -> live.road(stranger.token, client, voyage.voyageId()));
    }

    @Test void onlyThePassengersWhoPaidSeeTheCarAndOnlyItsDriverMovesIt() {
        UUID voyage = trip(0, 0).voyageId();
        UUID paid = seat(stranger, voyage, 0, 2, "confirmed"), waiting = seat(agent, voyage, 0, 2, "awaiting_payment");
        refused(VoyageException.Code.TOO_EARLY, () -> live.depart(paul.token, client, voyage));
        assertNull(live.follow(stranger.token, client, paid).departedAt(), "not on the road yet");
        clock.advance(Duration.ofHours(3).toSeconds());
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.moved(paul.token, client, voyage, YAOUNDE));
        for (Login other : List.of(amina, stranger, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> live.depart(other.token, client, voyage));
            refused(VoyageException.Code.NOT_FOUND, () -> live.moved(other.token, client, voyage, YAOUNDE));
            refused(VoyageException.Code.NOT_FOUND, () -> live.arrive(other.token, client, voyage));
            refused(VoyageException.Code.NOT_FOUND, () -> live.mine(other.token, client, voyage));
        }
        Instant left = live.depart(paul.token, client, voyage).departedAt();
        clock.advance(20);
        assertEquals(left, live.depart(paul.token, client, voyage).departedAt(), "leaving twice is leaving once");
        live.moved(paul.token, client, voyage, YAOUNDE);

        var seen = live.follow(stranger.token, client, paid);
        assertEquals(YAOUNDE, seen.position());
        assertEquals(clock.instant(), seen.positionAt());
        assertEquals(0, seen.reachedIndex());
        assertEquals(3, seen.stops().size());
        refused(VoyageException.Code.NOT_FOUND, () -> live.follow(agent.token, client, waiting));
        refused(VoyageException.Code.NOT_FOUND, () -> live.follow(agent.token, client, paid), "someone else's seat");
        refused(VoyageException.Code.NOT_FOUND, () -> live.follow(amina.token, client, paid));
        for (String state : List.of("cancelled_by_client", "cancelled_by_driver", "no_show")) {
            state(paid, state);
            refused(VoyageException.Code.NOT_FOUND, () -> live.follow(stranger.token, client, paid), state);
        }
        state(paid, "boarded");
        assertNotNull(live.follow(stranger.token, client, paid).position());

        // Encrypted in the database, and gone once he has arrived.
        byte[] stored = jdbc.queryForObject("SELECT position_cipher FROM voyage_live WHERE gate_hash=?", byte[].class, gate);
        assertFalse(new String(stored, java.nio.charset.StandardCharsets.ISO_8859_1).contains("3.86"));
        assertFalse(seen.toString().contains("3.86"), "never in the logs");
        assertNotNull(live.arrive(paul.token, client, voyage).endedAt());
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND (position_cipher IS NOT NULL OR still_cipher IS NOT NULL)"));
        assertNull(live.follow(stranger.token, client, paid).position());
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.moved(paul.token, client, voyage, YAOUNDE));
        assertNull(live.depart(paul.token, client, voyage).endedAt(), "« arrived » touched by mistake");
    }

    @Test void aStopOnTheRoadIsCountedAndAPhoneWithoutNetworkIsNot() {
        UUID voyage = trip(1, 0).voyageId();
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        GeoPoint road = point("3.75", "11.1"), farther = point("3.74", "10.9");
        live.moved(paul.token, client, voyage, road);
        clock.advance(120);
        assertNull(live.moved(paul.token, client, voyage, road).stillSince(), "two minutes: a traffic jam, not a stop");
        Instant stopped = clock.instant().minusSeconds(120);
        clock.advance(600);
        assertEquals(stopped, live.moved(paul.token, client, voyage, point("3.7501", "11.1001")).stillSince());
        // Ten minutes without network, then farther: only the twelve minutes seen standing still count.
        clock.advance(600);
        var gone = live.moved(paul.token, client, voyage, farther);
        assertNull(gone.stillSince());
        assertEquals(720, gone.pausedSeconds());
        clock.advance(1);
        assertEquals(farther, live.moved(paul.token, client, voyage, road).position(), "at most one position every three seconds");
    }

    @Test void aPassengerNoLongerSeesTheCarOnceHeGotOff() {
        UUID voyage = trip(0, 0).voyageId();
        UUID toEdea = seat(stranger, voyage, 0, 1, "boarded"), toDouala = seat(agent, voyage, 0, 2, "boarded");
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        clock.advance(7_200);
        live.moved(paul.token, client, voyage, EDEA);
        assertNotNull(live.follow(stranger.token, client, toEdea).position(), "the time to reach the station");
        clock.advance(46 * 60);
        live.moved(paul.token, client, voyage, EDEA);
        assertNull(live.follow(stranger.token, client, toEdea).position());
        assertNotNull(live.follow(agent.token, client, toDouala).position());
        live.moved(paul.token, client, voyage, EDEA);
        clock.advance(3_000);
        live.moved(paul.token, client, voyage, DOUALA);
        var off = live.follow(stranger.token, client, toEdea);
        assertNull(off.position());
        assertEquals(1, off.reachedIndex(), "where the car went next is not his business");
        assertEquals(2, live.follow(agent.token, client, toDouala).reachedIndex());
        // At the last stop for a while, nobody sees the car and the voyage ends by itself.
        clock.advance(46 * 60);
        assertNull(live.follow(agent.token, client, toDouala).position());
        refused(VoyageException.Code.NOT_ON_ROAD, () -> live.moved(paul.token, client, voyage, DOUALA));
    }

    @Test void forgottenPositionsAreErased() {
        UUID voyage = trip(0, 0).voyageId();
        UUID paid = seat(stranger, voyage, 0, 2, "confirmed");
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, YAOUNDE);
        clock.advance(1_900);
        assertNull(live.follow(stranger.token, client, paid).position(), "half an hour old: no longer shown");
        live.sweep();
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND position_cipher IS NOT NULL"));
        clock.advance(Duration.ofHours(2).toSeconds());
        live.sweep();
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND (position_cipher IS NOT NULL OR still_cipher IS NOT NULL)"));
        live.moved(paul.token, client, voyage, EDEA);
        clock.advance(Duration.ofHours(17).toSeconds());
        live.sweep();
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND ended_at IS NOT NULL AND position_cipher IS NULL"));
        refused(VoyageException.Code.DEPARTED, () -> live.depart(paul.token, client, voyage));
    }

    @Test void aCancelledVoyageStopsBeingFollowed() {
        UUID voyage = trip(0, 0).voyageId();
        clock.advance(Duration.ofMinutes(155).toSeconds());
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, YAOUNDE);
        voyages.cancel(paul.token, client, voyage, "BREAKDOWN");
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND ended_at IS NOT NULL AND position_cipher IS NULL "
                + "AND still_cipher IS NULL"), "erased at once, without waiting for the sweep");
        refused(VoyageException.Code.NOT_FOUND, () -> live.mine(paul.token, client, voyage));
        assertEquals(0, live.sweep());
    }

    /** The sweep must not wait for a voyage a driver's phone holds: taken the other way round, one of the two would be refused. */
    @Test void theSweepNeverWaitsForAVoyageBeingMoved() throws Exception {
        UUID voyage = trip(0, 0).voyageId();
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        live.moved(paul.token, client, voyage, YAOUNDE);
        clock.advance(Duration.ofHours(17).toSeconds());
        try (var held = jdbc.getDataSource().getConnection()) {
            held.setAutoCommit(false);
            try (var lock = held.prepareStatement("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE")) {
                lock.setString(1, gate);
                lock.setString(2, voyage.toString());
                assertTrue(lock.executeQuery().next());
                assertTrue(live.sweep() > 0);
            } finally { held.rollback(); }
        }
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_live WHERE gate_hash=? AND ended_at IS NOT NULL AND position_cipher IS NULL"));
    }

    @Test void aPassengerForAPlaceOutsideTheListDoesNotSeeTheCarForHalfADay() {
        start = clock.instant().plus(Duration.ofHours(3));
        UUID voyage = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé", start),
                new PersistentVoyageService.Stop("Relais du carrefour", start.plus(Duration.ofHours(1))),
                new PersistentVoyageService.Stop("Douala", start.plus(Duration.ofHours(4)))), 4,
                Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000), 0, 0).voyageId();
        UUID near = seat(stranger, voyage, 0, 1, "boarded"), far = seat(agent, voyage, 0, 2, "boarded");
        clock.advance(Duration.ofHours(3).toSeconds());
        live.depart(paul.token, client, voyage);
        clock.advance(Duration.ofMinutes(230).toSeconds());
        live.moved(paul.token, client, voyage, point("3.75", "11.1"));
        assertNotNull(live.follow(stranger.token, client, near).position());
        clock.advance(Duration.ofMinutes(20).toSeconds());
        live.moved(paul.token, client, voyage, point("3.74", "10.9"));
        assertNull(live.follow(stranger.token, client, near).position(), "three hours after his stop");
        assertNotNull(live.follow(agent.token, client, far).position());
    }

    // ---- Audit of 21 December 2026 (K80) ----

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

    /** A passenger held every seat of every voyage without paying: one seat to pay at a time, whatever the voyage. */
    @Test void oneSeatToPayAtATime() {
        UUID voyage = trip(0, 0).voyageId(), other = aminasTrip();
        UUID key = UUID.randomUUID();
        UUID first = voyages.reserve(stranger.token, client, key, voyage, 0, 1, 1).reservationId();
        clock.advance(60);
        assertEquals(120, retry(VoyageException.Code.UNPAID_WAITING, () -> book(stranger, other)), "what is left of the three minutes to pay");
        retry(VoyageException.Code.UNPAID_WAITING, () -> book(stranger, voyage));
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=?"), "nothing is kept of a refusal");
        assertEquals(first, voyages.reserve(stranger.token, client, key, voyage, 0, 1, 1).reservationId(), "the same request sent again is not a second one");
        assertNotNull(book(agent, other), "it is his alone");
        // He made a mistake: he cancels and takes the right one at once.
        voyages.cancelReservation(stranger.token, client, first);
        UUID second = book(stranger, other);
        state(second, "confirmed");
        assertNotNull(book(stranger, voyage), "paid: he may take another one");
        clock.advance(180);
        assertNotNull(book(stranger, voyage), "the time to pay is over: the seat is free again, and so is he");
    }

    @Test void severalSeatsNeverPaidStopTheAccountUntilTheOldestIsADayOld() {
        UUID other = aminasTrip();
        Instant first = clock.instant();
        for (int i = 0; i < 5; i++) {
            UUID seat = book(stranger, other);
            if (i % 2 == 0) voyages.cancelReservation(stranger.token, client, seat);
            clock.advance(200);
        }
        long wait = retry(VoyageException.Code.UNPAID_PAUSE, () -> book(stranger, other));
        assertEquals(Duration.between(clock.instant(), first.plus(Duration.ofHours(24))).toSeconds(), wait, "the hour he may start again");
        assertEquals(5, count("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=?"));
        assertNotNull(book(agent, other), "nobody else waits");
        clock.advance(wait - 1);
        assertEquals(1, retry(VoyageException.Code.UNPAID_PAUSE, () -> book(stranger, other)));
        clock.advance(1);
        assertNotNull(book(stranger, other));
    }

    /** « Sans gêner quelqu'un […] dont le paiement Mobile Money tarde »; nor for what the driver cancelled. */
    @Test void aPaymentOnItsWayOrADriverWhoCancelsIsNeverHeldAgainstThePassenger() {
        UUID other = aminasTrip();
        for (int i = 0; i < 4; i++) {
            UUID seat = book(stranger, other);
            mobileMoney(seat, stranger, i == 0 ? "succeeded" : i == 1 ? "review" : "pending", clock.instant());
            clock.advance(200);
        }
        for (int i = 0; i < 4; i++) state(book(stranger, other), "cancelled_by_driver");
        UUID cancelled = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Ebolowa", clock.instant().plus(Duration.ofDays(1))),
                new PersistentVoyageService.Stop("Kribi", clock.instant().plus(Duration.ofHours(30)))), 4, Map.of("0-1", 2000)).voyageId();
        book(stranger, cancelled);
        voyages.cancel(paul.token, client, cancelled, "BREAKDOWN");
        UUID late = book(stranger, other);
        mobileMoney(late, stranger, "pending", clock.instant());
        clock.advance(200);
        assertNotNull(book(stranger, other), "nothing of this is a seat never paid");
        // A payment that failed, or that nobody ever confirmed, no longer excuses anything.
        jdbc.update("UPDATE payment SET state='failed',settled_at=created_at WHERE gate_hash=? AND state='succeeded'", gate);
        clock.advance(Duration.ofMinutes(31).toSeconds());
        retry(VoyageException.Code.UNPAID_PAUSE, () -> book(stranger, other));
    }

    @Test void twoSeatsAskedAtTheSameMomentAreStillOneAtATime() throws Exception {
        UUID voyage = trip(0, 0).voyageId(), other = aminasTrip();
        var answers = new java.util.concurrent.ConcurrentLinkedQueue<String>();
        var together = new java.util.concurrent.CountDownLatch(1);
        List<Thread> phones = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            UUID wanted = i % 2 == 0 ? voyage : other;
            phones.add(new Thread(() -> {
                try {
                    together.await();
                    book(stranger, wanted);
                    answers.add("taken");
                } catch (VoyageException refused) { answers.add(refused.code().name()); }
                catch (Exception failure) { answers.add(failure.toString()); }
            }));
        }
        phones.forEach(Thread::start);
        together.countDown();
        for (Thread phone : phones) phone.join(20_000);
        assertEquals(1, answers.stream().filter("taken"::equals).count(), answers.toString());
        assertEquals(5, answers.stream().filter("UNPAID_WAITING"::equals).count(), answers.toString());
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=?"));
    }

    /** A driver declared a paid passenger absent from his bed and took his 15 %. */
    @Test void anAbsenceNeedsACarThatWaitedAtTheStop() {
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2), other = paidSeat(agent, voyage, 0, 2);
        var alerts = org.mockito.Mockito.mock(com.waka.notifications.DriverAlerts.class);
        voyages.useAlerts(alerts);
        long paul0 = Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString()));
        until(start.minus(Duration.ofMinutes(20)));
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofMinutes(10)).minusSeconds(1));
        refused(VoyageException.Code.TOO_EARLY, () -> voyages.markNoShow(paul.token, client, voyage, seat), "ten minutes for a late passenger");
        clock.advance(1);
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, seat), "a phone that said nothing");
        live.moved(paul.token, client, voyage, EDEA);
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, seat), "the car is elsewhere");
        assertEquals("confirmed", stateOf(seat));
        assertEquals(6000, held(seat), "not a franc has moved");
        assertEquals(paul0, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        org.mockito.Mockito.verifyNoInteractions(alerts);

        // He comes, twelve minutes late: ten minutes from then.
        until(start.plus(Duration.ofMinutes(12)));
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(21)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, seat), "nine minutes");
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(22)));
        for (Login someone : List.of(amina, stranger, agent)) {
            refused(VoyageException.Code.NOT_FOUND, () -> voyages.markNoShow(someone.token, client, voyage, seat), "not his voyage");
        }
        var absent = voyages.markNoShow(paul.token, client, voyage, seat);
        assertEquals("no_show", absent.state());
        assertEquals(900, absent.driverXaf());
        assertEquals(4200, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())), "70 %, as before");
        assertEquals(paul0 + 900, Ledger.balance(jdbc, gate, Ledger.earnings(paul.account.toString())));
        assertEquals("no_show", voyages.markNoShow(paul.token, client, voyage, seat).state());
        org.mockito.Mockito.verify(alerts).voyageAbsent(stranger.account, 4200L);
        org.mockito.Mockito.verifyNoMoreInteractions(alerts);
        // The proof stays once the car has left with the others.
        until(start.plus(Duration.ofHours(1)));
        live.moved(paul.token, client, voyage, EDEA);
        assertEquals("no_show", voyages.markNoShow(paul.token, client, voyage, other).state());
        // The wait at Yaoundé is still written.
        assertEquals(1, count("SELECT COUNT(*) FROM voyage_stop WHERE gate_hash=? AND stop_index=0 AND waited_from IS NOT NULL"));
    }

    @Test void aCarThatLeavesTooSoonOrComesTooLateProvesNothing() {
        UUID hurried = trip(0, 0).voyageId(), left = paidSeat(stranger, hurried, 0, 2);
        UUID slow = trip(0, 0).voyageId(), behind = paidSeat(agent, slow, 0, 2);
        until(start.minus(Duration.ofMinutes(10)));
        live.depart(paul.token, client, hurried);
        live.depart(paul.token, client, slow);
        waits(hurried, YAOUNDE, start.plus(Duration.ofMinutes(8)));
        clock.advance(60);
        live.moved(paul.token, client, hurried, point("3.9", "11.0"));
        until(start.plus(Duration.ofMinutes(40)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, hurried, left), "gone after nine minutes");
        live.moved(paul.token, client, hurried, YAOUNDE);
        clock.advance(900);
        live.moved(paul.token, client, hurried, YAOUNDE);
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, hurried, left), "come back when nobody waits any more");
        waits(slow, YAOUNDE, start.plus(Duration.ofMinutes(75)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, slow, behind), "first seen more than half an hour late");
    }

    /** At a stopover too, from the time the car was to leave it; a place outside every list can never be proven. */
    @Test void aStopoverIsProvenLikeTheDeparture() {
        UUID voyage = planned(UUID.randomUUID(), inThreeHours(), 30).voyageId();
        UUID seat = paidSeat(stranger, voyage, 1, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(minutes(80));
        waits(voyage, point("3.799", "10.126"), minutes(105));
        refused(VoyageException.Code.TOO_EARLY, () -> voyages.markNoShow(paul.token, client, voyage, seat), "the car leaves Edéa at the 100th minute");
        waits(voyage, point("3.799", "10.126"), minutes(110));
        assertEquals("no_show", voyages.markNoShow(paul.token, client, voyage, seat).state());

        start = clock.instant().plus(Duration.ofHours(3));
        UUID unlisted = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Relais du carrefour", start),
                new PersistentVoyageService.Stop("Douala", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 3000)).voyageId();
        UUID there = paidSeat(stranger, unlisted, 0, 1);
        until(start);
        live.depart(paul.token, client, unlisted);
        waits(unlisted, point("3.75", "11.1"), start.plus(Duration.ofMinutes(20)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, unlisted, there));
    }

    /** Refused for want of proof, the driver must not be paid 90 % by himself a day later: the assistance decides. */
    @Test void anAbsenceWithoutProofWaitsForTheAssistance() {
        var assistance = new com.waka.mobility.voyage.VoyageAssistanceService(sessions, admin, jdbc, voyages);
        UUID voyage = trip(0, 0).voyageId(), claimed = paidSeat(stranger, voyage, 0, 2), silent = paidSeat(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofMinutes(15)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, claimed));
        until(start.plus(Duration.ofHours(28)));
        assertEquals(Map.of(claimed, "disputed", silent, "leaving"), kept(stranger));
        assertEquals(1, voyages.settleUnsettled(clock.instant()), "the other seat only");
        assertEquals(6000, held(claimed));
        char[] agentSession = reopen(agent);
        var waiting = assistance.unsettled(agent.token, client, agentSession);
        assertEquals(List.of(claimed), waiting.stream().map(PersistentVoyageService.UnsettledSeat::reservationId).toList());
        assistance.settle(agent.token, client, agentSession, claimed, "client", "NOBODY_CAME");
        assertEquals(6000, Ledger.balance(jdbc, gate, Ledger.account(stranger.account.toString())));
    }

    /**
     * Second reading of 22 December 2026: one touch of « Urgence », even by mistake, took the driver's own payment away for
     * good. It holds it until the assistance answers, and touching it again after that answer rings again and holds nothing.
     */
    @Test void anAnsweredEmergencyNeverHoldsTheDriversMoney() {
        var crypto = new ProfileCrypto(keys[9], keys[10], "test-key", new SecureRandom());
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc, crypto, clock);
        var emergency = new com.waka.mobility.incident.EmergencyAlerts(sessions, incidents, jdbc, crypto, clock);
        UUID voyage = trip(0, 0).voyageId(), silent = paidSeat(stranger, voyage, 0, 2), answered = paidSeat(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        UUID waiting = emergency.alert(stranger.token, client, UUID.randomUUID(), "voyage", silent, null, null).alertId();
        UUID known = emergency.alert(stranger.token, client, UUID.randomUUID(), "voyage", answered, "117", null).alertId();
        incidents.decide(agent.token, client, reopen(agent), UUID.randomUUID(), known, 1, "no_action", "CLIENT_JOINT", null);
        emergency.alert(stranger.token, client, UUID.randomUUID(), "voyage", answered, null, null);
        assertEquals("open", jdbc.queryForObject("SELECT state FROM incident WHERE gate_hash=? AND id=?", String.class, gate, known.toString()), "it rings again");

        until(start.plus(Duration.ofHours(28)));
        assertEquals(1, voyages.settleUnsettled(clock.instant()), "the one the assistance answered");
        assertEquals("boarded", stateOf(answered));
        assertEquals(6000, held(silent), "nobody answered yet: a person looks first");
        incidents.decide(agent.token, client, reopen(agent), UUID.randomUUID(), waiting, 1, "no_action", "CLIENT_JOINT", null);
        assertEquals(1, voyages.settleUnsettled(clock.instant()));
        assertEquals(0, held(silent));
    }

    /** A claim touched too soon is no trap: the passenger who comes boards, and the driver is paid as always. */
    @Test void aPassengerWhoComesAfterAllStillBoards() {
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        until(start.plus(Duration.ofMinutes(15)));
        refused(VoyageException.Code.ABSENCE_NOT_PROVEN, () -> voyages.markNoShow(paul.token, client, voyage, seat));
        String code = voyages.myReservations(stranger.token, client).getFirst().boardingCode();
        var boarded = voyages.board(paul.token, client, voyage, code);
        assertEquals(List.of("boarded", 5400), List.of(boarded.state(), boarded.driverXaf()));
    }

    @Test void whoIsDeclaredAbsentReadsUntilWhenHeMayContest() {
        UUID voyage = trip(0, 0).voyageId(), seat = paidSeat(stranger, voyage, 0, 2);
        until(start);
        live.depart(paul.token, client, voyage);
        waits(voyage, YAOUNDE, start.plus(Duration.ofMinutes(10)));
        assertNull(live.disputeDeadline(stranger.token, client, seat).disputeUntil());
        voyages.markNoShow(paul.token, client, voyage, seat);
        assertEquals(clock.instant().plus(Duration.ofHours(48)), live.disputeDeadline(stranger.token, client, seat).disputeUntil());
        refused(VoyageException.Code.NOT_FOUND, () -> live.disputeDeadline(agent.token, client, seat));
    }

    private PersistentVoyageService.VoyageView leaving(Instant at, String from, String to) {
        return voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop(from, at),
                new PersistentVoyageService.Stop(to, at.plus(Duration.ofHours(5)))), 4, Map.of("0-1", 5000));
    }
    private static List<UUID> ids(PersistentVoyageService.SearchPage page) { return page.voyages().stream().map(f -> f.voyage().voyageId()).toList(); }

    /** A voyage beyond the fifty earliest existed and nobody could find it. */
    @Test void aVoyageBeyondTheFirstFiftyIsFound() {
        Instant first = clock.instant().plus(Duration.ofHours(30)).truncatedTo(java.time.temporal.ChronoUnit.SECONDS);
        List<UUID> all = new ArrayList<>();
        // Two at the same minute: neither is lost nor shown twice where a page ends.
        for (int i = 0; i < 51; i++) all.add(leaving(first.plus(Duration.ofMinutes(i / 2)), "Yaoundé, gare de Mvan", "Douala, Akwa").voyageId());
        UUID rare = leaving(first.plus(Duration.ofDays(3)), "Bafoussam", "Kribi, plage").voyageId();
        assertEquals(50, voyages.upcoming(stranger.token, client).size());
        assertFalse(voyages.upcoming(stranger.token, client).stream().anyMatch(v -> v.voyageId().equals(rare)), "the list of before, unchanged");
        for (String[] words : new String[][] { { "bafoussam", "kribi" }, { null, "KRIBI" }, { "Bafou", null }, { "BAFOUSSAM", "plage" } }) {
            var found = voyages.search(stranger.token, client, words[0], words[1], null, null);
            assertEquals(List.of(rare), ids(found), String.join(" ", List.of(String.valueOf(words[0]), String.valueOf(words[1]))));
            assertNull(found.next());
        }
        List<UUID> read = new ArrayList<>();
        String next = null;
        int pages = 0;
        do {
            var page = voyages.search(stranger.token, client, "yde", "douala", null, next);
            assertTrue(page.voyages().size() <= 20);
            for (var found : page.voyages()) assertEquals(List.of(0, 1), List.of(found.fromIndex(), found.toIndex()));
            read.addAll(ids(page));
            next = page.next();
            pages++;
        } while (next != null && pages < 10);
        assertEquals(3, pages);
        assertEquals(51, read.size());
        assertEquals(Set.copyOf(all), Set.copyOf(read), "every one of them, once");
        assertEquals(52, count("SELECT COUNT(*) FROM voyage WHERE gate_hash=?"));
        var everything = voyages.search(stranger.token, client, null, null, null, null);
        assertEquals(20, everything.voyages().size());
        assertNotNull(everything.voyages().getFirst().voyage().times(), "with the calculated times");
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, "Garoua", null, null, null)));
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, "Douala", "Yaoundé", null, null)), "it does not go that way");
    }

    /** The day is that of the boarding, in Cameroon: a car that leaves in the evening passes the next stop after midnight. */
    @Test void aSearchByDayReadsTheDayOfTheBoarding() {
        LocalDate day = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusDays(3);
        Instant evening = day.atTime(23, 30).atZone(ZoneId.of("Africa/Douala")).toInstant();
        UUID night = voyages.publish(paul.token, client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Ngaoundéré", evening),
                new PersistentVoyageService.Stop("Bertoua", evening.plus(Duration.ofHours(6))),
                new PersistentVoyageService.Stop("Yaoundé", evening.plus(Duration.ofHours(10)))), 4, PRICES).voyageId();
        assertEquals(List.of(night), ids(voyages.search(stranger.token, client, "ngaoundere", null, day, null)));
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, "ngaoundere", null, day.plusDays(1), null)));
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, "Bertoua", "Yaounde", day, null)));
        var next = voyages.search(stranger.token, client, "Bertoua", "Yaounde", day.plusDays(1), null);
        assertEquals(List.of(night), ids(next));
        assertEquals(List.of(1, 2), List.of(next.voyages().getFirst().fromIndex(), next.voyages().getFirst().toIndex()));
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, null, null, day.minusDays(1), null)));
        voyages.cancel(paul.token, client, night, "BREAKDOWN");
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, null, null, day, null)), "cancelled: no longer proposed");
    }

    @Test void aSearchRefusesWhatItCannotReadAndHasALimit() {
        UUID listed = leaving(clock.instant().plus(Duration.ofDays(1)), "Yaoundé", "Douala").voyageId();
        for (String[] words : new String[][] { { "a", null }, { "x".repeat(61), null }, { null, "\u0000\u0001\u0002" }, { "Yaoun\u202edé", null } }) {
            refused(VoyageException.Code.INVALID_REQUEST, () -> voyages.search(stranger.token, client, words[0], words[1], null, null));
        }
        for (String cursor : new String[] { "", "2", "abc", "1_2", "99999999999999999999_" + listed, "1_" + listed + "' OR '1'='1" }) {
            refused(VoyageException.Code.INVALID_REQUEST, () -> voyages.search(stranger.token, client, null, null, null, cursor), cursor);
        }
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, "%%", "__", null, null)), "never a pattern for the database");
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertEquals(List.of(), ids(voyages.search(stranger.token, client, null, null, null, null)), "a suspended driver's voyage");
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        clock.advance(61);
        for (int i = 0; i < 60; i++) voyages.search(stranger.token, client, "Garoua", null, null, null);
        assertTrue(retry(VoyageException.Code.RATE_LIMITED, () -> voyages.search(stranger.token, client, null, null, null, null)) > 0);
        assertEquals(List.of(listed), ids(voyages.search(agent.token, client, null, null, null, null)), "his own limit");
    }

    /** « Le passager qui a payé doit voir la voiture, sa couleur, sa plaque et le prénom du chauffeur »: he, and nobody else. */
    @Test void onlyThePassengerWhoPaidSeesTheCarAndTheMeetingPlace() {
        UUID voyage = trip(0, 0).voyageId();
        UUID waiting = seat(stranger, voyage, 0, 2, "awaiting_payment");
        refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(stranger.token, client, waiting), "not paid yet");
        state(waiting, "confirmed");
        var car = voyages.car(stranger.token, client, waiting);
        assertEquals(new com.waka.mobility.ride.PersistentRideService.DriverCard("Paul", "Toyota Hiace", "Blanc", "CE 3187 TX", null, true), car.driver());
        assertEquals("Yaoundé, gare de Mvan", car.meetingPlace());
        assertEquals(start.truncatedTo(java.time.temporal.ChronoUnit.SECONDS), car.meetingAt());
        assertEquals("CarView[REDACTED]", car.toString());
        for (Login other : List.of(agent, amina, paul)) {
            refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(other.token, client, waiting), "somebody else, another driver, the driver himself");
        }
        refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(stranger.token, client, UUID.randomUUID()));
        UUID further = seat(stranger, voyage, 1, 2, "boarded");
        assertEquals("Edéa", voyages.car(stranger.token, client, further).meetingPlace(), "his own stop");
        for (String ended : List.of("cancelled_by_client", "cancelled_by_driver", "no_show")) {
            state(further, ended);
            refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(stranger.token, client, further), ended);
        }
        until(start.plus(Duration.ofHours(28)).minusSeconds(1));
        assertNotNull(voyages.car(stranger.token, client, waiting));
        clock.advance(1);
        refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(stranger.token, client, waiting), "a day after his arrival");
        UUID next = trip(0, 0).voyageId(), paid = paidSeat(stranger, next, 0, 2);
        voyages.cancel(paul.token, client, next, "BREAKDOWN");
        refused(VoyageException.Code.NOT_FOUND, () -> voyages.car(stranger.token, client, paid), "the voyage is cancelled");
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
