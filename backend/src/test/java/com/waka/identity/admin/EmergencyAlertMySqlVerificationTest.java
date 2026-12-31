package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.incident.EmergencyAlerts;
import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.PersistentIncidentService;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;

/**
 * K82 (audit of 21 December 2026), on real MySQL (opt-in): the « Urgence » button tells the team, once per trip and person,
 * and the other party never knows. Random keys give each run its own namespace; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class EmergencyAlertMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", AMINA = "amina.nkoulou@yahoo.fr", MARIE = "marie.ngo@gmail.com", PAUL = "paul.etoa@gmail.com";
    private static final String IRENE = "irene.manga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofHours(12), Duration.ofHours(12), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final GeoPoint BASTOS = new GeoPoint(new BigDecimal("3.893412"), new BigDecimal("11.512345")), MVAN = new GeoPoint(new BigDecimal("3.81"), new BigDecimal("11.52"));
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AdminTeam team;
    private StaffNotices notices;
    private PersistentIncidentService incidents;
    private EmergencyAlerts alerts;
    private String gate;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        manager = new DataSourceTransactionManager(source);
        clock = new MutableClock(); mailbox = new Mailbox();
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(random(), random(), new SecureRandom()), clock),
                new SessionCrypto(random(), new SecureRandom()), new SessionPolicy(Duration.ofDays(60), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, vault(), new PasswordHasher(1_000, new SecureRandom()), mailbox, EmailAccounts.Policy.standard(), new SecureRandom());
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(random(), random(), "cle-locale", new SecureRandom()), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        notices = new StaffNotices(admin, manager, vault(), random(), null, () -> false, clock);
        var crypto = vault();
        incidents = new PersistentIncidentService(sessions, admin, jdbc, crypto, clock);
        alerts = new EmergencyAlerts(sessions, incidents, jdbc, crypto, clock);
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        List<String> refs = new ArrayList<>();
        for (String table : List.of("identity_account", "admin_invitation", "admin_grant", "incident")) refs.addAll(jdbc.queryForList("SELECT id FROM " + table + " WHERE gate_hash=?", String.class, gate));
        for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
        for (String table : List.of("staff_notice_recipient", "staff_notice", "money_seal", "incident_message", "emergency_alert", "incident", "people_lookup", "account_suspension",
                "voyage_reservation", "voyage_live", "voyage_stop", "voyage", "ride_reservation", "ride_search", "quote", "driver_application", "account_deletion", "admin_staff_post",
                "admin_invitation", "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                "identity_profile", "identity_account", "identity_google_token_use", "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    /** The heart of the matter: the team is told, once however often she presses, and the driver knows nothing. */
    @Test void aPassengerInDangerTellsTheTeamOnceAndTheDriverNeverKnows() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL), stranger = signUp(IRENE);
        UUID ride = ride(marie.account, paul.account, "boarded", null);
        UUID key = UUID.randomUUID();
        var first = alerts.alert(marie.token, client, key, "ride", ride, "117", null);
        assertEquals(1, first.presses());
        assertFalse(first.positionKept());
        assertFalse(first.idempotentReplay());
        assertEquals(first.alertId(), alerts.alert(marie.token, client, key, "ride", ride, "117", BASTOS).alertId(), "the same request sent again");
        assertTrue(alerts.alert(marie.token, client, key, "ride", ride, "117", null).idempotentReplay());
        assertEquals(1, presses(first.alertId()));
        refused(IncidentException.Code.IDEMPOTENCY_KEY_REUSED, () -> alerts.alert(marie.token, client, key, "ride", ride, "113", null));
        clock.advance(20);
        var second = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, null, null);
        assertEquals(first.alertId(), second.alertId());
        assertEquals(2, second.presses());
        assertEquals(first.firstAt(), second.firstAt());
        assertTrue(alerts.alert(marie.token, client, key, "ride", ride, "117", null).idempotentReplay(), "even after another touch");
        assertEquals(1, count("incident"));
        assertEquals(List.of("117"), jdbc.queryForList("SELECT called FROM emergency_alert WHERE gate_hash=?", String.class, gate), "the last number chosen stays");

        // Day and night, once, to the assistance; nothing to the two people of the ride.
        assertEquals(1, notices.run(now()).created());
        assertEquals(1, notices.unread(assistance.person.token, client, assistance.adminToken).count());
        assertTrue(notices.unread(assistance.person.token, client, assistance.adminToken).urgent());
        assertEquals(0, notices.run(now()).created());
        var seen = incidents.queue(assistance.person.token, client, assistance.adminToken).getFirst();
        assertEquals(first.alertId(), seen.incidentId());
        assertEquals("safety", seen.category());
        assertEquals("open", seen.state());
        assertTrue(seen.messages().getFirst().text().contains("117"));

        assertEquals(List.of(), incidents.mine(paul.token, client), "the driver sees nothing");
        refused(IncidentException.Code.NOT_FOUND, () -> incidents.message(paul.token, client, UUID.randomUUID(), first.alertId(), "reply", "Quoi ?"));
        refused(IncidentException.Code.NOT_FOUND, () -> alerts.locate(paul.token, client, first.alertId(), BASTOS));
        assertEquals(List.of("safety"), incidents.mine(marie.token, client).stream().map(PersistentIncidentService.IncidentView::category).toList());
        // An ordinary report stays possible beside the alert, and the other way round.
        assertNotEquals(first.alertId(), incidents.report(marie.token, client, UUID.randomUUID(), "ride", ride, "behaviour", "Il conduit trop vite.", null).incidentId());

        // His own alert, for the same ride: another one, that she does not see either.
        var his = alerts.alert(paul.token, client, UUID.randomUUID(), "ride", ride, "118", MVAN);
        assertNotEquals(first.alertId(), his.alertId());
        assertEquals(1, his.presses());
        assertTrue(incidents.mine(marie.token, client).stream().noneMatch(incident -> incident.incidentId().equals(his.alertId())));

        // Somebody else's ride, one that does not exist, and no session at all.
        refused(IncidentException.Code.NOT_FOUND, () -> alerts.alert(stranger.token, client, UUID.randomUUID(), "ride", ride, "117", BASTOS));
        refused(IncidentException.Code.NOT_FOUND, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", UUID.randomUUID(), "117", null));
        refused(IncidentException.Code.NOT_FOUND, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", ride, "117", null));
        assertThrows(SessionException.class, () -> alerts.alert("x".repeat(43).toCharArray(), client, UUID.randomUUID(), "ride", ride, "117", null));
        for (String bad : List.of("112", "", "+237117")) refused(IncidentException.Code.INVALID_REQUEST, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, bad, null));
    }

    @Test void aSecondDangerIsNeverClosedByAnOldAnswerAndRingsAgain() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID ride = ride(marie.account, paul.account, "confirmed", null);
        var alert = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null);
        notices.run(now());
        clock.advance(60);
        // She presses again while the agent decides: what he read is no longer true.
        alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, null, null);
        refused(IncidentException.Code.VERSION_CONFLICT, () -> incidents.decide(assistance.person.token, client, assistance.adminToken, UUID.randomUUID(), alert.alertId(), 1,
                "no_action", "CLIENT_JOINTE", null));
        incidents.decide(assistance.person.token, client, assistance.adminToken, UUID.randomUUID(), alert.alertId(), 2, "no_action", "CLIENT_JOINTE", null, null, null, true);
        clock.advance(5);
        var again = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "113", null);
        assertEquals(alert.alertId(), again.alertId());
        assertEquals(3, again.presses());
        var opened = incidents.queue(assistance.person.token, client, assistance.adminToken).getFirst();
        assertEquals("open", opened.state());
        assertNull(opened.decisionFinal());
        assertEquals("contest", opened.messages().getLast().kind());
        assertEquals(1, notices.run(now()).created(), "decided and in danger again within the same minute: it rings again");
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM staff_notice WHERE gate_hash=? AND kind='DANGER'", Integer.class, gate));
    }

    /**
     * Third review of 31 December 2026: « Urgence », an answer, a reply (open again, ordinary work), then « Urgence » once
     * more. The alert was found open, so nothing was written and nobody was told of the new danger.
     */
    @Test void urgencyPressedAgainAfterAReplyRingsLikeTheFirstTime() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID ride = ride(marie.account, paul.account, "confirmed", null);
        UUID alert = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null).alertId();
        notices.run(now());
        for (int round = 1; round <= 2; round++) {
            clock.advance(60);
            long version = incidents.queue(assistance.person.token, client, assistance.adminToken).getFirst().version();
            incidents.decide(assistance.person.token, client, assistance.adminToken, UUID.randomUUID(), alert, version, "no_action", "CLIENT_JOINTE", null);
            clock.advance(60);
            notices.run(now());
            incidents.message(marie.token, client, UUID.randomUUID(), alert, "reply", "Merci, ça va mieux.");
            clock.advance(60);
            notices.run(now());
            assertEquals(round, dangers(), "a reply is ordinary work");
            clock.advance(5);
            alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "113", null);
            var opened = incidents.queue(assistance.person.token, client, assistance.adminToken).getFirst();
            assertEquals("open", opened.state());
            assertEquals("contest", opened.messages().getLast().kind(), "the new danger is written");
            notices.run(now());
            assertEquals(round + 1, dangers(), "and it rings again");
            // Pressed once more meanwhile: the same danger, told once.
            alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "113", null);
            notices.run(now());
            assertEquals(round + 1, dangers());
        }
    }
    private int dangers() { return jdbc.queryForObject("SELECT COUNT(*) FROM staff_notice WHERE gate_hash=? AND kind='DANGER'", Integer.class, gate); }

    @Test void onlyAPaidTripAndUntilADayAfterItsEnd() {
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        for (String state : List.of("awaiting_payment", "expired")) {
            UUID unpaid = ride(marie.account, paul.account, state, "expired".equals(state) ? now() : null);
            refused(IncidentException.Code.NOT_REPORTABLE, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", unpaid, "117", null));
        }
        UUID ended = ride(marie.account, paul.account, "finished", now().minus(Duration.ofHours(23)));
        assertEquals(1, alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ended, "117", null).presses(), "he ended the ride, she is still in his car");
        UUID old = ride(marie.account, paul.account, "finished", now().minus(Duration.ofHours(25)));
        refused(IncidentException.Code.REPORT_WINDOW_CLOSED, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", old, "117", null));

        // A voyage: on board since this morning, its seat is « over » for the money only.
        UUID voyage = voyage(paul.account, now().minus(Duration.ofHours(3)));
        UUID seat = seat(voyage, marie.account, "boarded", now().minus(Duration.ofHours(3)));
        assertEquals(1, alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", seat, "117", null).presses());
        UUID last = voyage(paul.account, now().minus(Duration.ofHours(30)));
        UUID past = seat(last, marie.account, "boarded", now().minus(Duration.ofHours(30)));
        refused(IncidentException.Code.REPORT_WINDOW_CLOSED, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", past, "117", null));
        // Late, and still on the road: the car says so, not the timetable.
        jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?)", gate, last.toString(), sql(now().minus(Duration.ofHours(29))));
        assertEquals(1, alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", past, "117", null).presses());
    }

    @Test void theDriverOfAVoyageHasOneAlertWhicheverPassengerHisAppNames() {
        Person marie = signUp(MARIE), irene = signUp(IRENE), paul = signUp(PAUL);
        UUID voyage = voyage(paul.account, now());
        UUID one = seat(voyage, marie.account, "boarded", now()), two = seat(voyage, irene.account, "confirmed", null);
        var first = alerts.alert(paul.token, client, UUID.randomUUID(), "voyage", one, "117", null);
        var second = alerts.alert(paul.token, client, UUID.randomUUID(), "voyage", two, "113", null);
        assertEquals(first.alertId(), second.alertId());
        assertEquals(2, second.presses());
        assertNotEquals(first.alertId(), alerts.alert(irene.token, client, UUID.randomUUID(), "voyage", two, "117", null).alertId());
        assertEquals(List.of(), incidents.mine(marie.token, client));
        refused(IncidentException.Code.NOT_FOUND, () -> alerts.alert(irene.token, client, UUID.randomUUID(), "voyage", one, "117", null));
    }

    @Test void thePositionIsEncryptedAndErasedAfterThirtyDaysOrWithTheAccount() {
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID ride = ride(marie.account, paul.account, "boarded", null);
        var alert = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", BASTOS);
        assertTrue(alert.positionKept());
        byte[] kept = jdbc.queryForObject("SELECT position_cipher FROM emergency_alert WHERE gate_hash=?", byte[].class, gate);
        assertFalse(new String(kept, StandardCharsets.ISO_8859_1).contains("3.89"));
        assertTrue(incidents.mine(marie.token, client).getFirst().messages().stream().noneMatch(m -> m.text().contains("3.89")));
        // Found a moment after the touch: it replaces the first one, and nobody is told anything more.
        clock.advance(8);
        long version = incidents.mine(marie.token, client).getFirst().version();
        assertTrue(alerts.locate(marie.token, client, alert.alertId(), MVAN).positionKept());
        assertEquals(version, incidents.mine(marie.token, client).getFirst().version());
        assertEquals(1, presses(alert.alertId()));
        clock.advance(3_600);
        refused(IncidentException.Code.REPORT_WINDOW_CLOSED, () -> alerts.locate(marie.token, client, alert.alertId(), BASTOS));

        assertEquals(0, alerts.erasePositions(now().plus(Duration.ofDays(29))));
        assertEquals(1, alerts.erasePositions(now().plus(Duration.ofDays(30))));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM emergency_alert WHERE gate_hash=? AND position_cipher IS NULL AND position_erased_at IS NOT NULL", Integer.class, gate));
        assertEquals(1, count("incident"), "the alert stays");

        var his = alerts.alert(paul.token, client, UUID.randomUUID(), "ride", ride, null, BASTOS);
        jdbc.update("UPDATE ride_reservation SET state='finished',ended_at=? WHERE gate_hash=?", sql(now()), gate);
        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=?", gate);
        UUID closing = emails.startDeletion(paul.token, client);
        emails.confirmDeletion(paul.token, client, closing, mailbox.code(), 0);
        assertNull(jdbc.queryForObject("SELECT position_cipher FROM emergency_alert WHERE gate_hash=? AND incident_id=?", byte[].class, gate, his.alertId().toString()));
    }

    @Test void aFingerIsCountedAndAProgramIsStopped() throws Exception {
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID ride = ride(marie.account, paul.account, "boarded", null);
        // Four phones at the same moment: one alert.
        var together = new CyclicBarrier(4);
        try (var pool = Executors.newFixedThreadPool(4)) {
            var all = new ArrayList<java.util.concurrent.Future<EmergencyAlerts.Receipt>>();
            for (int i = 0; i < 4; i++) all.add(pool.submit(() -> { together.await(); return alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null); }));
            for (var one : all) one.get();
        }
        assertEquals(1, count("incident"));
        for (int i = 4; i < 30; i++) alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null);
        assertEquals(1, count("incident"));
        assertEquals(30, jdbc.queryForObject("SELECT presses FROM emergency_alert WHERE gate_hash=?", Integer.class, gate));
        var limited = assertThrows(IncidentException.class, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null));
        assertEquals(IncidentException.Code.TOO_MANY_REPORTS, limited.code());
        assertTrue(limited.retryAfterSeconds() > 0 && limited.retryAfterSeconds() <= 600);
        assertEquals(1, alerts.alert(paul.token, client, UUID.randomUUID(), "ride", ride, "117", null).presses(), "each person has his own count");

        // Five trips in a day, then no new one; an alert never uses up the ordinary reports.
        clock.advance(700);
        for (int i = 0; i < 4; i++) alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride(marie.account, paul.account, "finished", now()), "117", null);
        UUID sixth = ride(marie.account, paul.account, "finished", now());
        refused(IncidentException.Code.TOO_MANY_REPORTS, () -> alerts.alert(marie.token, client, UUID.randomUUID(), "ride", sixth, "117", null));
        assertEquals(31, alerts.alert(marie.token, client, UUID.randomUUID(), "ride", ride, "117", null).presses(), "the trips already told stay open to her");
        for (int i = 0; i < 6; i++) {
            UUID other = ride(marie.account, paul.account, "finished", now());
            assertFalse(incidents.report(marie.token, client, UUID.randomUUID(), "ride", other, "lost_item", "Mon sac est resté dans la voiture.", null).existing());
        }
    }

    // ---- Helpers ----

    private void refused(IncidentException.Code code, Supplier<?> operation) {
        assertEquals(code, assertThrows(IncidentException.class, operation::get).code());
    }
    private int presses(UUID alert) { return jdbc.queryForObject("SELECT presses FROM emergency_alert WHERE gate_hash=? AND incident_id=?", Integer.class, gate, alert.toString()); }
    private int count(String table) { return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate); }
    private Instant now() { return clock.instant(); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static String mac() { return UUID.randomUUID().toString().replace("-", "").repeat(2); }
    private static byte[] random() { byte[] key = new byte[32]; new SecureRandom().nextBytes(key); return key; }
    private static ProfileCrypto vault() { return new ProfileCrypto(random(), random(), "cle-locale", new SecureRandom()); }

    private UUID ride(UUID rider, UUID driver, String state, Instant ended) {
        UUID quote = UUID.randomUUID(), search = UUID.randomUUID(), ride = UUID.randomUUID();
        LocalDateTime at = sql((ended == null ? now() : ended).minus(Duration.ofMinutes(40)));
        boolean active = List.of("confirmed", "driver_arrived", "boarded").contains(state);
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,"
                + "band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at) VALUES (?,?,?,?,?,'shared',1,500,'launch-v1','B01',150,150,'cle-locale',?,?,?)",
                gate, quote.toString(), rider.toString(), mac(), mac(), new byte[32], at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,reservation_id,request_mac,created_at,expires_at) "
                + "VALUES (?,?,?,?,'matched',?,?,?,?)", gate, search.toString(), quote.toString(), rider.toString(), ride.toString(), mac(), at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,ended_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                + "VALUES (?,?,?,?,?,'shared',1,150,15,135,'launch-v1',?,?,?,?,'cle-locale',?,?,?)", gate, ride.toString(), search.toString(),
                rider.toString(), driver.toString(), state, active ? 1 : null, at.plusMinutes(3), ended == null ? null : sql(ended), mac(), new byte[16], at);
        return ride;
    }
    private UUID voyage(UUID driver, Instant departure) {
        var files = jdbc.queryForList("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?", String.class, gate, driver.toString());
        UUID file = files.isEmpty() ? UUID.randomUUID() : UUID.fromString(files.getFirst()), voyage = UUID.randomUUID();
        if (files.isEmpty()) jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','approved',1,3,'cle-locale',?,?,?,?)", gate, file.toString(), driver.toString(), new byte[32], sql(now()), sql(now()), sql(now()));
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, voyage.toString(), driver.toString(), file.toString(), sql(departure), mac(), mac(), sql(departure.minus(Duration.ofDays(1))));
        for (int stop = 0; stop < 2; stop++) jdbc.update("INSERT INTO voyage_stop (gate_hash,voyage_id,stop_index,place,planned_at) VALUES (?,?,?,?,?)", gate, voyage.toString(), stop,
                stop == 0 ? "Yaoundé" : "Douala", sql(departure.plus(Duration.ofHours(4L * stop))));
        return voyage;
    }
    private UUID seat(UUID voyage, UUID passenger, String state, Instant boarded) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,request_mac,payload_mac,"
                + "created_at,hold_expires_at,boarded_at) VALUES (?,?,?,?,0,1,1,5000,5000,?,?,?,?,?,?)", gate, id.toString(), voyage.toString(), passenger.toString(), state, mac(), mac(),
                sql(now()), sql(now()), boarded == null ? null : sql(boarded));
        return id;
    }

    /** The founder, then a member of the assistance invited by him. */
    private Staff founder;
    private Staff assistance() {
        founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SERVICE_CLIENT, MEMBRE);
        Person amina = signUp(AMINA);
        assertThrows(AdminException.class, () -> admin.open(amina.token, client, "123456"));
        Staff member = staff(amina);
        notices.run(now());
        notices.read(founder.person.token, client, founder.adminToken, notices.list(founder.person.token, client, founder.adminToken).asOf());
        return member;
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return new Staff(person, grant.token()); }
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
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
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-21T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
