package com.waka.identity.admin;

import com.waka.identity.api.AdminMediaController;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.files.MediaException;
import com.waka.identity.files.MediaLibrary;
import com.waka.identity.files.MediaSamples;
import com.waka.identity.files.MediaSanitizer;
import com.waka.identity.files.PrivateFileStore;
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
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.AbstractMockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockMultipartHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.multipart;

/**
 * E6 on real MySQL (opt-in), through the HTTP routes: the media library of the marketing, advertising, design and graphic
 * posts. Security points 1, 2, 5, 7, 12 and 14: the function on each route, no access by identifier, refused files, the
 * limits checked under the lock, metadata removed, the download headers, encrypted storage and the audit journal.
 * Random keys give each run its own namespace; e-mails are captured in memory; synthetic people and files only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class MediaLibraryMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com", CARINE = "carine.fouda@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/media", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Set<String> ITEM = Set.of("id", "name", "contentType", "sizeBytes", "width", "height", "uploadedBy", "uploadedAt", "mine");
    private static final JsonMapper JSON = new JsonMapper();
    @TempDir Path storage;
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AdminTeam team;
    private PrivateFileStore store;
    private byte[] adminEnc, adminMac, fileEnc, fileMac;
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
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32]; fileEnc = new byte[32]; fileMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac, fileEnc, fileMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            store = new PrivateFileStore(storage, fileEnc, fileMac, "cle-1", random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM media_item WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("media_item", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac, fileEnc, fileMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /** Points 1 and 8: only MEDIA opens the library; a refused call is never decoded nor written. */
    @Test void onlyTheHoldersOfMediaReachTheLibraryAndARefusalWritesNothing() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, CHEF);
        Staff paul = staff(signUp(PAUL)), bruno = staff(signUp(BRUNO));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));
        String file = id(expect(mvc, upload(paul, UUID.randomUUID(), "Affiche lancement", "affiche.png", "image/png", MediaSamples.png(40, 30, 1)), 201, null));
        assertEquals(1, stored());

        // The chief of marketing holds STATISTICS, PROMOTIONS and TEAM, never MEDIA: 403 on each route.
        expect(mvc, as(bruno, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, upload(bruno, UUID.randomUUID(), "Affiche marketing", "affiche.png", "image/png", MediaSamples.png(40, 30, 2)), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, as(bruno, get(ROUTE + "/" + file + "/content")), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, as(bruno, get(ROUTE + "/" + UUID.randomUUID() + "/content")), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, as(bruno, delete(ROUTE + "/" + file)), 403, "ACTION_NOT_ALLOWED");
        assertEquals(1, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND deleted_at IS NULL", gate));
        assertEquals(1, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=?", gate), "nothing inserted for the refused upload");
        assertEquals(1, stored(), "nothing written for the refused upload");

        // Without the administrative session, with another device, or without the key: refused before the library.
        expect(mvc, get(ROUTE).header("Authorization", "Bearer " + new String(paul.person.token)).header("X-Waka-Client-Instance", client), 401, null);
        expect(mvc, get(ROUTE).header("Authorization", "Bearer " + new String(paul.person.token))
                .header("X-Waka-Client-Instance", UUID.randomUUID().toString()).header(ADMIN_HEADER, new String(paul.adminToken)), 401, null);
        expect(mvc, upload(paul, null, "Affiche lancement", "affiche.png", "image/png", MediaSamples.png(40, 30, 3)), 400, null);
        assertEquals(1, stored());

        // Removed from the team: the library closes at once, the file stays for the others.
        team.remove(founder.person.token, client, founder.adminToken, paul.person.account);
        expect(mvc, as(paul, get(ROUTE)), 401, null);
        assertEquals(1, json(expect(mvc, as(founder, get(ROUTE)), 200, null)).size());
    }

    /** Points 12 and 14: re-encoded without metadata, stored encrypted, served as a download; a repeated key is one file. */
    @Test void aFileIsCleanedThenListedDownloadedAndRepeatedOnlyOnce() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff paul = staff(signUp(PAUL)), christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));

        UUID key = UUID.randomUUID();
        byte[] png = MediaSamples.pngWithText("Comment", "Kribi, plage du Lobe");
        JsonNode poster = json(expect(mvc, upload(paul, key, "  Affiche été : Douala ", "affiche.png", "image/png", png), 201, null));
        assertEquals(ITEM, Set.copyOf(poster.propertyNames()));
        assertEquals("Affiche été : Douala", poster.get("name").asString(), "trimmed, kept otherwise");
        assertEquals("image/png", poster.get("contentType").asString());
        assertEquals(48, poster.get("width").asInt()); assertEquals(32, poster.get("height").asInt());
        assertEquals("Publicité", poster.get("uploadedBy").asString(), "the post, as the Team page names it");
        assertTrue(poster.get("mine").asBoolean());
        assertEquals(clock.instant(), Instant.parse(poster.get("uploadedAt").asString()));
        assertTrue(poster.get("uploadedAt").asString().endsWith("Z"));

        // The same key, name and bytes: the same file (200); another name or other bytes under that key: 409.
        assertEquals(poster, json(expect(mvc, upload(paul, key, "Affiche été : Douala", "copie.png", "image/png", png), 200, null)));
        expect(mvc, upload(paul, key, "Affiche été", "affiche.png", "image/png", png), 409, "IDEMPOTENCY_KEY_REUSED");
        expect(mvc, upload(paul, key, "Affiche été : Douala", "affiche.png", "image/png", MediaSamples.png(48, 32, 9)), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=?", gate));
        clock.advance(1);
        JsonNode copy = json(expect(mvc, upload(christian, key, "Affiche été : Douala", "affiche.png", "image/png", png), 201, null));
        assertNotEquals(poster.get("id"), copy.get("id"), "a key belongs to one agent");

        clock.advance(1);
        byte[] pdf = MediaSamples.pdf();
        JsonNode plan = json(expect(mvc, upload(founder, UUID.randomUUID(), "Plan média", "plan.pdf", "application/pdf", pdf), 201, null));
        assertTrue(plan.get("width").isNull()); assertTrue(plan.get("height").isNull());
        assertEquals(pdf.length, plan.get("sizeBytes").asInt());
        assertEquals("Fondateur", plan.get("uploadedBy").asString());

        clock.advance(1);
        byte[] phone = MediaSamples.jpegWithExifGps(320, 200);
        JsonNode photo = json(expect(mvc, upload(christian, UUID.randomUUID(), "Photo Kribi", "IMG_0042.JPG", "image/jpeg", phone), 201, null));

        // Shared and newest first: each agent sees every file, "mine" only on their own.
        JsonNode listed = json(expect(mvc, as(christian, get(ROUTE)), 200, null));
        assertEquals(List.of(photo.get("id"), plan.get("id"), copy.get("id"), poster.get("id")), List.of(listed.get(0).get("id"),
                listed.get(1).get("id"), listed.get(2).get("id"), listed.get(3).get("id")));
        assertEquals(List.of(true, false, true, false), List.of(listed.get(0).get("mine").asBoolean(), listed.get(1).get("mine").asBoolean(),
                listed.get(2).get("mine").asBoolean(), listed.get(3).get("mine").asBoolean()));
        for (JsonNode item : listed) assertEquals(ITEM, Set.copyOf(item.propertyNames()));
        assertEquals("Graphisme", listed.get(0).get("uploadedBy").asString());

        // The phone photo is served without its position and camera.
        MvcResult download = expect(mvc, as(paul, get(ROUTE + "/" + photo.get("id").asString() + "/content")), 200, null);
        assertDownloadHeaders(download, "image/jpeg", "Photo Kribi.jpg");
        byte[] served = download.getResponse().getContentAsByteArray();
        assertEquals(photo.get("sizeBytes").asInt(), served.length);
        assertTrue(MediaSamples.contains(phone, "Exif") && MediaSamples.contains(phone, "Tecno"));
        assertFalse(MediaSamples.contains(served, "Exif"), "no EXIF segment");
        assertFalse(MediaSamples.contains(served, "Tecno"), "no camera");
        assertTrue(MediaSamples.jpegHeaderMarkers(served).stream().noneMatch(marker -> marker >= 0xE1 && marker <= 0xEF));
        assertEquals(320, ImageIO.read(new ByteArrayInputStream(served)).getWidth());

        MvcResult image = expect(mvc, as(christian, get(ROUTE + "/" + poster.get("id").asString() + "/content")), 200, null);
        assertDownloadHeaders(image, "image/png", "Affiche ete Douala.png");
        byte[] clean = image.getResponse().getContentAsByteArray();
        assertFalse(MediaSamples.contains(clean, "Kribi"), "no text chunk");
        assertTrue(ImageIO.read(new ByteArrayInputStream(clean)).getColorModel().hasAlpha(), "transparency kept");

        MvcResult document = expect(mvc, as(paul, get(ROUTE + "/" + plan.get("id").asString() + "/content")), 200, null);
        assertDownloadHeaders(document, "application/pdf", "Plan media.pdf");
        assertArrayEquals(pdf, document.getResponse().getContentAsByteArray(), "a PDF is kept as it is");

        // Encrypted at rest: no file of the private storage shows a PNG, JPEG or PDF signature.
        assertEquals(4, stored());
        try (var files = Files.list(storage)) {
            for (Path stored : files.toList()) {
                byte[] raw = Files.readAllBytes(stored);
                for (String mark : List.of("IHDR", "JFIF", "%PDF-", "Kribi")) assertFalse(MediaSamples.contains(raw, mark), mark);
            }
        }
        assertEquals(List.of("APPLIED"), jdbc.queryForList("SELECT DISTINCT outcome FROM audit_event WHERE event_type='MEDIA_UPLOADED' AND object_ref IN (?,?,?,?)",
                String.class, poster.get("id").asString(), copy.get("id").asString(), plan.get("id").asString(), photo.get("id").asString()));
    }

    /** Review M2: who sent a file is shown by post only, never by address nor by a part of an identifier. */
    @Test void theUploaderIsShownByPostNeverByAddress() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.DESIGNER, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CARINE, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), carine = staff(signUp(CARINE)), christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));

        MvcResult sent = expect(mvc, upload(paul, UUID.randomUUID(), "Affiche lancement", "affiche.png", "image/png", MediaSamples.png(40, 30, 1)), 201, null);
        assertEquals("Publicité (responsable)", json(sent).get("uploadedBy").asString());
        assertFalse(body(sent).contains("@"));
        String poster = id(sent);
        clock.advance(1);
        String deputy = id(expect(mvc, upload(carine, UUID.randomUUID(), "Charte", "charte.pdf", "application/pdf", MediaSamples.pdf()), 201, null));
        clock.advance(1);
        String plan = id(expect(mvc, upload(founder, UUID.randomUUID(), "Plan média", "plan.pdf", "application/pdf", MediaSamples.pdf()), 201, null));
        clock.advance(1);
        String drawing = id(expect(mvc, upload(christian, UUID.randomUUID(), "Croquis", "croquis.png", "image/png", MediaSamples.png(32, 24, 2)), 201, null));
        clock.advance(1);
        String own = id(expect(mvc, upload(amina, UUID.randomUUID(), "Maquette", "maquette.png", "image/png", MediaSamples.png(32, 24, 3)), 201, null));
        // Removed from the team: the file stays, its sender is a former member.
        team.remove(founder.person.token, client, founder.adminToken, christian.person.account);

        // A designer lists the library: the chief of advertising is shown by post, and no address appears anywhere.
        String body = body(expect(mvc, as(amina, get(ROUTE)), 200, null));
        assertFalse(body.contains("@"), "no address: " + body);
        for (Staff someone : List.of(founder, paul, amina, carine, christian)) {
            assertFalse(body.contains(someone.person.account.toString().substring(0, 8)), "no part of an account identifier");
        }
        Map<String, String> shown = new TreeMap<>();
        for (JsonNode item : JSON.readTree(body)) shown.put(item.get("id").asString(), item.get("uploadedBy").asString());
        assertEquals(Map.of(poster, "Publicité (responsable)", deputy, "Suppléant", plan, "Fondateur", drawing, "Ancien membre", own, "Design"), shown);
        assertFalse(body(expect(mvc, as(paul, get(ROUTE)), 200, null)).contains("@"), "nor for the person who sent the file");
    }

    /** Review L2: bytes gone from the storage (a deletion that went through meanwhile, for instance) are 404, not 503. */
    @Test void bytesMissingFromTheStorageAreNotFound() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));
        String kept = id(expect(mvc, upload(christian, UUID.randomUUID(), "Bannière", "banniere.png", "image/png", MediaSamples.png(32, 24, 1)), 201, null));
        String gone = id(expect(mvc, upload(christian, UUID.randomUUID(), "Croquis", "croquis.png", "image/png", MediaSamples.png(32, 24, 2)), 201, null));
        assertEquals(2, stored());
        Files.delete(storage.resolve(gone));

        expect(mvc, as(founder, get(ROUTE + "/" + gone + "/content")), 404, "RESOURCE_NOT_FOUND");
        expect(mvc, as(christian, get(ROUTE + "/" + gone + "/content")), 404, "RESOURCE_NOT_FOUND");
        expect(mvc, as(christian, get(ROUTE + "/" + kept + "/content")), 200, null);
    }

    /** Point 2: no access by identifier; deleting is for the uploader, a chief holding MEDIA, the deputy and the super administrator. */
    @Test void deletingIsForTheUploaderAChiefTheDeputyAndTheSuperAdministratorOnly() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.DESIGNER, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CARINE, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN)), carine = staff(signUp(CARINE));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));
        UUID ownKey = UUID.randomUUID();
        String first = id(expect(mvc, upload(paul, UUID.randomUUID(), "Affiche lancement", "affiche.pdf", "application/pdf", MediaSamples.pdf()), 201, null));
        String second = id(expect(mvc, upload(paul, UUID.randomUUID(), "Affiche Yaoundé", "affiche.png", "image/png", MediaSamples.png(32, 24, 1)), 201, null));
        String third = id(expect(mvc, upload(paul, ownKey, "Affiche Garoua", "affiche.pdf", "application/pdf", MediaSamples.pdf()), 201, null));
        String drawing = id(expect(mvc, upload(christian, UUID.randomUUID(), "Croquis logo", "croquis.png", "image/png", MediaSamples.png(32, 24, 2)), 201, null));
        String kept = id(expect(mvc, upload(christian, UUID.randomUUID(), "Bannière", "banniere.png", "image/png", MediaSamples.png(32, 24, 3)), 201, null));
        assertEquals(5, stored());

        // Unknown or malformed identifiers.
        expect(mvc, as(christian, get(ROUTE + "/" + UUID.randomUUID() + "/content")), 404, "RESOURCE_NOT_FOUND");
        expect(mvc, as(christian, delete(ROUTE + "/" + UUID.randomUUID())), 404, "RESOURCE_NOT_FOUND");
        expect(mvc, as(christian, delete(ROUTE + "/not-a-media-id")), 400, null);
        expect(mvc, as(christian, get(ROUTE + "/not-a-media-id/content")), 400, null);

        // Members read every file but delete only their own.
        expect(mvc, as(christian, delete(ROUTE + "/" + first)), 403, "POST_NOT_ALLOWED");
        expect(mvc, as(paul, delete(ROUTE + "/" + drawing)), 403, "POST_NOT_ALLOWED");
        expect(mvc, as(christian, get(ROUTE + "/" + first + "/content")), 200, null);
        assertEquals(0, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND deleted_at IS NOT NULL", gate));
        assertEquals(5, stored());

        // The chief of design, the deputy, the super administrator and the uploader.
        MvcResult gone = expect(mvc, as(amina, delete(ROUTE + "/" + first)), 204, null);
        assertEquals("no-store", gone.getResponse().getHeader("Cache-Control"));
        expect(mvc, as(carine, delete(ROUTE + "/" + second)), 204, null);
        expect(mvc, as(founder, delete(ROUTE + "/" + drawing)), 204, null);
        expect(mvc, as(paul, delete(ROUTE + "/" + third)), 204, null);
        for (String deleted : List.of(first, second, third, drawing)) {
            expect(mvc, as(founder, get(ROUTE + "/" + deleted + "/content")), 404, "RESOURCE_NOT_FOUND");
            expect(mvc, as(founder, delete(ROUTE + "/" + deleted)), 404, "RESOURCE_NOT_FOUND");
        }
        assertEquals(1, stored(), "the bytes left the private storage after the commit");
        JsonNode listed = json(expect(mvc, as(paul, get(ROUTE)), 200, null));
        assertEquals(1, listed.size()); assertEquals(kept, listed.get(0).get("id").asString());
        // The key of a deleted file brings nothing back, and stays bound to its first content.
        expect(mvc, upload(paul, ownKey, "Affiche Garoua", "affiche.pdf", "application/pdf", MediaSamples.pdf()), 404, "RESOURCE_NOT_FOUND");
        expect(mvc, upload(paul, ownKey, "Autre affiche", "affiche.pdf", "application/pdf", MediaSamples.pdf()), 409, "IDEMPOTENCY_KEY_REUSED");

        // The journal: each upload and each deletion, with its basis, opaque references only.
        Map<String, String> uploads = new TreeMap<>(), deletions = new TreeMap<>();
        List<String> ids = List.of(first, second, third, drawing, kept);
        jdbc.query("SELECT event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref FROM audit_event "
                + "WHERE object_type='media_item' AND object_ref IN (?,?,?,?,?)", rs -> {
            String row = String.join("|", rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5),
                    rs.getString(6), rs.getString(7), rs.getString(8));
            for (String name : List.of("Affiche", "Croquis", "Banni", "Yaound")) assertFalse(row.contains(name), "no file name in the journal");
            assertEquals("MEDIA", rs.getString(3)); assertEquals("APPLIED", rs.getString(7));
            assertEquals(1, count("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND id=? AND account_id=?", gate, rs.getString(8),
                    rs.getString(2)), "correlated with the administrative session of the actor");
            (rs.getString(1).equals("MEDIA_UPLOADED") ? uploads : deletions).put(rs.getString(5), rs.getString(6) + " " + rs.getString(2));
        }, ids.toArray());
        assertEquals(Map.of(first, "PDF " + paul.person.account, second, "PNG " + paul.person.account, third, "PDF " + paul.person.account,
                drawing, "PNG " + christian.person.account, kept, "PNG " + christian.person.account), uploads);
        assertEquals(Map.of(first, "CHIEF " + amina.person.account, second, "DEPUTY " + carine.person.account,
                drawing, "SUPER_ADMIN " + founder.person.account, third, "UPLOADER " + paul.person.account), deletions);
        assertEquals(4, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND deleted_at IS NOT NULL AND deleted_by IS NOT NULL", gate));
    }

    /** Points 5 and 12: disguised, foreign, oversized or badly named files are refused and leave nothing behind. */
    @Test void disguisedOversizedAndBadlyNamedFilesAreRefusedAndLeaveNothingBehind() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc(library(MediaLibrary.Limits.standard()));
        Object[][] refused = {
                { "affiche.svg", "image/svg+xml", MediaSamples.svg(), "SVG" },
                { "affiche.png", "image/png", MediaSamples.html(), "HTML renamed .png" },
                { "plan.pdf", "image/jpeg", MediaSamples.pdf(), "PDF declared as an image" },
                { "plan.png", "application/octet-stream", MediaSamples.pdf(), "PDF named as an image" },
                { "anime.gif", "image/gif", MediaSamples.gif(16, 16), "GIF" },
                { "anime.png", "image/png", MediaSamples.gif(16, 16), "GIF renamed .png" },
                { "affiche.webp", "image/webp", MediaSamples.webp(), "WebP" },
                { "affiche.png", "image/png", MediaSamples.pngWithPageAfterEnd(), "polyglot: a web page after the PNG" },
                { "plan.pdf", "application/pdf", MediaSamples.pdfWithPage(), "polyglot: a PDF that is a web page" },
                { "photo.jpg", "image/jpeg", MediaSamples.concat(MediaSamples.jpeg(16, 16), MediaSamples.html()), "polyglot: a web page after the JPEG" },
                { "affiche.png", "image/png", MediaSamples.pngWithText("Comment", "<script>alert(1)</script>"), "script in a PNG text chunk" },
                { "anime.png", "image/png", MediaSamples.animatedPng(), "animated PNG" },
                { "vide.png", "image/png", new byte[0], "empty" },
        };
        for (Object[] file : refused) {
            expect(mvc, upload(christian, UUID.randomUUID(), "Affiche lancement", (String) file[0], (String) file[1], (byte[]) file[2]),
                    415, "UNSUPPORTED_MEDIA", (String) file[3]);
        }
        expect(mvc, upload(christian, UUID.randomUUID(), "Affiche géante", "geante.png", "image/png", MediaSamples.pngHeader(5001, 5000, 8, 6)),
                422, "IMAGE_TOO_BIG");
        expect(mvc, upload(christian, UUID.randomUUID(), "Affiche géante", "geante.png", "image/png", MediaSamples.png(8001, 1, 0)), 422, "IMAGE_TOO_BIG");

        // The name: 1 to 80 characters, no hidden character.
        for (String name : new String[] { "", "   ", "x".repeat(81), "gpj" + (char) 0x202E + ".exe", "Affiche" + (char) 0x2066 + "x",
                "Affiche\nlancement", "Affiche" + (char) 0x200F }) {
            expect(mvc, upload(christian, UUID.randomUUID(), name, "affiche.png", "image/png", MediaSamples.png(16, 16, 1)), 400, null,
                    "name of " + name.length() + " characters");
        }
        // Exactly the parts file and name, once each, and nothing in the address.
        var png = new MockMultipartFile("file", "affiche.png", "image/png", MediaSamples.png(16, 16, 2));
        var other = new MockMultipartFile("file", "autre.png", "image/png", MediaSamples.png(16, 16, 3));
        expect(mvc, keyed(as(christian, multipart(ROUTE).file(png))), 400, null, "no name");
        expect(mvc, keyed(as(christian, multipart(ROUTE).file(png).file(other).param("name", "Affiche"))), 400, null, "two files");
        expect(mvc, keyed(as(christian, multipart(ROUTE).file(png).param("name", "Affiche", "Copie"))), 400, null, "two names");
        expect(mvc, keyed(as(christian, multipart(ROUTE).file(png).param("name", "Affiche").param("uploadedBy", "Fondateur"))), 400, null, "another field");
        expect(mvc, keyed(as(christian, multipart(ROUTE).param("name", "Affiche"))), 400, null, "no file");
        expect(mvc, keyed(as(christian, multipart(ROUTE + "?owner=fondateur").file(png).param("name", "Affiche"))), 400, null, "a query");
        assertEquals(0, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=?", gate));
        assertEquals(0, stored(), "no refused file was written");

        // Exactly 10 MiB is accepted; one byte more is 413, counted on the bytes read.
        JsonNode full = json(expect(mvc, upload(christian, UUID.randomUUID(), "Plan media complet", "plan.pdf", "application/pdf",
                MediaSamples.pdfOfSize(MediaSanitizer.MAX_BYTES)), 201, null));
        assertEquals(MediaSanitizer.MAX_BYTES, full.get("sizeBytes").asInt());
        expect(mvc, upload(christian, UUID.randomUUID(), "Plan media trop long", "plan.pdf", "application/pdf",
                MediaSamples.pdfOfSize(MediaSanitizer.MAX_BYTES + 1)), 413, "MEDIA_TOO_LARGE");
        assertEquals(1, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=?", gate));
        assertEquals(1, stored());
    }

    /** Point 7: 50 uploads per agent and per Douala day, deletions included; then the next day in Douala. */
    @Test void fiftyUploadsADayPerAgentInDoualaTimeThenTheNextDay() throws Exception {
        clock.set(Instant.parse("2026-12-04T22:35:00Z"));
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff paul = staff(signUp(PAUL)), christian = staff(signUp(CHRISTIAN));
        MediaLibrary media = library(MediaLibrary.Limits.standard());
        MockMvc mvc = mvc(media);
        byte[] pdf = MediaSamples.pdf();

        clock.set(Instant.parse("2026-12-04T22:40:00Z"));
        UUID first = null;
        for (int i = 1; i <= 50; i++) {
            MediaLibrary.Upload upload = media.upload(paul.person.token, client, paul.adminToken, UUID.randomUUID(), "Visuel " + i, pdf,
                    "application/pdf", "visuel.pdf");
            assertTrue(upload.created());
            if (first == null) first = upload.item().id();
        }
        clock.set(Instant.parse("2026-12-04T22:50:00Z"));
        MvcResult refused = expect(mvc, upload(paul, UUID.randomUUID(), "Visuel 51", "visuel.pdf", "application/pdf", pdf), 429, "TOO_MANY_REQUESTS");
        assertEquals("600", refused.getResponse().getHeader("Retry-After"), "until midnight in Douala, 23:00 UTC");
        expect(mvc, as(paul, delete(ROUTE + "/" + first)), 204, null);
        expect(mvc, upload(paul, UUID.randomUUID(), "Visuel 51", "visuel.pdf", "application/pdf", pdf), 429, "TOO_MANY_REQUESTS",
                "a deletion gives no upload back");
        expect(mvc, upload(christian, UUID.randomUUID(), "Visuel Christian", "visuel.pdf", "application/pdf", pdf), 201, null);
        assertEquals(50, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND uploaded_by=?", gate, paul.person.account.toString()));
        assertEquals(50, stored(), "49 of Paul and 1 of Christian; refused uploads wrote nothing");

        clock.set(Instant.parse("2026-12-04T23:00:00Z"));
        expect(mvc, upload(paul, UUID.randomUUID(), "Visuel du lendemain", "visuel.pdf", "application/pdf", pdf), 201, null);
    }

    /** Point 7: the total of the library, lowered through its configuration; a deletion makes room again. */
    @Test void theLibraryStopsAtItsTotalSizeAndADeletionMakesRoomAgain() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff christian = staff(signUp(CHRISTIAN));
        byte[] pdf = MediaSamples.pdfOfSize(4_000);
        MockMvc mvc = mvc(library(new MediaLibrary.Limits(50, 2L * pdf.length + 100)));
        String first = id(expect(mvc, upload(christian, UUID.randomUUID(), "Plan 1", "plan.pdf", "application/pdf", pdf), 201, null));
        expect(mvc, upload(founder, UUID.randomUUID(), "Plan 2", "plan.pdf", "application/pdf", pdf), 201, null);
        expect(mvc, upload(christian, UUID.randomUUID(), "Plan 3", "plan.pdf", "application/pdf", pdf), 507, "MEDIA_LIBRARY_FULL");
        expect(mvc, upload(christian, UUID.randomUUID(), "Note", "note.pdf", "application/pdf", MediaSamples.pdfOfSize(100)), 201, null,
                "what still fits passes");
        expect(mvc, upload(christian, UUID.randomUUID(), "Note 2", "note.pdf", "application/pdf", MediaSamples.pdfOfSize(20)), 507,
                "MEDIA_LIBRARY_FULL", "full to the byte");
        assertEquals(3, stored());
        expect(mvc, as(founder, delete(ROUTE + "/" + first)), 204, null);
        expect(mvc, upload(christian, UUID.randomUUID(), "Plan 3", "plan.pdf", "application/pdf", pdf), 201, null);
        assertEquals(2L * pdf.length + 100, count("SELECT COALESCE(SUM(size_bytes),0) FROM media_item WHERE gate_hash=? AND deleted_at IS NULL", gate));
        assertEquals(3, stored());
    }

    /**
     * Second review of E6 (L2, 6 December 2026): a file whose row was never written (a crash between the two) stayed
     * for ever. The library keeps its files in its own folder, and the hourly sweep removes there the files no live row
     * names and the interrupted writes once an hour old, and at once the bytes of a deleted row. A live file stays,
     * however old; the folder above, where the drivers' documents are, is never touched.
     */
    @Test void theHourlySweepRemovesOnlyTheLibrarysAbandonedFilesAndNeverADriversFile() throws Exception {
        Path folder = Files.createDirectories(MediaLibrary.folder(storage));
        MediaLibrary media = new MediaLibrary(sessions, admin, team, jdbc,
                new PrivateFileStore(folder, fileEnc, fileMac, "cle-medias", new SecureRandom()), MediaLibrary.Limits.standard());
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc(media);
        String live = id(expect(mvc, upload(christian, UUID.randomUUID(), "Bannière", "banniere.png", "image/png", MediaSamples.png(32, 24, 1)), 201, null));
        String removed = id(expect(mvc, upload(christian, UUID.randomUUID(), "Croquis", "croquis.png", "image/png", MediaSamples.png(32, 24, 2)), 201, null));
        // The row was marked deleted but its bytes stayed (their removal after the commit failed).
        jdbc.update("UPDATE media_item SET deleted_at=?,deleted_by=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), christian.person.account.toString(), gate, removed);
        Instant now = Instant.now(), old = now.minus(MediaLibrary.SWEEP_AGE).minusSeconds(60);
        Path orphan = file(folder, UUID.randomUUID().toString(), old), recent = file(folder, UUID.randomUUID().toString(), now.minusSeconds(60));
        Path interrupted = file(folder, UUID.randomUUID() + ".tmp", old), writing = file(folder, UUID.randomUUID() + ".tmp", now);
        Files.setLastModifiedTime(folder.resolve(live), FileTime.from(old));
        Path inner = Files.createDirectory(folder.resolve(UUID.randomUUID().toString()));
        Files.setLastModifiedTime(inner, FileTime.from(old));
        // A driver's document in the folder above: no media row names it, it is old, and it must stay.
        Path document = file(storage, UUID.randomUUID().toString(), old);

        assertEquals(new MediaLibrary.Sweep(1, 1, 1, 0), media.sweep(now));
        assertFalse(Files.exists(orphan), "a file no row names, an hour old");
        assertFalse(Files.exists(interrupted), "an interrupted write, an hour old");
        assertFalse(Files.exists(folder.resolve(removed)), "the bytes of a deleted row, at once");
        assertTrue(Files.exists(recent), "a file younger than an hour may still get its row");
        assertTrue(Files.exists(writing));
        assertTrue(Files.exists(folder.resolve(live)), "a live file, however old");
        assertTrue(Files.isDirectory(inner), "a folder is never touched");
        assertTrue(Files.exists(document), "the folder above is never listed");
        expect(mvc, as(christian, get(ROUTE + "/" + live + "/content")), 200, null);
        assertEquals(new MediaLibrary.Sweep(0, 0, 0, 0), media.sweep(now), "nothing more to remove");
        assertEquals(new MediaLibrary.Sweep(1, 1, 0, 0), media.sweep(now.plus(MediaLibrary.SWEEP_AGE).plusSeconds(1)), "an hour later, the young ones");
        assertTrue(Files.exists(folder.resolve(live)));
        assertTrue(Files.exists(document));
    }

    /** Point 7: uploads lined up behind the conversion pass their early check together, yet the insert keeps both limits. */
    @Test void parallelUploadsNeverPassEitherLimit() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        Staff paul = staff(signUp(PAUL));
        byte[] png = MediaSamples.png(64, 48, 5);
        int size = MediaSanitizer.sanitize(png, null, null).bytes().length;

        assertEquals(Map.of("CREATED", 3, "TOO_MANY_REQUESTS", 3), race(library(new MediaLibrary.Limits(3, 1L << 40)), paul, png, 6));
        long stored = count("SELECT COALESCE(SUM(size_bytes),0) FROM media_item WHERE gate_hash=? AND deleted_at IS NULL", gate);
        assertEquals(3L * size, stored);
        assertEquals(Map.of("CREATED", 2, "MEDIA_LIBRARY_FULL", 3),
                race(library(new MediaLibrary.Limits(50, stored + 2L * size + size / 2)), paul, png, 5));
        assertEquals(5, count("SELECT COUNT(*) FROM media_item WHERE gate_hash=?", gate));
        assertEquals(5, stored(), "the refused uploads left no file");
    }

    // ---- Helpers ----

    /** Holds the conversion permit until {@code count} uploads wait for it (each past its early check), then lets them go. */
    private Map<String, Integer> race(MediaLibrary media, Staff who, byte[] png, int count) throws Exception {
        Semaphore conversions = MediaSamples.conversions();
        assertTrue(conversions.tryAcquire(5, TimeUnit.SECONDS));
        var outcomes = new ConcurrentHashMap<String, Integer>();
        List<Thread> threads = new ArrayList<>();
        try {
            for (int i = 0; i < count; i++) {
                String name = "Affiche " + (i + 1);
                Thread thread = new Thread(() -> {
                    String outcome;
                    try {
                        outcome = media.upload(who.person.token, client, who.adminToken, UUID.randomUUID(), name, png, "image/png", "affiche.png")
                                .created() ? "CREATED" : "REPLAYED";
                    } catch (MediaException refused) { outcome = refused.code().name(); }
                    catch (RuntimeException other) { outcome = other.getClass().getSimpleName(); }
                    outcomes.merge(outcome, 1, Integer::sum);
                });
                thread.start();
                threads.add(thread);
            }
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(8);
            while (conversions.getQueueLength() < count && System.nanoTime() < deadline) Thread.sleep(10);
            assertEquals(count, conversions.getQueueLength(), "every upload passed its early check and waits for the conversion");
        } finally { conversions.release(); }
        for (Thread thread : threads) thread.join(30_000);
        return new TreeMap<>(outcomes);
    }

    private MediaLibrary library(MediaLibrary.Limits limits) { return new MediaLibrary(sessions, admin, team, jdbc, store, limits); }
    private static MockMvc mvc(MediaLibrary media) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("media", media);
        return MockMvcBuilders.standaloneSetup(new AdminMediaController(beans.getBeanProvider(MediaLibrary.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private static MockMultipartHttpServletRequestBuilder keyed(MockMultipartHttpServletRequestBuilder builder) {
        return builder.header("Idempotency-Key", UUID.randomUUID().toString());
    }
    private MockMultipartHttpServletRequestBuilder upload(Staff who, UUID key, String name, String fileName, String type, byte[] bytes) {
        MockMultipartHttpServletRequestBuilder builder = multipart(ROUTE).file(new MockMultipartFile("file", fileName, type, bytes)).param("name", name);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code) throws Exception {
        return expect(mvc, request, status, code, null);
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, json(result).get("code").asString(), why);
        if (status >= 400) assertTrue(result.getResponse().getContentType().startsWith("application/problem+json"), why);
        return result;
    }
    private static void assertDownloadHeaders(MvcResult result, String type, String fileName) {
        var response = result.getResponse();
        assertEquals(type, response.getContentType());
        assertEquals("attachment; filename=\"" + fileName + "\"", response.getHeader("Content-Disposition"));
        assertEquals("nosniff", response.getHeader("X-Content-Type-Options"));
        assertTrue(response.getHeader("Content-Security-Policy").contains("sandbox"));
        assertEquals("private, no-store", response.getHeader("Cache-Control"));
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private static String id(MvcResult result) { return json(result).get("id").asString(); }
    private long count(String query, Object... arguments) {
        Long value = jdbc.queryForObject(query, Long.class, arguments);
        return value == null ? 0 : value;
    }
    private static Path file(Path folder, String name, Instant modified) throws IOException {
        Path file = Files.write(folder.resolve(name), new byte[] { 1, 2, 3 });
        Files.setLastModifiedTime(file, FileTime.from(modified));
        return file;
    }
    private long stored() throws IOException {
        try (var files = Files.list(storage)) { return files.count(); }
    }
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
        void set(Instant value) { time.set(value); }
    }
}
