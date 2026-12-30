package com.waka.identity.admin;

import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.DriverFileSteps;
import com.waka.identity.admission.KeyFilePieces;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.api.KeyFilePiecesController;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockMvcRequestBuilders;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

/**
 * K90 on real MySQL (opt-in; founder, 24 December 2026): the pieces the daily reminder names first are chosen freely in the
 * administration by the founder, the deputy and the chief examiner, and each person is told only of those his own file
 * still lacks.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class KeyFilePiecesMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com", SANDRINE = "sandrine.owona@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/settings/key-file-pieces";
    private static final String ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private KeyFilePieces keyPieces;
    private PersistentDriverApplicationService applications;
    private byte[][] keys;
    private String gate;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        keys = new byte[11][32];
        for (byte[] key : keys) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(keys[0], keys[1], random), clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, keys[9], clock); // the posts are sealed, as on the real server
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random),
                new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[5], keys[6], "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        var crypto = new AdmissionCrypto(keys[7], keys[8], "cle-locale", random);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, crypto, Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        keyPieces = new KeyFilePieces(admin, team, applications, jdbc, manager, crypto, gate);
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM key_file_piece_setting_change WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "key_file_piece_setting", "key_file_piece_setting_change", "driver_file_step_setting", "admission_photo_review", "admission_decision", "driver_document",
                        "vehicle_photo", "identity_video", "admission_declaration", "driver_application_command", "driver_application", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void theFounderTheDeputyAndTheChiefChooseAndTheOthersOnlyRead() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.EXAMINATEUR, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN)), bruno = staff(signUp(BRUNO));
        MockMvc mvc = mvc();

        // Nothing chosen yet: the starting list, known to everyone who examines files.
        JsonNode start = json(expect(mvc, as(amina, get(ROUTE)), 200, null));
        assertEquals("[\"IDENTITY\",\"DRIVING_LICENCE\",\"IDENTITY_VIDEO\"]", start.get("pieces").toString());
        assertEquals(10, start.get("known").size());
        assertFalse(start.get("mayChange").asBoolean());
        assertTrue(start.get("updatedAt").isNull() && start.get("updatedBy").isNull());

        // Refused, and nothing written: an ordinary examiner, another post, no administrative session, no session at all.
        String two = "{\"pieces\":[\"INSURANCE\",\"IDENTITY\"]}";
        expect(mvc, put(amina, UUID.randomUUID(), two), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, put(amina, UUID.randomUUID(), "{\"pieces\":[\"INCONNUE\"]}"), 403, "ACTION_NOT_ALLOWED", "the right first");
        expect(mvc, as(bruno, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, put(bruno, UUID.randomUUID(), two), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, get(ROUTE).header("Authorization", "Bearer " + new String(paul.person.token)).header("X-Waka-Client-Instance", client), 401, null);
        expect(mvc, get(ROUTE), 401, null);
        // A post raised by hand in the database, without its seal, gives nothing.
        jdbc.update("UPDATE admin_staff_post SET post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, amina.person.account.toString());
        expect(mvc, put(amina, UUID.randomUUID(), two), 403, "ACTION_NOT_ALLOWED", "raised by hand");
        jdbc.update("UPDATE admin_staff_post SET post_level='MEMBRE' WHERE gate_hash=? AND account_id=?", gate, amina.person.account.toString());
        // Strict input: unknown, repeated, not a text, another field, two objects, too long, no key.
        for (String bad : List.of("{\"pieces\":[\"INCONNUE\"]}", "{\"pieces\":[\"PH01\"]}", "{\"pieces\":[\"identity\"]}", "{\"pieces\":[\"\"]}",
                "{\"pieces\":[\"IDENTITY,INSURANCE\"]}", "{\"pieces\":[\"IDENTITY' OR '1'='1\"]}", "{\"pieces\":[\"IDENTITY\",\"IDENTITY\"]}",
                "{\"pieces\":[1]}", "{\"pieces\":[null]}", "{\"pieces\":[[\"IDENTITY\"]]}", "{\"pieces\":\"IDENTITY\"}", "{\"pieces\":null}", "{}", "[]", "",
                "{\"pieces\":[],\"mayChange\":true}", "{\"pieces\":[]}{}")) {
            expect(mvc, put(paul, UUID.randomUUID(), bad), 400, null, bad);
        }
        expect(mvc, put(paul, UUID.randomUUID(), "{\"pieces\":[" + "\"IDENTITY\",".repeat(200) + "\"IDENTITY\"]}"), 413, null, "too long");
        expect(mvc, as(paul, MockMvcRequestBuilders.put(ROUTE)).contentType("application/json").content(two), 400, null, "no key");
        assertEquals(0, count("key_file_piece_setting"));
        assertEquals(0, count("key_file_piece_setting_change"));

        // The chief chooses; the same click twice is one change; the same key for another list is refused.
        UUID key = UUID.randomUUID();
        JsonNode chosen = json(expect(mvc, put(paul, key, two), 200, null));
        assertEquals("[\"INSURANCE\",\"IDENTITY\"]", chosen.get("pieces").toString(), "his order is kept");
        assertTrue(chosen.get("mayChange").asBoolean());
        assertTrue(chosen.get("updatedBy").asString().endsWith("(responsable)"), "a post, never an address");
        expect(mvc, put(paul, key, two), 200, null);
        expect(mvc, put(paul, key, "{\"pieces\":[]}"), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, count("key_file_piece_setting_change"));
        assertEquals("[\"INSURANCE\",\"IDENTITY\"]", json(expect(mvc, as(amina, get(ROUTE)), 200, null)).get("pieces").toString(), "read by all");
        // The deputy, then the founder, down to an empty list.
        expect(mvc, put(christian, UUID.randomUUID(), "{\"pieces\":[\"VEHICLE_PHOTOS\"]}"), 200, null);
        JsonNode empty = json(expect(mvc, put(founder, UUID.randomUUID(), "{\"pieces\":[]}"), 200, null));
        assertEquals(0, empty.get("pieces").size());
        assertEquals("Fondateur", empty.get("updatedBy").asString());
        // The journal: each change once, with its author.
        assertEquals(List.of(paul.person.account + ":ADMISSION:PIECES_2", christian.person.account + ":ADMISSION:PIECES_1",
                        founder.person.account + ":HABILITATIONS:PIECES_0"),
                jdbc.query("SELECT a.actor_ref,a.actor_scope,a.reason_code FROM audit_event a JOIN key_file_piece_setting_change c ON c.id=a.object_ref "
                        + "WHERE c.gate_hash=? AND a.event_type='KEY_FILE_PIECES_CHANGED' ORDER BY a.id", (rs, n) -> rs.getString(1) + ":" + rs.getString(2) + ":" + rs.getString(3), gate));
    }

    @Test void eachPersonIsToldOnlyOfTheChosenPiecesHisOwnFileStillLacks() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        Person jean = signUp("jean.abega@gmail.com"), rose = signUp("rose.ngo@gmail.com");
        assertEquals(List.of(), keyPieces.toSend(jean.account, clock.instant()), "no file at all");
        UUID taxi = file(jean, "taxi", "holder"), own = file(rose, "private", "authorized_use");
        // The starting list; K94: the video is asked after the sending, so the reminder does not name it.
        assertEquals(List.of("IDENTITY", "DRIVING_LICENCE"), keyPieces.toSend(jean.account, clock.instant()));
        // Once the founder asks for everything before the sending, everything may be named again.
        jdbc.update("INSERT INTO driver_file_step_setting (gate_hash,before_items,updated_at,updated_by) VALUES (?,?,?,?)", gate,
                String.join(",", DriverFileSteps.KNOWN), sql(clock.instant()), founder.person.account.toString());
        assertEquals(List.of("IDENTITY", "DRIVING_LICENCE", "IDENTITY_VIDEO"), keyPieces.toSend(jean.account, clock.instant()));

        // Everything chosen, the last first: each one hears only of what his situation asks for, in that order.
        String all = KeyFilePieces.KNOWN.reversed().stream().map(p -> "\"" + p + "\"").collect(java.util.stream.Collectors.joining(","));
        expect(mvc(), put(founder, UUID.randomUUID(), "{\"pieces\":[" + all + "]}"), 200, null);
        assertEquals(List.of("VEHICLE_PHOTOS", "IDENTITY_VIDEO", "PUBLIC_TRANSPORT_CARD", "TRANSPORT_LICENCE", "TECHNICAL_INSPECTION", "INSURANCE",
                "REGISTRATION_CERTIFICATE", "DRIVING_LICENCE", "IDENTITY"), keyPieces.toSend(jean.account, clock.instant()), "a taxi, its owner: no authorisation");
        assertEquals(List.of("VEHICLE_PHOTOS", "IDENTITY_VIDEO", "USE_AUTHORIZATION", "INSURANCE", "REGISTRATION_CERTIFICATE", "DRIVING_LICENCE", "IDENTITY"),
                keyPieces.toSend(rose.account, clock.instant()), "a private car that is not hers: no taxi paper");

        // Received or accepted: never named again. To correct or expired: named.
        document(jean, taxi, "IDENTITY", "received", null);
        document(jean, taxi, "DRIVING_LICENCE", "to_correct", null);
        document(jean, taxi, "INSURANCE", "accepted", "2025-01-31");
        document(jean, taxi, "REGISTRATION_CERTIFICATE", "accepted", null);
        IdentityVideoFixtures.accepted(jdbc, gate, jean.account, clock.instant());
        for (int view = 1; view <= 5; view++) photo(jean, taxi, "PH0" + view);
        assertEquals(List.of("VEHICLE_PHOTOS", "PUBLIC_TRANSPORT_CARD", "TRANSPORT_LICENCE", "TECHNICAL_INSPECTION", "INSURANCE", "DRIVING_LICENCE"),
                keyPieces.toSend(jean.account, clock.instant()), "one photo is still missing");
        UUID last = photo(jean, taxi, "PH06");
        assertFalse(keyPieces.toSend(jean.account, clock.instant()).contains("VEHICLE_PHOTOS"), "the six are there");
        photoSentBack(taxi, last, founder.person.account);
        assertTrue(keyPieces.toSend(jean.account, clock.instant()).contains("VEHICLE_PHOTOS"), "one was sent back");
        assertEquals(7, keyPieces.toSend(rose.account, clock.instant()).size(), "Jean's pieces change nothing for Rose");

        // Back to the essentials: only what is asked before, and what the team sent back.
        jdbc.update("UPDATE driver_file_step_setting SET before_items='IDENTITY,DRIVING_LICENCE' WHERE gate_hash=?", gate);
        assertEquals(List.of("VEHICLE_PHOTOS", "DRIVING_LICENCE"), keyPieces.toSend(jean.account, clock.instant()), "a photo and a licence sent back");
        assertEquals(List.of("DRIVING_LICENCE", "IDENTITY"), keyPieces.toSend(rose.account, clock.instant()));

        // Once sent, nothing; an empty list names nothing.
        applications.submit(jean.token, client, taxi, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertEquals(List.of(), keyPieces.toSend(jean.account, clock.instant()));
        expect(mvc(), put(founder, UUID.randomUUID(), "{\"pieces\":[]}"), 200, null);
        assertEquals(List.of(), keyPieces.toSend(rose.account, clock.instant()));
        // What a file needs did not move: Rose's file still asks for the same papers.
        assertEquals(5, applications.requirements(rose.token, client, own).size());
    }

    private MockHttpServletRequestBuilder put(Staff who, UUID key, String body) {
        return as(who, MockMvcRequestBuilders.put(ROUTE)).header("Idempotency-Key", key.toString()).contentType("application/json").content(body);
    }
    private UUID file(Person person, String category, String usage) {
        UUID id = applications.create(person.token, client, UUID.randomUUID(), category).applicationId();
        applications.updateVehicle(person.token, client, id, UUID.randomUUID(), 1, car(usage));
        return id;
    }
    private static VehicleFields car(String usage) { return new VehicleFields("Toyota", "Corolla", 2015, "Jaune", "CE 3187 TX", 5, 4, usage); }
    private void document(Person person, UUID file, String type, String state, String until) {
        String key = DocumentCatalog.byCode(type).scope() == DocumentCatalog.Scope.PERSON ? PersistentDriverApplicationService.PERSON_KEY
                : applications.vehicleKeyOf(person.account, applications.read(person.token, client, file).vehicleFields());
        jdbc.update("INSERT INTO driver_document (gate_hash,id,account_id,document_type,vehicle_key,current_marker,review_state,valid_until,byte_size,key_id,request_mac,payload_mac,created_at,reviewed_at) "
                + "VALUES (?,?,?,?,?,1,?,?,5000,'cle-locale',?,?,?,?)", gate, UUID.randomUUID().toString(), person.account.toString(), type, key, state, until,
                mac(), mac(), sql(clock.instant()), "received".equals(state) ? null : sql(clock.instant()));
    }
    private UUID photo(Person person, UUID file, String view) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO vehicle_photo (gate_hash,id,account_id,application_id,photo_view,current_marker,content_type,byte_size,width,height,key_id,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,?,1,'image/jpeg',5000,800,600,'cle-locale',?,?,?)", gate, id.toString(), person.account.toString(), file.toString(), view, mac(), mac(), sql(clock.instant()));
        return id;
    }
    private void photoSentBack(UUID file, UUID photo, UUID agent) {
        String decision = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO admission_decision (gate_hash,id,application_id,examined_version,agent_account_id,admin_function,action,reason_code,key_id,request_mac,payload_mac,decided_at) "
                + "VALUES (?,?,?,2,?,'ADMISSION','request_correction','PHOTO_UNUSABLE','cle-locale',?,?,?)", gate, decision, file.toString(), agent.toString(), mac(), mac(), sql(clock.instant()));
        jdbc.update("INSERT INTO admission_photo_review (gate_hash,decision_id,photo_view,file_id,result,reason_code) VALUES (?,?,'PH06',?,'to_correct','PHOTO_UNUSABLE')",
                gate, decision, photo.toString());
    }
    private MockMvc mvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("keyPieces", keyPieces);
        return MockMvcBuilders.standaloneSetup(new KeyFilePiecesController(beans.getBeanProvider(KeyFilePieces.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private int count(String table) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate);
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private UUID person(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { return grant.accountId(); }
    }
    private Person signIn(String email) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD, client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private MockHttpServletRequestBuilder as(Staff who, MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code) throws Exception {
        return expect(mvc, request, status, code, null);
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, JSON.readTree(body(result)).get("code").asString(), why);
        return result;
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static String mac() {
        byte[] bytes = new byte[32];
        new SecureRandom().nextBytes(bytes);
        return HexFormat.of().formatHex(bytes);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Enrolls the second factor, confirms it, then opens an administrative session, as the administration app does. */
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return new Staff(person, secret, grant.token()); }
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
        synchronized Message last() { return sent.getLast(); }
        synchronized char[] code() {
            var matcher = CODE.matcher(last().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
