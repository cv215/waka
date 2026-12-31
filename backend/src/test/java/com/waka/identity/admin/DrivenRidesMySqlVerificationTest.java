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
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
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
 * Founder, 22 December 2026 (« que tout ce qui est sur l'application ait de vrais rôles », K84), on the real MySQL: the
 * driver's own history, the client's verified identity beside their name, and the towns of a booked seat. At 4.5 km the
 * place costs 320 F (launch-v3), 279 F for the driver.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DrivenRidesMySqlVerificationTest {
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
    private PersistentProfileService profiles;
    private PersistentVoyageService voyages;
    private com.waka.mobility.incident.PersistentIncidentService incidents;
    private DataSourceTransactionManager manager;
    private final FakeProvider provider = new FakeProvider();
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
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[19], keys[20], "cle-1", random), Duration.ofSeconds(600), clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                com.waka.geo.RoutePathProvider.STRAIGHT, profiles, new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, provider, new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc, new ProfileCrypto(keys[17], keys[18], "cle-1", random), clock);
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
                        "voyage_live", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration", "admission_waiver",
                        "admission_document_review", "admission_photo_review", "admission_decision", "driver_document", "vehicle_photo",
                        "driver_application_command", "driver_application", "admin_session", "admin_totp", "admin_grant",
                        "identity_session", "identity_nickname", "identity_profile_command", "identity_profile", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_session_gate")) {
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

    /**
     * What he earned and with whom, never what the client paid or got back; only what is over; the rides of somebody else
     * never, even those the caller took as a client.
     */
    @Test void theDriverFindsTheRidesHeDroveAndNobodyElses() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login marie = login(phone(20)), aminata = login(phone(21));
        profiles.patch(marie.token, marie.client, UUID.randomUUID(), 1, "Marie Ngo");
        profiles.patch(aminata.token, aminata.client, UUID.randomUUID(), 1, "Aminata Bello");
        profiles.setNickname(aminata.token, aminata.client, "Mina");
        fund(marie, 10_000);
        fund(aminata, 10_000);
        assertEquals(List.of(), rides.drivenRides(paul.token, paul.client));

        UUID finished = finished(marie, paul);
        clock.advance(1);
        UUID absent = paid(aminata, paul);
        rides.driverAction(paul.token, paul.client, absent, "arrive", null);
        clock.advance(301);
        rides.driverAction(paul.token, paul.client, absent, "client_absent", null);
        UUID changed = paid(marie, paul);
        rides.cancelByClient(marie.token, marie.client, changed);
        clock.advance(1);
        UUID unpaid = accepted(marie, paul);
        rides.driverAction(paul.token, paul.client, unpaid, "cancel", null);
        clock.advance(1);
        UUID expired = accepted(marie, paul);
        clock.advance(181);
        assertEquals(List.of(), rides.driverRides(paul.token, paul.client));
        assertEquals("expired", state(expired));
        rides.presence(paul.token, paul.client, false, CENTRE);
        UUID others = finished(aminata, samuel);
        UUID running = boarded(marie, paul);

        var driven = rides.drivenRides(paul.token, paul.client);
        assertEquals(List.of(unpaid, changed, absent, finished), driven.stream().map(r -> r.reservationId()).toList(),
                "newest first, without the one in progress nor the one never paid in time");
        assertEquals(new PersistentRideService.DrivenRide(finished, "shared", 1, 279, "finished", instant("created_at", finished),
                instant("ended_at", finished), "Marie", true, false), driven.get(3));
        assertEquals(new PersistentRideService.DrivenRide(absent, "shared", 1, 0, "client_absent", instant("created_at", absent),
                instant("ended_at", absent), null, true, false), driven.get(2), "nobody travelled: the contact closed at once, and the name with it");
        assertEquals(List.of("cancelled_by_client:0:true", "cancelled_by_driver:0:false"),
                List.of(driven.get(1), driven.get(0)).stream().map(r -> r.state() + ":" + r.driverXaf() + ":" + r.paid()).toList(), "nothing earned on a ride cancelled");
        assertFalse(driven.toString().contains("Marie"), "never a name in a log");

        assertEquals(List.of(others), rides.drivenRides(samuel.token, samuel.client).stream().map(r -> r.reservationId()).toList());
        assertEquals(List.of(), rides.drivenRides(marie.token, marie.client), "a client drove none of them");
        assertEquals(4, rides.pastRides(marie.token, marie.client).size(), "the client's own history does not change");
        assertEquals(List.of(), rides.pastRides(paul.token, paul.client));
        assertEquals("boarded", state(running));

        // What this list offers: a paid ride may be reported, by its driver only.
        assertEquals("driver", incidents.report(paul.token, paul.client, UUID.randomUUID(), "ride", finished, "behaviour", "Le client a sali le siège.", false).viewerRole());
        assertEquals(com.waka.mobility.incident.IncidentException.Code.NOT_FOUND, assertThrows(com.waka.mobility.incident.IncidentException.class,
                () -> incidents.report(samuel.token, samuel.client, UUID.randomUUID(), "ride", finished, "behaviour", "Le client a sali le siège.", false)).code());
        assertEquals(com.waka.mobility.incident.IncidentException.Code.NOT_REPORTABLE, assertThrows(com.waka.mobility.incident.IncidentException.class,
                () -> incidents.report(paul.token, paul.client, UUID.randomUUID(), "ride", unpaid, "behaviour", "Le client a sali le siège.", false)).code());

        // The nickname the client chose, as during the ride; the account closed, the ride stays without it.
        assertEquals("Mina", rides.drivenRides(samuel.token, samuel.client).getFirst().clientFirstName());
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=created_at WHERE gate_hash=? AND id=?", gate, aminata.account.toString());
        assertNull(rides.drivenRides(samuel.token, samuel.client).getFirst().clientFirstName());

        // Founder, 31 December 2026 (« Faut pas garder les contacts des gens ou bien garder les pseudos des gens »): thirty
        // minutes after the ride, the contact is closed and the name leaves the history. The ride and the money stay.
        jdbc.update("UPDATE ride_reservation SET ended_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant().minusSeconds(1799), ZoneOffset.UTC), gate, finished.toString());
        assertEquals("Marie", rides.drivenRides(paul.token, paul.client).get(3).clientFirstName());
        clock.advance(1);
        var later = rides.drivenRides(paul.token, paul.client).get(3);
        assertNull(later.clientFirstName());
        assertEquals(279, later.driverXaf());

        // Nor where they live: the driver finds the district again, not the door. The client keeps their own places.
        assertEquals(CENTRE, rides.ride(marie.token, marie.client, finished).pickup());
        assertEquals(THERE, rides.ride(marie.token, marie.client, finished).dropoff());
        for (UUID over : List.of(finished, absent, changed)) {
            var seen = rides.ride(paul.token, paul.client, over);
            assertEquals(new GeoPoint(new BigDecimal("3.85"), new BigDecimal("11.5")), seen.pickup());
            assertEquals(THERE, seen.dropoff(), "a point already that round");
            assertNull(seen.route());
        }
        assertEquals(CENTRE, rides.ride(samuel.token, samuel.client, others).pickup(), "exact until then");
    }

    @Test void aShareStillHeldSaysSoAndAShareTakenBackIsNoLongerCounted() {
        Login paul = driver(phone(10), "CE 801-AB"), marie = login(phone(20));
        fund(marie, 10_000);
        // Ended far from the arrival: the money waits for « Es-tu bien arrivé ? ».
        UUID ride = boarded(marie, paul);
        rides.presence(paul.token, paul.client, true, CENTRE);
        rides.driverAction(paul.token, paul.client, ride, "finish", null);
        var waiting = rides.drivenRides(paul.token, paul.client).getFirst();
        assertTrue(waiting.shareHeld());
        assertEquals(279, waiting.driverXaf());
        assertEquals(0, earnings(paul));
        rides.answerArrival(marie.token, marie.client, ride, true);
        assertFalse(rides.drivenRides(paul.token, paul.client).getFirst().shareHeld());
        assertEquals(279, earnings(paul));

        // The assistance gave money back out of the driver's share: 100 F are no longer his; a refund refused takes nothing.
        UUID incident = incidents.report(marie.token, marie.client, UUID.randomUUID(), "ride", ride, "behaviour", "Le chauffeur conduisait trop vite.", false).incidentId();
        refund(incident, ride, marie, paul, "rejected", null);
        assertEquals(279, rides.drivenRides(paul.token, paul.client).getFirst().driverXaf());
        assertNull(rides.pastRides(marie.token, marie.client).getFirst().refundXaf(), "nothing came back");
        assertNull(rides.ride(marie.token, marie.client, ride).refundXaf());
        refund(incident, ride, marie, paul, "approved", 100);
        assertEquals(179, rides.drivenRides(paul.token, paul.client).getFirst().driverXaf());
        // Founder, 29 December 2026 (« si il y'a un problème son argent sera re crédité »): the client reads what came back, on
        // the ride and in his history; the driver what is left to him, never what the client got.
        assertEquals(150L, rides.pastRides(marie.token, marie.client).getFirst().refundXaf());
        assertEquals(150L, rides.ride(marie.token, marie.client, ride).refundXaf());
        assertEquals(179, rides.ride(paul.token, paul.client, ride).driverXaf());
        assertNull(rides.ride(paul.token, paul.client, ride).refundXaf());
    }

    @Test void theHistoryStopsAtThirtyRides() {
        Login paul = driver(phone(10), "CE 801-AB"), marie = login(phone(20));
        UUID last = null;
        for (int i = 0; i < 31; i++) {
            last = accepted(marie, paul);
            rides.driverAction(paul.token, paul.client, last, "cancel", null);
            clock.advance(61);
        }
        var driven = rides.drivenRides(paul.token, paul.client);
        assertEquals(30, driven.size());
        assertEquals(last, driven.getFirst().reservationId());
    }

    /** Asked for only: an app from before refuses a field more. Never a « no », whatever became of the video. */
    @Test void onlyAPayingClientWithAnAcceptedVideoIsShownAsVerified() {
        Login paul = driver(phone(10), "CE 801-AB"), marie = login(phone(20)), aminata = login(phone(21));
        fund(marie, 10_000);
        fund(aminata, 10_000);
        IdentityVideoFixtures.accepted(jdbc, gate, marie.account, clock.instant());
        UUID ride = accepted(marie, paul);
        assertNull(verified(paul, ride), "not paid yet: nothing about the client, as for the first name");
        assertTrue(pay.pay(marie.token, marie.client, UUID.randomUUID(), "ride", ride, "credit", null, null).applied());
        assertEquals(true, verified(paul, ride));
        assertNull(rides.driverRides(paul.token, paul.client).getFirst().clientIdentityVerified(), "not asked");
        assertNull(rides.ride(marie.token, marie.client, ride).clientIdentityVerified());
        assertNull(rides.ride(paul.token, paul.client, ride).clientIdentityVerified());
        rides.driverAction(paul.token, paul.client, ride, "board", rides.ride(marie.token, marie.client, ride).boardingCode());
        assertEquals(true, verified(paul, ride));
        rides.presence(paul.token, paul.client, true, THERE);
        rides.driverAction(paul.token, paul.client, ride, "finish", null);

        // A video waiting or refused says nothing at all.
        IdentityVideoFixtures.accepted(jdbc, gate, aminata.account, clock.instant());
        UUID other = paid(aminata, paul);
        assertEquals(true, verified(paul, other));
        jdbc.update("UPDATE identity_video SET state='refused',reason_code='CARD_UNREADABLE' WHERE gate_hash=? AND account_id=?", gate, aminata.account.toString());
        assertNull(verified(paul, other));
    }
    private Boolean verified(Login driver, UUID ride) {
        return rides.driverRides(driver.token, driver.client, true).stream().filter(r -> r.reservationId().equals(ride)).findFirst().orElseThrow().clientIdentityVerified();
    }

    /** « Activité » names a voyage by its two towns (K84), for the seats of the caller only. */
    @Test void aBookedSeatCarriesTheTownsOfItsOwnSectionWhenAsked() {
        Login paul = driver(phone(10), "CE 801-AB"), marie = login(phone(20)), aminata = login(phone(21));
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var voyage = voyages.publish(paul.token, paul.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(3))),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 4000, "0-2", 6000, "1-2", 2000));
        UUID whole = voyages.reserve(marie.token, marie.client, UUID.randomUUID(), voyage.voyageId(), 0, 2, 1).reservationId();
        // One seat to pay at a time (K80): the first is paid before the second is booked.
        fund(marie, 10_000);
        assertTrue(pay.pay(marie.token, marie.client, UUID.randomUUID(), "voyage", whole, "credit", null, null).applied());
        clock.advance(1);
        UUID part = voyages.reserve(marie.token, marie.client, UUID.randomUUID(), voyage.voyageId(), 1, 2, 1).reservationId();
        voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1);
        assertEquals(List.of(part + ": Edéa > Douala, Akwa", whole + ": Yaoundé, gare de Mvan > Douala, Akwa"),
                voyages.myReservationsWithPlaces(marie.token, marie.client).stream().map(r -> r.reservationId() + ": " + r.fromPlace() + " > " + r.toPlace()).toList());
        var before = voyages.myReservations(marie.token, marie.client);
        assertEquals(List.of(part, whole), before.stream().map(r -> r.reservationId()).toList());
        assertTrue(before.stream().allMatch(r -> r.fromPlace() == null && r.toPlace() == null), "not asked");
        assertEquals(before, voyages.myReservationsWithPlaces(marie.token, marie.client).stream().map(r -> new PersistentVoyageService.ReservationView(
                r.reservationId(), r.voyageId(), r.fromIndex(), r.toIndex(), r.seats(), r.seatPriceXaf(), r.totalXaf(), r.state(), r.holdExpiresAt(), r.boardingAt(),
                r.refundXaf(), r.driverXaf(), r.wakaXaf(), r.feePercent(), r.boardingCode(), r.idempotentReplay())).toList(), "nothing else changes");
        assertEquals(List.of(), voyages.myReservationsWithPlaces(paul.token, paul.client));
    }

    /** A refund decided on this ride, as FINANCE leaves it: approved (with the driver's part) or rejected. */
    private void refund(UUID incident, UUID ride, Login client, Login driver, String state, Integer taken) {
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        String message = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,text_cipher,request_mac,payload_mac,created_at) "
                + "SELECT gate_hash,?,incident_id,author_account_id,'assistance','decision','refund_review','SPEEDING_REPORTED',key_id,text_cipher,?,payload_mac,? FROM incident_message "
                + "WHERE gate_hash=? AND incident_id=? AND kind='report'", message, message.replace("-", "").repeat(2), now, gate, incident.toString());
        jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,ride_reservation_id,client_account_id,driver_account_id,amount_xaf,fault,state,"
                + "version,decision_message_id,decided_by,decided_reason_code,decided_at,settled_by,settled_reason_code,settled_at,driver_taken_xaf,revenue_taken_xaf) "
                + "VALUES (?,?,?,'ride',?,?,?,150,'driver',?,1,?,?,'SPEEDING_REPORTED',?,?,?,?,?,?)", gate, UUID.randomUUID().toString(), incident.toString(), ride.toString(),
                client.account.toString(), driver.account.toString(), state, message, agent.account.toString(), now, agent.account.toString(),
                taken == null ? "NOT_JUSTIFIED" : null, now, taken, taken == null ? null : 150 - taken);
    }

    // ---- Rides ----

    @Test void onlyTheRequestingPassengerSeesNearbyCellsAndOnlyUntilMatched() {
        Login driver = driver(phone(10), "CE 801-AB"), rider = login(phone(20)), other = login(phone(21));
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        var cell = new GeoPoint(new BigDecimal("3.849"), new BigDecimal("11.502"));
        assertEquals(List.of(cell), rides.nearbyCars(rider.token, rider.client, quote.quoteId(), false));
        assertTrue(rides.nearbyCars(other.token, other.client, quote.quoteId(), false).isEmpty());
        clock.advance(61);
        assertTrue(rides.nearbyCars(rider.token, rider.client, quote.quoteId(), false).isEmpty());
        rides.presence(driver.token, driver.client, true, CENTRE);
        var search = rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        assertTrue(rides.nearbyCars(rider.token, rider.client, quote.quoteId(), false).isEmpty());
        assertTrue(rides.nearbyCars(other.token, other.client, search.searchId(), true).isEmpty());
        assertEquals(List.of(cell), rides.nearbyCars(rider.token, rider.client, search.searchId(), true));
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        rides.respond(driver.token, driver.client, proposal.proposalId(), true);
        assertTrue(rides.nearbyCars(rider.token, rider.client, search.searchId(), true).isEmpty());
        assertTrue(rides.nearbyCars(rider.token, rider.client, quote.quoteId(), false).isEmpty());
    }

    @Test void onlyTheFounderAndWhoHeGaveItToReadTheCurrentFleet() {
        agent = login(AGENT);
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.HABILITATIONS));
        adminToken = openSession(agent);
        Login driver = driver(phone(10), "CE 801-AB"), group = login(phone(20)), other = login(phone(21)), viewer = login(phone(22));
        admin.grant(agent.token, agent.client, adminToken, viewer.account, AdminFunction.STATISTICS, "TEST_STATISTICS");
        char[] viewerToken = openSession(viewer);
        var voyageKey = new ProfileCrypto(keys[15], keys[16], "cle-1", new SecureRandom());
        var fleet = new AdminLiveRides(admin, applications, new ProfileCrypto(keys[11], keys[12], "cle-1", new SecureRandom()), voyageKey);
        java.util.function.Supplier<List<AdminLiveRides.Vehicle>> cars = () -> fleet.view(agent.token, agent.client, adminToken).vehicles();
        fund(group, 50_000);
        fund(other, 50_000);
        rides.presence(driver.token, driver.client, true, CENTRE, THERE);
        assertTrue(cars.get().isEmpty());
        int people = 2;
        var ids = new ArrayList<UUID>();
        for (Login rider : List.of(group, other)) {
            var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, people, CENTRE, THERE);
            rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
            var offer = rides.proposals(driver.token, driver.client).getFirst();
            UUID id = rides.respond(driver.token, driver.client, offer.proposalId(), true).reservationId();
            ids.add(id);
            assertEquals(people == 2 ? 0 : 1, cars.get().size());
            assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
            if (people == 2) {
                assertEquals(2, cars.get().getFirst().waiting());
                rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
            }
            people--;
        }
        assertEquals(AdminException.Code.NOT_AUTHORIZED, assertThrows(AdminException.class,
                () -> fleet.view(viewer.token, viewer.client, viewerToken)).code());
        UUID given = admin.grant(agent.token, agent.client, adminToken, viewer.account, AdminFunction.LIVE_RIDES, "NOUVELLE_MISSION").grantId();
        var seen = fleet.view(viewer.token, viewer.client, viewerToken).vehicles();
        assertEquals(cars.get().stream().map(AdminLiveRides.Vehicle::rides).toList(), seen.stream().map(AdminLiveRides.Vehicle::rides).toList(), "K106: given by the founder");
        assertNotEquals(cars.get().getFirst().id(), seen.getFirst().id(), "a car's reference is never the same for two people");
        admin.revoke(agent.token, agent.client, adminToken, given, "FIN_DE_MISSION");
        assertEquals(AdminException.Code.NOT_AUTHORIZED, assertThrows(AdminException.class,
                () -> fleet.view(viewer.token, viewer.client, viewerToken)).code(), "taken back, at once");
        var exact = new GeoPoint(new BigDecimal("3.848056"), new BigDecimal("11.502031"));
        rides.presence(driver.token, driver.client, true, exact, THERE);
        var snapshot = cars.get();
        assertEquals(1, snapshot.size());
        var car = snapshot.getFirst();
        assertTrue(car.id().matches("[0-9a-f]{24}"));
        assertEquals("shared", car.mode());
        assertEquals("Yaoundé", car.city());
        assertEquals(2, car.rides());
        assertEquals(2, car.onboard());
        assertEquals(1, car.waiting());
        assertEquals(4, car.capacity());
        assertEquals(new AdminLiveRides.Position(new BigDecimal("3.8481"), new BigDecimal("11.5020"), clock.instant().toString()), car.position());
        clock.advance(61);
        assertNull(cars.get().getFirst().position());
        assertEquals(car.id(), cars.get().getFirst().id());
        rides.presence(driver.token, driver.client, true, CENTRE, THERE);
        rides.driverAction(driver.token, driver.client, ids.getLast(), "board", rides.ride(other.token, other.client, ids.getLast()).boardingCode());
        assertEquals(3, cars.get().getFirst().onboard());
        rides.presence(driver.token, driver.client, true, THERE);
        rides.driverAction(driver.token, driver.client, ids.getFirst(), "finish", null);
        assertEquals(1, cars.get().getFirst().onboard());
        rides.driverAction(driver.token, driver.client, ids.getLast(), "finish", null);
        assertTrue(cars.get().isEmpty());
        clock.advance(1);
        var vip = boarded(other, driver, Mode.VIP);
        assertEquals("vip", cars.get().getFirst().mode());
        rides.presence(driver.token, driver.client, true, THERE);
        rides.driverAction(driver.token, driver.client, vip, "finish", null);
        rides.presence(driver.token, driver.client, false, THERE);
        assertTrue(cars.get().isEmpty());

        var live = new com.waka.mobility.voyage.VoyageLiveService(sessions, jdbc,
                new com.waka.mobility.voyage.VoyageRoads(com.waka.geo.RoutePathProvider.STRAIGHT, clock), voyageKey, clock);
        Instant start = clock.instant().plus(Duration.ofHours(1));
        UUID trip = voyages.publish(driver.token, driver.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(2))),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 4, Map.of("0-1", 4000, "0-2", 6000, "1-2", 2000)).voyageId();
        UUID a = voyages.reserve(group.token, group.client, UUID.randomUUID(), trip, 0, 1, 2).reservationId();
        UUID b = voyages.reserve(other.token, other.client, UUID.randomUUID(), trip, 1, 2, 1).reservationId();
        assertTrue(pay.pay(group.token, group.client, UUID.randomUUID(), "voyage", a, "credit", null, null).applied());
        assertTrue(pay.pay(other.token, other.client, UUID.randomUUID(), "voyage", b, "credit", null, null).applied());
        voyages.board(driver.token, driver.client, trip, voyages.myReservations(group.token, group.client).getFirst().boardingCode());
        for (int i = 0; i < 3; i++) {
            clock.advance(600);
            sessions.authenticate(driver.token, driver.client);
            assertTrue(cars.get().isEmpty());
        }
        live.depart(driver.token, driver.client, trip);
        assertNull(cars.get().getFirst().position());
        live.moved(driver.token, driver.client, trip, exact);
        var bus = cars.get().getFirst();
        assertEquals("voyage", bus.mode());
        assertEquals("Yaoundé", bus.city());
        assertEquals(4, bus.capacity());
        assertEquals(2, bus.rides());
        assertEquals(2, bus.onboard());
        assertEquals(1, bus.waiting());
        assertNotNull(bus.position());
        live.stopArrived(driver.token, driver.client, trip, 1);
        assertEquals(0, cars.get().getFirst().onboard());
        assertEquals(1, cars.get().getFirst().waiting());
        live.stopLeft(driver.token, driver.client, trip, 1);
        assertEquals(0, cars.get().getFirst().waiting());
        live.arrive(driver.token, driver.client, trip);
        assertTrue(cars.get().isEmpty());
        admin.close(agent.token, agent.client, adminToken);
        assertEquals(AdminException.Code.INVALID_ADMIN_SESSION, assertThrows(AdminException.class, cars::get).code());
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
    private UUID finished(Login rider, Login driver) {
        UUID id = boarded(rider, driver);
        rides.presence(driver.token, driver.client, true, THERE);
        assertEquals("finished", rides.driverAction(driver.token, driver.client, id, "finish", null).state());
        rides.answerArrival(rider.token, rider.client, id, true);
        rides.presence(driver.token, driver.client, false, THERE);
        return id;
    }
    private String state(UUID ride) {
        return jdbc.queryForObject("SELECT state FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString());
    }
    private Instant instant(String column, UUID ride) {
        return jdbc.queryForObject("SELECT " + column + " FROM ride_reservation WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, ride.toString())
                .toInstant(ZoneOffset.UTC);
    }
    // ---- Money ----

    private long earnings(Login who) { return Ledger.balance(jdbc, gate, Ledger.earnings(who.account.toString())); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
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
    }
}
