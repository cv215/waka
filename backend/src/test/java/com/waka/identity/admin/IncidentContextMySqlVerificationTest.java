package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.incident.EmergencyAlerts;
import com.waka.mobility.incident.PersistentIncidentService;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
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
 * K82 (audit of 21 December 2026), on real MySQL (opt-in): from a serious report, the assistance reaches the account to
 * suspend, and the place of an « Urgence »; nobody else does. Random keys give each run its own namespace; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class IncidentContextMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", AMINA = "amina.nkoulou@yahoo.fr", MARIE = "marie.ngo@gmail.com", PAUL = "paul.etoa@gmail.com";
    private static final String IRENE = "irene.manga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofHours(12), Duration.ofHours(12), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final GeoPoint BASTOS = new GeoPoint(new BigDecimal("3.893412"), new BigDecimal("11.512345"));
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
    private AccountSuspensions suspensions;
    private PersistentProfileService profiles;
    private IncidentContexts contexts;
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
        suspensions = new AccountSuspensions(admin, team);
        profiles = new PersistentProfileService(sessions, jdbc, manager, vault(), Duration.ofMinutes(10), clock);
        contexts = new IncidentContexts(admin, suspensions, profiles, alerts);
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        List<String> refs = new ArrayList<>();
        for (String table : List.of("identity_account", "admin_invitation", "admin_grant", "incident")) refs.addAll(jdbc.queryForList("SELECT id FROM " + table + " WHERE gate_hash=?", String.class, gate));
        for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
        for (String table : List.of("staff_notice_recipient", "staff_notice", "money_seal", "incident_message", "emergency_alert", "incident", "people_lookup", "account_suspension",
                "voyage_reservation", "voyage_live", "voyage_stop", "voyage", "ride_reservation", "ride_search", "quote", "driver_application", "account_deletion", "admin_staff_post",
                "admin_invitation", "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                "identity_profile_command", "identity_profile", "identity_account", "identity_google_token_use", "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    /** The point of the audit: from a serious report, the right account in two touches, with the rules of the suspension. */
    @Test void theAgentSeesBothAccountsAndSuspendsTheRightOne() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        profiles.patch(marie.token, client, UUID.randomUUID(), profiles.read(marie.token, client).version(), "Marie Ngo");
        profiles.patch(paul.token, client, UUID.randomUUID(), profiles.read(paul.token, client).version(), "Paul Etoa");
        UUID ride = ride(marie.account, paul.account, "boarded", null);
        UUID report = incidents.report(marie.token, client, UUID.randomUUID(), "ride", ride, "safety", "Il m'a menacée.", null).incidentId();
        var seen = contexts.context(assistance.person.token, client, assistance.adminToken, report);
        assertEquals(new IncidentContexts.Party(marie.account, "Marie Ngo", "active"), seen.client());
        assertEquals(new IncidentContexts.Party(paul.account, "Paul Etoa", "active"), seen.driver());
        assertEquals("client", seen.reportedBy());
        assertEquals(ride, seen.reservationId());
        assertEquals("boarded", seen.trip().state());
        assertTrue(seen.trip().underWay());
        assertNull(seen.alert(), "an ordinary report has no position");
        assertEquals(List.of(), seen.others());
        assertEquals(List.of(), contexts.alerts(assistance.person.token, client, assistance.adminToken));

        suspensions.suspend(assistance.person.token, client, assistance.adminToken, seen.driver().accountId(), UUID.randomUUID(), "Menaces signalées par sa passagère.");
        assertEquals("suspended", contexts.context(assistance.person.token, client, assistance.adminToken, report).driver().state());
        assertEquals("active", contexts.context(assistance.person.token, client, assistance.adminToken, report).client().state());
        assertEquals(List.of("INCIDENT_REVIEW:READ", "INCIDENT_REVIEW:READ", "INCIDENT_REVIEW:READ"), readings(assistance, report));
    }

    @Test void anAlertShowsWhereWhenAndWhoElseIsInTheCar() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), irene = signUp(IRENE), paul = signUp(PAUL);
        UUID voyage = voyage(paul.account, now().minus(Duration.ofHours(1)));
        UUID hers = seat(voyage, marie.account, "boarded", now().minus(Duration.ofHours(1)));
        seat(voyage, irene.account, "confirmed", null);
        seat(voyage, signUp("samuel.biya@gmail.com").account, "awaiting_payment", null);
        Instant first = now();
        var alert = alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", hers, "117", BASTOS);
        clock.advance(30);
        alerts.alert(marie.token, client, UUID.randomUUID(), "voyage", hers, null, null);
        assertEquals(List.of(new IncidentContexts.AlertLine(alert.alertId(), first, now(), 2)), contexts.alerts(assistance.person.token, client, assistance.adminToken));
        var seen = contexts.context(assistance.person.token, client, assistance.adminToken, alert.alertId());
        assertEquals(new IncidentContexts.Alert(first, now(), 2, "117", BASTOS.latitude(), BASTOS.longitude(), first, false), seen.alert());
        assertEquals("Yaoundé", seen.trip().from());
        assertEquals("Douala", seen.trip().to());
        assertTrue(seen.trip().underWay(), "between its two planned times");
        assertEquals(List.of(irene.account), seen.others().stream().map(other -> other.person().accountId()).toList(), "the unpaid seat is nobody in this car");
        assertEquals(List.of("EMERGENCY_POSITION:READ"), readings(assistance, alert.alertId()));
        assertFalse(jdbc.queryForList("SELECT * FROM audit_event WHERE object_ref=?", alert.alertId().toString()).toString().contains("3.89"), "never the position in the journal");

        // Thirty days later: the alert stays, not the place.
        alerts.erasePositions(now().plus(Duration.ofDays(31)));
        var later = contexts.context(assistance.person.token, client, assistance.adminToken, alert.alertId()).alert();
        assertNull(later.latitude());
        assertNull(later.positionAt());
        assertTrue(later.positionErased());

        // His own alert, during a shared ride: the other passenger of the car too, and not the client of the day before.
        UUID one = ride(marie.account, paul.account, "finished", now().minus(Duration.ofMinutes(5)));
        ride(irene.account, paul.account, "boarded", null);
        ride(signUp("samuel.biya2@gmail.com").account, paul.account, "finished", now().minus(Duration.ofHours(20)));
        var his = alerts.alert(paul.token, client, UUID.randomUUID(), "ride", one, "113", null);
        var driver = contexts.context(assistance.person.token, client, assistance.adminToken, his.alertId());
        assertEquals("driver", driver.reportedBy());
        assertFalse(driver.trip().underWay());
        assertNull(driver.alert().latitude());
        assertFalse(driver.alert().positionErased(), "his phone never gave one");
        assertEquals(List.of(irene.account), driver.others().stream().map(other -> other.person().accountId()).toList());
    }

    @Test void onlyTheAssistanceAndNeverAPartyNorAnotherReport() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID hers = ride(assistance.person.account, paul.account, "boarded", null);
        var own = alerts.alert(paul.token, client, UUID.randomUUID(), "ride", hers, "117", BASTOS);
        // The agent is the client of this ride: she never learns that the driver alerted the team.
        refused(AdminException.Code.NOT_FOUND, () -> contexts.context(assistance.person.token, client, assistance.adminToken, own.alertId()));
        assertEquals(List.of(), contexts.alerts(assistance.person.token, client, assistance.adminToken));
        assertEquals(List.of("INCIDENT_REVIEW:DENIED"), readings(assistance, own.alertId()));
        // The founder is no party: he sees it, and a member of the team by name.
        var seen = contexts.context(founder.person.token, client, founder.adminToken, own.alertId());
        assertEquals(assistance.person.account, seen.client().accountId());
        refused(AdminException.Code.NOT_FOUND, () -> contexts.context(assistance.person.token, client, assistance.adminToken, UUID.randomUUID()));

        // For an agent, a colleague or a closed account has neither name nor link.
        UUID colleague = ride(marie.account, founder.person.account, "boarded", null);
        var about = alerts.alert(marie.token, client, UUID.randomUUID(), "ride", colleague, "117", null);
        var limited = contexts.context(assistance.person.token, client, assistance.adminToken, about.alertId());
        assertEquals(new IncidentContexts.Party(null, null, "restricted"), limited.driver());
        assertEquals(marie.account, limited.client().accountId());
        jdbc.update("UPDATE identity_account SET status='DELETED',deleted_at=?,phone_lookup_mac=NULL,phone_verified_at=NULL,google_lookup_mac=NULL,google_linked_at=NULL,"
                + "email_lookup_mac=NULL,email_cipher=NULL,email_key_id=NULL,email_verified_at=NULL,password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?",
                sql(now()), gate, marie.account.toString());
        assertEquals(new IncidentContexts.Party(null, null, "restricted"), contexts.context(assistance.person.token, client, assistance.adminToken, about.alertId()).client());

        // Closed for good: the place and the names are read no more.
        jdbc.update("UPDATE incident SET state='decided',decision_final=1 WHERE gate_hash=? AND id=?", gate, about.alertId().toString());
        refused(AdminException.Code.NOT_FOUND, () -> contexts.context(assistance.person.token, client, assistance.adminToken, about.alertId()));

        // Another function of the team, and an ordinary account: nothing at all.
        team.invite(founder.person.token, client, founder.adminToken, IRENE, StaffPost.FINANCES, MEMBRE);
        Person irene = signUp(IRENE);
        assertThrows(AdminException.class, () -> admin.open(irene.token, client, "123456"));
        Staff finance = staff(irene);
        refused(AdminException.Code.NOT_AUTHORIZED, () -> contexts.context(finance.person.token, client, finance.adminToken, own.alertId()));
        refused(AdminException.Code.NOT_AUTHORIZED, () -> contexts.alerts(finance.person.token, client, finance.adminToken));
        assertThrows(RuntimeException.class, () -> contexts.context(paul.token, client, assistance.adminToken, own.alertId()));
    }

    /** Founder, 30 December 2026 (« Montrer le compte »): the « Non » of thirty days, and those closed without action. */
    @Test void theAgentSeesHowOftenThisClientSaidNo() {
        Staff assistance = assistance();
        Person marie = signUp(MARIE), paul = signUp(PAUL);
        UUID current = ride(marie.account, paul.account, "boarded", null);
        UUID report = incidents.report(marie.token, client, UUID.randomUUID(), "ride", current, "safety", "Il m'a menacée.", null).incidentId();
        Supplier<IncidentContexts.ArrivalAnswers> read = () -> contexts.arrivalAnswers(assistance.person.token, client, assistance.adminToken, report);
        assertEquals(new IncidentContexts.ArrivalAnswers(report, 30, 0, 0), read.get());

        answered(marie, paul, "no", Duration.ofDays(2), "no_action");
        answered(marie, paul, "no", Duration.ofDays(3), "refund_review");
        answered(marie, paul, "no", Duration.ofDays(29), null);
        answered(marie, paul, "no", Duration.ofDays(31), "no_action");
        answered(marie, paul, "yes", Duration.ofDays(4), null);
        answered(paul, marie, "no", Duration.ofDays(1), "no_action");
        assertEquals(new IncidentContexts.ArrivalAnswers(report, 30, 3, 1), read.get(), "hers, thirty days, « Oui » and other people's left out");
        // Contested, then decided again: only the last word counts.
        String first = jdbc.queryForObject("SELECT i.id FROM incident i JOIN incident_message m ON m.gate_hash=i.gate_hash AND m.incident_id=i.id WHERE i.gate_hash=? "
                + "AND i.client_account_id=? AND m.decision='refund_review'", String.class, gate, marie.account.toString());
        decision(UUID.fromString(first), assistance.person.account, "no_action", 2);
        assertEquals(2, read.get().dismissed());

        assertThrows(AdminException.class, () -> contexts.arrivalAnswers(paul.token, client, assistance.adminToken, report), "not the driver");
        UUID own = incidents.report(paul.token, client, UUID.randomUUID(), "ride", ride(assistance.person.account, paul.account, "boarded", null), "behaviour", "Client en retard.", null).incidentId();
        refused(AdminException.Code.NOT_FOUND, () -> contexts.arrivalAnswers(assistance.person.token, client, assistance.adminToken, own));
        assertEquals(List.of("ARRIVAL_ANSWERS:DENIED"), readings(assistance, own));
        refused(AdminException.Code.NOT_FOUND, () -> contexts.arrivalAnswers(assistance.person.token, client, assistance.adminToken, UUID.randomUUID()));
    }

    /** A finished ride whose client answered; {@code decided}: the last word of the report her « Non » opened, null while it is open. */
    private void answered(Person rider, Person driver, String answer, Duration ago, String decided) {
        Instant end = now().minus(ago);
        UUID ride = ride(rider.account, driver.account, "finished", end), incident = UUID.randomUUID();
        jdbc.update("UPDATE ride_reservation SET arrival_asked_at=?,arrival_answer=?,arrival_answered_at=? WHERE gate_hash=? AND id=?", sql(end), answer, sql(end.plusSeconds(60)),
                gate, ride.toString());
        if (answer.equals("yes")) return;
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,category,state,open_marker,version,request_mac,payload_mac,"
                + "created_at,updated_at) VALUES (?,?,'ride',?,?,'client',?,?,'payment',?,1,1,?,?,?,?)", gate, incident.toString(), ride.toString(), rider.account.toString(),
                rider.account.toString(), driver.account.toString(), decided == null ? "open" : "decided", mac(), mac(), sql(end), sql(end));
        if (decided != null) decision(incident, founder.person.account, decided, 1);
    }
    private void decision(UUID incident, UUID agent, String decision, int position) {
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,request_mac,payload_mac,created_at,position) "
                + "VALUES (?,?,?,?,'assistance','decision',?,'INSUFFICIENT_EVIDENCE','cle-locale',?,?,?,?)", gate, UUID.randomUUID().toString(), incident.toString(), agent.toString(),
                decision, mac(), mac(), sql(now()), position);
    }

    private void refused(AdminException.Code code, Supplier<?> operation) {
        assertEquals(code, assertThrows(AdminException.class, operation::get).code());
    }
    private List<String> readings(Staff agent, UUID incident) {
        return jdbc.queryForList("SELECT CONCAT(reason_code,':',outcome) FROM audit_event WHERE event_type='INCIDENT_CONTEXT_READ' AND actor_ref=? AND object_ref=? ORDER BY occurred_at,id",
                String.class, agent.person.account.toString(), incident.toString());
    }

    // ---- Helpers ----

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
