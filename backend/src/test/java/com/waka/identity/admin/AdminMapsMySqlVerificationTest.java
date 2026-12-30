package com.waka.identity.admin;

import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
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
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.AbstractMockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import com.waka.geo.FranceOpening;
import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapsChoice;
import com.waka.geo.MapsRouter;
import com.waka.geo.MapsUsage;
import com.waka.geo.RoadProvider;
import com.waka.identity.api.AdminMapsController;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;
import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris
 * aussi »): the founder chooses the map of the passengers and the drivers' one, Google or Ouimoon (MapLibre and our engine).
 * Security points 1, 5, 7, 8 and 14: HABILITATIONS only, an exact body, a repeated request done once, 20 changes a day at
 * most, every change audited; a choice that cannot work is refused with its reason. Synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdminMapsMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", CLARISSE = "clarisse.mvondo@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/maps", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final String TO_OURS = "{\"provider\":\"ouimoon\"}", TO_GOOGLE = "{\"provider\":\"google\"}";
    private static final String OPEN = "{\"open\":true}", CLOSE = "{\"open\":false}";
    private static final Set<String> VIEW = Set.of("passengers", "drivers", "engineAnswers", "googleConfigured", "googleRoutesUsed",
            "googleRoutesLimit", "googlePlacesUsed", "googlePlacesLimit", "changesLeftToday", "franceOpen", "franceChangedAt");
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private final AtomicBoolean engine = new AtomicBoolean(true);
    private final AtomicInteger places = new AtomicInteger(4200);
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private MapsChoice choice;
    private FranceOpening opening;
    private MapsAdmin maps;
    private MockMvc mvc;
    private byte[] adminEnc, adminMac;
    private String gate;
    private long auditStart;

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
        adminEnc = new byte[32]; adminMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random, EmailBudget.standard(clock::millis));
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            choice = new MapsChoice(jdbc, gate, clock);
            opening = new FranceOpening(jdbc, gate, clock);
            maps = maps(true);
            mvc = mvc(maps);
            auditStart = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM audit_event", Long.class);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    /** The founder's button with our engine and our places as the fields say, and Google's key or not. */
    private MapsAdmin maps(boolean googleKey) {
        RoadProvider roads = new RoadProvider() {
            @Override public BigDecimal roadDistanceMetres(GeoPoint from, GeoPoint to) { return BigDecimal.valueOf(3215); }
            @Override public Integer pickupSeconds(GeoPoint from, GeoPoint to) { return 100; }
            @Override public String encodedPath(List<GeoPoint> stops) { return null; }
        };
        var router = new MapsRouter(choice::of, googleKey ? roads : null, roads, engine::get);
        MapsUsage usage = new MapsUsage() {
            @Override public void counted(Kind kind) { }
            @Override public int usedToday(Service service, LocalDate utcDay) {
                assertEquals(LocalDate.ofInstant(clock.instant(), ZoneOffset.UTC), utcDay, "the UTC day of the server");
                return service == Service.GOOGLE_ROUTES ? 123 : service == Service.GOOGLE_PLACES ? 45 : 0;
            }
        };
        return new MapsAdmin(admin, choice, opening, router, places::get, usage, 1000, 300);
    }

    private MockMvc mvc(MapsAdmin service) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("maps", service);
        return MockMvcBuilders.standaloneSetup(new AdminMapsController(beans.getBeanProvider(MapsAdmin.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("region_opening_change", "region_opening", "maps_choice_change", "maps_choice", "admin_staff_post", "admin_invitation", "admin_session",
                        "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery",
                        "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /** Points 1 and 8: the founder switches the passengers to Ouimoon; the change is kept with its author and audited once. */
    @Test void theFounderSwitchesThePassengers() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        JsonNode before = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(VIEW, Set.copyOf(before.propertyNames()), "exactly eleven fields");
        assertEquals("google", before.get("passengers").get("provider").asString(), "no row: Google");
        assertTrue(before.get("passengers").get("previous").isNull());
        clock.advance(5);
        MvcResult changed = expect(change(founder, UUID.randomUUID(), "passengers", TO_OURS), 200, null);
        assertTrue(changed.getResponse().getHeader("Cache-Control").contains("no-store"));
        JsonNode view = json(changed);
        assertEquals("ouimoon", view.get("passengers").get("provider").asString());
        assertEquals("google", view.get("passengers").get("previous").asString());
        assertEquals(clock.instant(), Instant.parse(view.get("passengers").get("changedAt").asString()));
        assertEquals("google", view.get("drivers").get("provider").asString(), "the drivers keep theirs");
        assertEquals(List.of("ouimoon|google|" + founder.person.account), jdbc.queryForList(
                "SELECT CONCAT(provider,'|',previous_provider,'|',changed_by) FROM maps_choice WHERE gate_hash=? AND audience='passengers'",
                String.class, gate));
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.PASSENGERS), "the servers read it at once");
        assertEquals(List.of("MAPS_PROVIDER_CHANGED|" + founder.person.account + "|HABILITATIONS|maps_choice|GOOGLE_TO_OUIMOON"),
                jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_ref,'|',actor_scope,'|',object_type,'|',reason_code) FROM audit_event "
                        + "WHERE id>? AND event_type='MAPS_PROVIDER_CHANGED' AND object_ref='passengers' AND actor_ref=?", String.class,
                        auditStart, founder.person.account.toString()), "audited once");
        // The drivers too (« chauffeur compris aussi »).
        clock.advance(5);
        assertEquals("ouimoon", json(expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 200, null))
                .get("drivers").get("provider").asString());
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.DRIVERS));
    }

    /** Point 7: the same key and body is the same change, once; the same key with another body is refused. */
    @Test void theSameKeyIsAReplay() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID key = UUID.randomUUID();
        String first = body(expect(change(founder, key, "drivers", TO_OURS), 200, null));
        clock.advance(5);
        assertEquals(first, body(expect(change(founder, key, "drivers", TO_OURS), 200, null)), "the same answer");
        assertTrue(maps.change(founder.person.token, client, founder.adminToken, key, MapsChoice.Audience.DRIVERS, MapProvider.OUIMOON)
                .idempotentReplay());
        expect(change(founder, key, "drivers", TO_GOOGLE), 409, "IDEMPOTENCY_KEY_REUSED");
        expect(change(founder, key, "passengers", TO_OURS), 409, "IDEMPOTENCY_KEY_REUSED", "another public with that key");
        assertEquals(1, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"), "one change");
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.DRIVERS));
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.PASSENGERS));
    }

    /** Points 1 and 8: a member without MAPS reads nothing and changes nothing, whatever the body; with it, both (K106). */
    @Test void anotherMemberIsRefusedUntilTheFounderGivesTheMaps() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CLARISSE, StaffPost.SERVICE_CLIENT, CHEF);
        Staff clarisse = staff(signUp(CLARISSE));
        expect(as(clarisse, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(change(clarisse, UUID.randomUUID(), "passengers", TO_OURS), 403, "ACTION_NOT_ALLOWED");
        engine.set(false);
        expect(change(clarisse, UUID.randomUUID(), "drivers", TO_OURS), 403, "ACTION_NOT_ALLOWED", "the rights before the reason");
        expect(france(clarisse, UUID.randomUUID(), OPEN), 403, "ACTION_NOT_ALLOWED", "all of France too");
        assertEquals(0, count("SELECT COUNT(*) FROM maps_choice WHERE gate_hash=?"), "nothing written");
        assertEquals(0, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"));
        assertEquals(0, count("SELECT COUNT(*) FROM region_opening WHERE gate_hash=?"));
        assertFalse(opening.open());
        mvc.perform(get(ROUTE).header("X-Waka-Client-Instance", client)).andExpect(result ->
                assertEquals(401, result.getResponse().getStatus(), "without a session"));

        admin.grant(founder.person.token, client, founder.adminToken, clarisse.person.account, AdminFunction.MAPS, "NOUVELLE_MISSION");
        expect(as(clarisse, get(ROUTE)), 200, null);
        expect(france(clarisse, UUID.randomUUID(), OPEN), 200, null);
        assertEquals(List.of(clarisse.person.account + "|MAPS"), jdbc.queryForList("SELECT CONCAT(actor_ref,'|',actor_scope) FROM audit_event "
                + "WHERE event_type='FRANCE_OPENING_CHANGED' AND actor_ref=?", String.class, clarisse.person.account.toString()));
    }

    /** Independent review of K106: somebody who used up his day never keeps the founder from putting the maps right. */
    @Test void theDayOfSomebodyElseNeverStopsTheFounder() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CLARISSE, StaffPost.SUPPLEANT, CHEF);
        Staff clarisse = staff(signUp(CLARISSE));
        for (int n = 0; n < 20; n++) {
            expect(change(clarisse, UUID.randomUUID(), "passengers", n % 2 == 0 ? TO_OURS : TO_GOOGLE), 200, null);
            expect(france(clarisse, UUID.randomUUID(), n % 2 == 0 ? OPEN : CLOSE), 200, null);
        }
        expect(change(clarisse, UUID.randomUUID(), "passengers", TO_OURS), 429, "RATE_LIMITED");
        expect(france(clarisse, UUID.randomUUID(), OPEN), 429, "RATE_LIMITED");
        assertEquals(19, json(expect(change(founder, UUID.randomUUID(), "passengers", TO_OURS), 200, null)).get("changesLeftToday").asInt());
        expect(france(founder, UUID.randomUUID(), OPEN), 200, null);
        assertTrue(opening.open());
    }

    /** Point 7: 20 changes in 24 hours at most; the 21st says when to try again and writes nothing. */
    @Test void twentyChangesADay() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (int n = 0; n < 20; n++) {
            clock.advance(60);
            JsonNode view = json(expect(change(founder, UUID.randomUUID(), "passengers", n % 2 == 0 ? TO_OURS : TO_GOOGLE), 200, null));
            assertEquals(19 - n, view.get("changesLeftToday").asInt());
        }
        clock.advance(60);
        MvcResult refused = expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 429, "RATE_LIMITED");
        assertEquals(Long.toString(24 * 3600 - 20 * 60), refused.getResponse().getHeader("Retry-After"), "when the first one leaves the day");
        assertEquals(20, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"));
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS));
        // A day after the first one, one change is possible again (the first change is moved a day back: the founder's
        // sessions would not last 24 hours).
        assertEquals(1, jdbc.update("UPDATE maps_choice_change SET changed_at=DATE_SUB(changed_at, INTERVAL 1 DAY) WHERE gate_hash=? "
                + "ORDER BY seq LIMIT 1", gate));
        assertEquals(0, json(expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 200, null)).get("changesLeftToday").asInt());
    }

    /** Point 5: a known public, exactly one known provider, 256 bytes at most, an Idempotency-Key. */
    @Test void badInputs() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        expect(change(founder, UUID.randomUUID(), "riders", TO_OURS), 400, null);
        expect(change(founder, UUID.randomUUID(), "Passengers", TO_OURS), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":\"mapbox\"}"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":\"Google\"}"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":\"ouimoon\",\"audience\":\"drivers\"}"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":\"ouimoon\",\"provider\":\"google\"}"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":true}"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "[]"), 400, null);
        expect(change(founder, UUID.randomUUID(), "passengers", "{\"provider\":\"ouimoon\"}" + " ".repeat(280)), 413, null);
        expect(change(founder, null, "passengers", TO_OURS), 400, null);
        assertEquals(0, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"), "nothing written");
    }

    /** A choice that cannot work is refused with its reason, and the view shows the same reason beside it. */
    @Test void refusedWithTheReason() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        engine.set(false);
        expect(change(founder, UUID.randomUUID(), "passengers", TO_OURS), 409, "MAPS_ENGINE_DOWN");
        JsonNode view = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals("MAPS_ENGINE_DOWN", view.get("passengers").get("refusedReason").asString());
        assertEquals("MAPS_ENGINE_DOWN", view.get("drivers").get("refusedReason").asString());
        assertFalse(view.get("engineAnswers").asBoolean());
        engine.set(true);
        places.set(0);
        expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 409, "MAPS_PLACES_MISSING");
        assertEquals("MAPS_PLACES_MISSING", json(expect(as(founder, get(ROUTE)), 200, null)).get("drivers").get("refusedReason").asString());
        assertEquals(0, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"), "a refusal writes nothing");
        assertEquals(0L, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE id>? AND event_type='MAPS_PROVIDER_CHANGED' AND actor_ref=?",
                Long.class, auditStart, founder.person.account.toString()));
        places.set(4200);
        // Without Google's key on the server: Ouimoon works, Google is refused.
        mvc = mvc(maps(false));
        JsonNode ours = json(expect(change(founder, UUID.randomUUID(), "passengers", TO_OURS), 200, null));
        assertEquals("MAPS_GOOGLE_KEY_MISSING", ours.get("passengers").get("refusedReason").asString(), "back to Google: no key");
        assertTrue(ours.get("drivers").get("refusedReason").isNull(), "Ouimoon is possible for the drivers");
        assertFalse(ours.get("googleConfigured").asBoolean());
        clock.advance(5);
        expect(change(founder, UUID.randomUUID(), "passengers", TO_GOOGLE), 409, "MAPS_GOOGLE_KEY_MISSING");
        assertEquals("MAPS_GOOGLE_KEY_MISSING", json(expect(as(founder, get(ROUTE)), 200, null)).get("passengers").get("refusedReason").asString());
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.PASSENGERS));
    }

    /** The view gives today's Google calls against their ceilings, and the changes left. */
    @Test void theViewShowsTheDay() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        expect(change(founder, UUID.randomUUID(), "passengers", TO_OURS), 200, null);
        clock.advance(5);
        expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 200, null);
        JsonNode view = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(List.of(123, 1000, 45, 300, 18), List.of(view.get("googleRoutesUsed").asInt(), view.get("googleRoutesLimit").asInt(),
                view.get("googlePlacesUsed").asInt(), view.get("googlePlacesLimit").asInt(), view.get("changesLeftToday").asInt()));
        assertTrue(view.get("engineAnswers").asBoolean());
        assertTrue(view.get("googleConfigured").asBoolean());
        assertTrue(view.get("passengers").get("refusedReason").isNull(), "back to Google is possible");
        assertTrue(view.get("googleRoutesUsed").isIntegralNumber());
        // Choosing the map already chosen changes nothing and costs nothing.
        clock.advance(5);
        assertEquals(18, json(expect(change(founder, UUID.randomUUID(), "drivers", TO_OURS), 200, null)).get("changesLeftToday").asInt());
        assertEquals(2, count("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=?"));
    }

    /**
     * Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
     * de fermer cette possibilité moi meme depuis mon poste admin ». Points 1 and 8: opened, then closed, each kept and audited.
     */
    @Test void theFounderOpensAllOfFranceThenClosesIt() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        JsonNode before = json(expect(as(founder, get(ROUTE)), 200, null));
        assertFalse(before.get("franceOpen").asBoolean(), "no row: closed");
        assertTrue(before.get("franceChangedAt").isNull());
        assertFalse(opening.open());
        clock.advance(5);
        MvcResult opened = expect(france(founder, UUID.randomUUID(), OPEN), 200, null);
        assertTrue(opened.getResponse().getHeader("Cache-Control").contains("no-store"));
        JsonNode view = json(opened);
        assertTrue(view.get("franceOpen").asBoolean());
        assertEquals(clock.instant(), Instant.parse(view.get("franceChangedAt").asString()));
        assertEquals("google", view.get("passengers").get("provider").asString(), "the maps do not move");
        assertTrue(opening.open(), "the servers read it at once");
        assertEquals(List.of("1|" + founder.person.account), jdbc.queryForList(
                "SELECT CONCAT(opened,'|',changed_by) FROM region_opening WHERE gate_hash=? AND region='france'", String.class, gate));
        clock.advance(5);
        assertFalse(json(expect(france(founder, UUID.randomUUID(), CLOSE), 200, null)).get("franceOpen").asBoolean());
        assertFalse(opening.open(), "closed by him, at once");
        assertEquals(List.of("FRANCE_OPENING_CHANGED|" + founder.person.account + "|HABILITATIONS|region_opening|CLOSED_TO_OPEN",
                        "FRANCE_OPENING_CHANGED|" + founder.person.account + "|HABILITATIONS|region_opening|OPEN_TO_CLOSED"),
                jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_ref,'|',actor_scope,'|',object_type,'|',reason_code) FROM audit_event "
                        + "WHERE id>? AND event_type='FRANCE_OPENING_CHANGED' AND object_ref='france' AND actor_ref=? ORDER BY id", String.class,
                        auditStart, founder.person.account.toString()), "audited, each once");
        // Closing what is closed changes nothing and costs nothing; the maps' changes are counted apart.
        clock.advance(5);
        expect(france(founder, UUID.randomUUID(), CLOSE), 200, null);
        assertEquals(2, count("SELECT COUNT(*) FROM region_opening_change WHERE gate_hash=?"));
        assertEquals(20, json(expect(as(founder, get(ROUTE)), 200, null)).get("changesLeftToday").asInt());
    }

    /** Point 7: the same key and body is the same opening, once; the same key with the other answer is refused. */
    @Test void openingFranceTwiceWithOneKeyIsAReplay() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        UUID key = UUID.randomUUID();
        String first = body(expect(france(founder, key, OPEN), 200, null));
        clock.advance(5);
        assertEquals(first, body(expect(france(founder, key, OPEN), 200, null)), "the same answer");
        assertTrue(maps.france(founder.person.token, client, founder.adminToken, key, true).idempotentReplay());
        expect(france(founder, key, CLOSE), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, count("SELECT COUNT(*) FROM region_opening_change WHERE gate_hash=?"), "one change");
        assertTrue(opening.open());
    }

    /** Point 7: 20 openings or closings in 24 hours at most; the 21st says when to try again and writes nothing. */
    @Test void franceTwentyChangesADay() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (int n = 0; n < 20; n++) {
            clock.advance(60);
            expect(france(founder, UUID.randomUUID(), n % 2 == 0 ? OPEN : CLOSE), 200, null);
        }
        clock.advance(60);
        MvcResult refused = expect(france(founder, UUID.randomUUID(), OPEN), 429, "RATE_LIMITED");
        assertEquals(Long.toString(24 * 3600 - 20 * 60), refused.getResponse().getHeader("Retry-After"));
        assertEquals(20, count("SELECT COUNT(*) FROM region_opening_change WHERE gate_hash=?"));
        assertFalse(opening.open());
    }

    /** Point 5: exactly {"open": true|false}, 256 bytes at most, an Idempotency-Key. */
    @Test void franceBadInputs() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String bad : List.of("{\"open\":\"true\"}", "{\"open\":1}", "{\"open\":null}", "{\"open\":true,\"open\":false}",
                "{\"open\":true,\"region\":\"france\"}", "{}", "[]", "true", "{\"Open\":true}")) {
            expect(france(founder, UUID.randomUUID(), bad), 400, null, bad);
        }
        expect(france(founder, UUID.randomUUID(), OPEN + " ".repeat(280)), 413, null);
        expect(france(founder, null, OPEN), 400, null);
        assertEquals(0, count("SELECT COUNT(*) FROM region_opening_change WHERE gate_hash=?"), "nothing written");
        assertFalse(opening.open());
    }

    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private MockHttpServletRequestBuilder change(Staff who, UUID key, String audience, String body) {
        MockHttpServletRequestBuilder builder = put(ROUTE + "/" + audience).contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
    }
    private MockHttpServletRequestBuilder france(Staff who, UUID key, String body) {
        MockHttpServletRequestBuilder builder = put(ROUTE + "/france").contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
    }
    private MvcResult expect(RequestBuilder request, int status, String code) throws Exception { return expect(request, status, code, null); }
    private MvcResult expect(RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, json(result).get("code").asString(), why);
        if (status >= 400) assertTrue(result.getResponse().getContentType().startsWith("application/problem+json"), why);
        return result;
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private long count(String query) {
        Long value = jdbc.queryForObject(query, Long.class, gate);
        return value == null ? 0 : value;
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
        try (var grant = admin.open(person.token, client, current(secret))) {
            return new Staff(person, grant.token());
        }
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
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Mailbox implements EmailSender {
        private final List<Message> sent = new ArrayList<>();
        /** The e-mail service refuses every message while this is set. */
        volatile boolean failing;
        @Override public synchronized void send(Message message) {
            if (failing) throw new IllegalStateException("EMAIL_SERVICE_UNAVAILABLE");
            sent.add(message);
        }
        synchronized int size() { return sent.size(); }
        /** The e-mails sent after the first {@code count}. */
        synchronized List<Message> since(int count) { return List.copyOf(sent.subList(count, sent.size())); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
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
