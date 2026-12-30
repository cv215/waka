package com.waka.mobility.quote;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoadProvider;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/** Real opt-in MySQL/V12 with the real launch-v1 grid; synthetic points and a scripted route provider. */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class QuoteMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[] lookupKey, enc, mac;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentQuoteService quotes, thirtyKm;
    private final AtomicReference<BigDecimal> distance = new AtomicReference<>(new BigDecimal("7480.4"));
    private final AtomicInteger providerCalls = new AtomicInteger();
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private final String contact = "+2376" + "0".repeat(8);
    private final GeoPoint origin = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private final GeoPoint destination = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private final GeoPoint outside = new GeoPoint(new BigDecimal("4.05"), new BigDecimal("9.7"));

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32];
        lookupKey = new byte[32]; enc = new byte[32]; mac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookupKey, enc, mac }) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(otpMac, otpEnc, random);
        Arrays.fill(otpMac, (byte) 0); Arrays.fill(otpEnc, (byte) 0);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(lookupKey, random), new SessionPolicy(Duration.ofSeconds(3600), Duration.ofSeconds(600)), clock);
        gate = sessions.identityGateHash();
        RouteDistanceProvider routes = (from, to) -> { providerCalls.incrementAndGet(); return distance.get(); };
        // Synthetic test territory: a box around the two test points only, not an adopted territory.
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", random),
                new JdbcFareScheduleRepository(jdbc), "launch-v1", routes,
                point -> point.latitude().compareTo(new BigDecimal("3.9")) < 0 && point.longitude().compareTo(new BigDecimal("11")) > 0,
                clock);
        // The grid in sale since the founder's decision of 6 December 2026 (V54), as the assembly builds it.
        thirtyKm = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", random),
                new JdbcFareScheduleRepository(jdbc), "launch-v2", routes,
                point -> point.latitude().compareTo(new BigDecimal("3.9")) < 0 && point.longitude().compareTo(new BigDecimal("11")) > 0,
                clock);
    }

    @AfterEach void cleanOnlyRandomNamespaces() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("quote", "identity_session", "identity_account", "identity_session_gate")) {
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
            for (byte[] key : new byte[][] { lookupKey, enc, mac }) if (key != null) Arrays.fill(key, (byte) 0);
            if (gateway != null && gateway.code != null) Arrays.fill(gateway.code, '\0');
        }
    }

    /** K44: without an account, the same two prices as a real quote, one maps call, and nothing stored. */
    @Test void aPreviewWithoutAccountGivesTheSamePricesAndStoresNothing() {
        int stored = jdbc.queryForObject("SELECT COUNT(*) FROM quote", Integer.class);
        var preview = quotes.preview(3, origin, destination);
        assertEquals(7480, preview.distanceMetres());
        assertEquals(1800, preview.sharedXaf(), "three seats, the same grid as a real quote");
        assertEquals(7500, preview.vipXaf());
        assertEquals("launch-v1", preview.fareVersion());
        assertEquals(stored, jdbc.queryForObject("SELECT COUNT(*) FROM quote", Integer.class), "nothing to order with");
        Login login = login(contact);
        assertEquals(1800, quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 3, origin, destination).totalXaf());
        assertEquals(1, providerCalls.get(), "the account's quote reuses the road the preview measured");
        int before = providerCalls.get();
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> quotes.preview(1, origin, outside));
        assertFailure(QuoteException.Code.INVALID_REQUEST, () -> quotes.preview(5, origin, destination));
        assertFailure(QuoteException.Code.INVALID_REQUEST, () -> quotes.preview(1, origin, origin));
        assertEquals(before, providerCalls.get(), "no provider call for a refused preview");
    }

    @Test void pricesComeFromTheRealGridAndTheServerDistance() {
        Login login = login(contact);
        var vip = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 2, origin, destination);
        assertEquals(7480, vip.distanceMetres(), "half-up to the metre before the band");
        assertEquals(600, vip.placePriceXaf());
        assertEquals(7500, vip.totalXaf(), "VIP = 12.5 seats whatever the occupants");
        assertEquals("launch-v1", vip.fareVersion());
        assertEquals(vip.createdAt().plusSeconds(300), vip.expiresAt());
        var shared = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 3, origin, destination);
        assertEquals(1800, shared.totalXaf());
        assertEquals(1, providerCalls.get(), "Partagé and VIP side by side: the same road, one maps call");
        // The road is kept half a day for the same two neighbourhoods: another destination needs a new measure.
        distance.set(new BigDecimal("1000.4"));
        var small = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 1, origin, away(1));
        assertEquals(205, small.placePriceXaf());
        assertEquals(2563, small.totalXaf(), "25 x 205 / 2 = 2562.5, rounded once at the end");
        clock.advance(301);
        distance.set(new BigDecimal("17900.5"));
        assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE,
                () -> quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, away(2)));
        clock.advance(301);
        distance.set(null);
        assertFailure(QuoteException.Code.NO_ROUTE,
                () -> quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, away(3)));
        int before = providerCalls.get();
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA,
                () -> quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, outside));
        assertEquals(before, providerCalls.get(), "no provider call outside the territory");
        assertEquals(3, jdbc.queryForObject("SELECT COUNT(*) FROM quote WHERE gate_hash=?", Integer.class, gate));
    }

    /**
     * Founder, 18 December 2026 (« rends la utilisable ici », « en tout cas dans ma région du nord », for everybody): the
     * assembly's areas price a trip in the Nord as in Cameroon, never a trip between the two, nor beyond the Nord.
     */
    @Test void theNordInFranceIsServedAsCameroonIs() {
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v4", (from, to) -> { providerCalls.incrementAndGet(); return distance.get(); },
                com.waka.geo.ServedAreas.LAUNCH, clock);
        GeoPoint lille = new GeoPoint(new BigDecimal("50.6292"), new BigDecimal("3.0573")), roubaix = new GeoPoint(new BigDecimal("50.6942"), new BigDecimal("3.1746"));
        GeoPoint paris = new GeoPoint(new BigDecimal("48.8566"), new BigDecimal("2.3522")), douala = new GeoPoint(new BigDecimal("4.051"), new BigDecimal("9.768"));
        Login login = login(contact);
        var quote = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, lille, roubaix);
        assertEquals(served.preview(1, lille, roubaix).sharedXaf(), quote.totalXaf(), "the same grid as anywhere");
        assertEquals("LILLE", jdbc.queryForObject("SELECT city_code FROM quote WHERE gate_hash=? AND id=?", String.class, gate, quote.quoteId().toString()));
        var akwa = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, douala,
                new GeoPoint(new BigDecimal("4.06"), new BigDecimal("9.70")));
        assertEquals("DOUALA", jdbc.queryForObject("SELECT city_code FROM quote WHERE gate_hash=? AND id=?", String.class, gate, akwa.quoteId().toString()));
        int before = providerCalls.get();
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA,
                () -> served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, douala, lille));
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA,
                () -> served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 1, lille, paris));
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> served.preview(1, paris, lille));
        assertEquals(before, providerCalls.get(), "no maps call for a trip that is not served");
    }

    /**
     * Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
     * de fermer cette possibilité moi meme depuis mon poste admin ». Open, a trip anywhere in mainland France is priced like
     * one in the Nord (city FRANCE outside the Nord's circles, 60 km of road at most, between two towns too); closed again,
     * only the Nord.
     */
    @Test void allOfFranceWhileTheFounderKeepsItOpen() {
        var open = new java.util.concurrent.atomic.AtomicBoolean(true);
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", (from, to) -> { providerCalls.incrementAndGet(); return distance.get(); },
                new com.waka.geo.ServedAreas(open::get), clock);
        GeoPoint paris = point("48.8566", "2.3522"), louvre = point("48.8606", "2.3376"), lille = point("50.6292", "3.0573");
        GeoPoint arras = point("50.2910", "2.7775"), bruxelles = point("50.8503", "4.3517"), douala = point("4.051", "9.768");
        Login login = login(contact);
        var quote = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, paris, louvre);
        assertEquals(served.preview(1, paris, louvre).sharedXaf(), quote.totalXaf(), "the same grid as anywhere");
        assertEquals("FRANCE", jdbc.queryForObject("SELECT city_code FROM quote WHERE gate_hash=? AND id=?", String.class, gate, quote.quoteId().toString()));
        var nord = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, lille, arras);
        assertEquals("LILLE", jdbc.queryForObject("SELECT city_code FROM quote WHERE gate_hash=? AND id=?", String.class, gate, nord.quoteId().toString()),
                "from the Nord, its city as before");
        int before = providerCalls.get();
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> served.preview(1, paris, bruxelles));
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> served.preview(1, douala, paris));
        assertEquals(before, providerCalls.get(), "no maps call for a trip that is not served");
        distance.set(new BigDecimal("35000"));
        // Founder, 21 December 2026: « la navigation d'une ville à l'autre doit rester possible tant qu'elle est sous la barre
        // des 60km ». Versailles to Roissy, 35 km: priced like anywhere else.
        assertEquals(1940L, served.preview(1, point("48.8000", "2.1300"), point("48.9500", "2.5500")).sharedXaf());
        distance.set(new BigDecimal("60000.5"));
        assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE, () -> served.preview(1, point("48.8000", "2.1300"), point("49.0000", "2.6000")));
        distance.set(new BigDecimal("3000"));
        open.set(false);
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA,
                () -> served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, paris, louvre));
        // Closed: the Nord alone again.
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> served.preview(1, lille, paris));
        // Arras is beyond the Nord's circles.
        assertFailure(QuoteException.Code.OUTSIDE_SERVICE_AREA, () -> served.preview(1, lille, arras));
        assertTrue(served.preview(1, lille, point("50.6942", "3.1746")).sharedXaf() > 0, "Lille to Roubaix still priced");
    }

    /**
     * Founder, 19 December 2026: « tant qu'on reste dans la ville le transport d'un point à un autre reste possible même si ça
     * dépasse la limite de distance fixée », then « La grille continue ». And 21 December 2026: « la navigation d'une ville à
     * l'autre doit rester possible tant qu'elle est sous la barre des 60km » : up to 60 km of road, inside one city or between
     * two towns of the same region.
     */
    @Test void aRideGoesUpToSixtyKilometresInsideOneCityOrBetweenTwoTowns() {
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", (from, to) -> distance.get(), com.waka.geo.ServedAreas.LAUNCH, clock);
        GeoPoint bonaberi = point("4.0717", "9.6600"), logbessou = point("4.1000", "9.8000"), akwa = point("4.0500", "9.7000");
        GeoPoint edea = point("3.8000", "10.1300"), lille = point("50.6292", "3.0573"), roubaix = point("50.6942", "3.1746");
        GeoPoint dunkerque = point("51.0344", "2.3768"), deido = point("4.0600", "9.7100");
        Login login = login(contact);
        distance.set(new BigDecimal("35000"));
        var seat = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, bonaberi, logbessou);
        assertEquals("B35", seat.bandCode());
        assertEquals(1940, seat.totalXaf(), "the founder's example: 35 km, 1 940 F a seat");
        assertEquals("launch-v5", seat.fareVersion());
        assertEquals(35000, jdbc.queryForObject("SELECT distance_metres FROM quote WHERE gate_hash=? AND id=?", Integer.class, gate, seat.quoteId().toString()));
        assertEquals(5250, served.preview(1, bonaberi, logbessou).vipXaf(), "and 5 250 F the whole car");
        assertEquals(1940, served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, bonaberi, edea).totalXaf(),
                "Douala to Edea, two towns, 35 km: allowed since 21 December");
        assertEquals(1940L, served.preview(1, logbessou, edea).sharedXaf());
        assertEquals(1940, served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, lille, roubaix).totalXaf(),
                "inside the circle of Lille too");
        assertEquals(5250, served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 1, lille, dunkerque).totalXaf(),
                "Lille to Dunkerque, the whole car");
        distance.set(new BigDecimal("29000"));
        assertEquals("B30", served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, edea).bandCode(),
                "up to 30 km, between two towns as before");
        distance.set(new BigDecimal("60000.5"));
        assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE,
                () -> served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, bonaberi, deido));
    }
    /** Founder, 20 December 2026 (« Accepter l'écart »): a road measured for one map is never reused for the other. */
    @Test void theRoadCacheKnowsItsService() {
        var chosen = new java.util.concurrent.atomic.AtomicReference<>(com.waka.geo.MapProvider.GOOGLE);
        var googleCalls = new java.util.concurrent.atomic.AtomicInteger();
        var ourCalls = new java.util.concurrent.atomic.AtomicInteger();
        var router = new com.waka.geo.MapsRouter(audience -> chosen.get(), roads(googleCalls, 2874), roads(ourCalls, 3215), () -> true);
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", router.measuring(com.waka.geo.MapsChoice.Audience.PASSENGERS),
                com.waka.geo.ServedAreas.LAUNCH, clock);
        GeoPoint akwa = point("4.0500", "9.7000"), bonapriso = point("4.0300", "9.6950");
        Login login = login(contact);
        var first = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        chosen.set(com.waka.geo.MapProvider.OUIMOON);
        var second = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        chosen.set(com.waka.geo.MapProvider.GOOGLE);
        var third = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        assertEquals(2874, metres(first.quoteId()));
        assertEquals(3215, metres(second.quoteId()), "measured by our engine, not the road kept for Google");
        assertEquals(2874, metres(third.quoteId()), "Google's road kept for Google");
        assertEquals(1, googleCalls.get());
        assertEquals(1, ourCalls.get());
    }

    /** Audit of 21 December 2026 (K75): who measures now decides how many previews are given; without our engine, it is Google. */
    @Test void theServiceThatMeasuresIsSaidAtEachRequest() {
        var chosen = new java.util.concurrent.atomic.AtomicReference<>(com.waka.geo.MapProvider.GOOGLE);
        var calls = new java.util.concurrent.atomic.AtomicInteger();
        java.util.function.Function<RoadProvider, PersistentQuoteService> with = ours -> new PersistentQuoteService(sessions, jdbc,
                new ProfileCrypto(enc, mac, "cle-locale", new SecureRandom()), new JdbcFareScheduleRepository(jdbc), "launch-v5",
                new com.waka.geo.MapsRouter(audience -> audience == com.waka.geo.MapsChoice.Audience.PASSENGERS ? chosen.get() : com.waka.geo.MapProvider.GOOGLE,
                        roads(calls, 2874), ours, () -> true).measuring(com.waka.geo.MapsChoice.Audience.PASSENGERS), com.waka.geo.ServedAreas.LAUNCH, clock);
        var both = with.apply(roads(calls, 3215));
        assertEquals(com.waka.geo.MapProvider.GOOGLE, both.measuredBy());
        chosen.set(com.waka.geo.MapProvider.OUIMOON);
        assertEquals(com.waka.geo.MapProvider.OUIMOON, both.measuredBy());
        assertEquals(com.waka.geo.MapProvider.GOOGLE, with.apply(null).measuredBy(), "our engine is not there: Google measures, and costs");
        assertEquals(0, calls.get(), "saying it measures nothing");
    }

    /** Founder, 20 December 2026: a line measured by Google never reaches a screen that shows another map. */
    @Test void aGoogleQuoteIsRedrawnForOurMap() {
        var google = new java.util.concurrent.atomic.AtomicInteger();
        var ours = new java.util.concurrent.atomic.AtomicInteger();
        RoadProvider googleRoads = drawn(google, 2874, "_googleline_"), ourRoads = drawn(ours, 3215, "_ourline_");
        var router = new com.waka.geo.MapsRouter(audience -> com.waka.geo.MapProvider.GOOGLE, googleRoads, ourRoads, () -> true);
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", router.measuring(com.waka.geo.MapsChoice.Audience.PASSENGERS),
                com.waka.geo.ServedAreas.LAUNCH, clock);
        served.drawWith(router::drawingFor);
        GeoPoint akwa = point("4.0500", "9.7000"), bonapriso = point("4.0300", "9.6950");
        Login login = login(contact);
        var quote = served.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        assertEquals("_ourline_", quote.route(), "an older app or our map: never Google's line");
        assertEquals("_googleline_", com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> served.route(quote.quoteId())));
        assertEquals("_ourline_", served.route(quote.quoteId()));
        assertEquals(1, google.get(), "measured once");
        var withoutOurs = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", googleRoads, com.waka.geo.ServedAreas.LAUNCH, clock);
        withoutOurs.drawWith(screen -> screen == com.waka.geo.MapProvider.GOOGLE ? googleRoads : stops -> null);
        var plain = withoutOurs.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, akwa, point("4.0200", "9.6900"));
        assertEquals("_googleline_", plain.route(), "a provider that is not switched keeps its line (local trials)");
    }

    /**
     * Final review of 20 December 2026: a ride read (inside its transaction) never waits for our engine; the line is drawn
     * beside, one drawing at a time, and given at the next view; a failure is asked again after a minute, not at each view.
     */
    @Test void aRedrawNeverWaitsInARead() {
        var ours = new java.util.concurrent.atomic.AtomicInteger();
        var failing = new java.util.concurrent.atomic.AtomicBoolean(true);
        RoadProvider googleRoads = drawn(new java.util.concurrent.atomic.AtomicInteger(), 2874, "_googleline_");
        var router = new com.waka.geo.MapsRouter(audience -> com.waka.geo.MapProvider.GOOGLE, googleRoads,
                drawn(new java.util.concurrent.atomic.AtomicInteger(), 3215, "_measured_"), () -> true);
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", router.measuring(com.waka.geo.MapsChoice.Audience.PASSENGERS),
                com.waka.geo.ServedAreas.LAUNCH, clock);
        var queued = new java.util.ArrayList<Runnable>();
        served.drawWith(screen -> screen == com.waka.geo.MapProvider.GOOGLE ? googleRoads : stops -> {
            ours.incrementAndGet();
            if (failing.get()) throw new IllegalStateException("our engine does not answer");
            return "_ourline_";
        });
        served.redrawOn(queued::add);
        Login login = login(contact);
        var quote = com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> served.create(login.token, client,
                UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, point("4.0500", "9.7000"), point("4.0300", "9.6950")));
        assertEquals("_googleline_", quote.route());
        assertNull(served.route(quote.quoteId()), "not drawn yet for our map");
        assertEquals(0, ours.get(), "a read never waits for our engine");
        assertNull(served.route(quote.quoteId()));
        assertEquals(1, queued.size(), "one drawing at a time for a line");
        queued.removeFirst().run();
        assertEquals(1, ours.get());
        assertNull(served.route(quote.quoteId()), "our engine failed: nothing to show");
        assertEquals(List.of(), queued, "not asked again within the minute");
        clock.advance(61);
        failing.set(false);
        assertNull(served.route(quote.quoteId()));
        queued.removeFirst().run();
        assertEquals("_ourline_", served.route(quote.quoteId()), "drawn beside, given at the next view");
        assertEquals(2, ours.get());
    }

    private static RoadProvider drawn(java.util.concurrent.atomic.AtomicInteger calls, long metres, String line) {
        return new RoadProvider() {
            @Override public BigDecimal roadDistanceMetres(GeoPoint from, GeoPoint to) { calls.incrementAndGet(); return BigDecimal.valueOf(metres); }
            @Override public RoadRoute roadRoute(GeoPoint from, GeoPoint to) { calls.incrementAndGet(); return new RoadRoute(BigDecimal.valueOf(metres), line, 200); }
            @Override public Integer pickupSeconds(GeoPoint from, GeoPoint to) { return 100; }
            @Override public String encodedPath(List<GeoPoint> stops) { return line; }
        };
    }

    private int metres(UUID quote) {
        return jdbc.queryForObject("SELECT distance_metres FROM quote WHERE gate_hash=? AND id=?", Integer.class, gate, quote.toString());
    }

    private static com.waka.geo.RoadProvider roads(java.util.concurrent.atomic.AtomicInteger calls, long metres) {
        return new com.waka.geo.RoadProvider() {
            @Override public BigDecimal roadDistanceMetres(GeoPoint from, GeoPoint to) { calls.incrementAndGet(); return BigDecimal.valueOf(metres); }
            @Override public Integer pickupSeconds(GeoPoint from, GeoPoint to) { calls.incrementAndGet(); return 100; }
            @Override public String encodedPath(List<GeoPoint> stops) { calls.incrementAndGet(); return null; }
        };
    }

    /**
     * The exact edges: 30 000.4 m keeps launch-v4's last band; 30 000.5 m is the next band, between two towns too since
     * 21 December 2026; 60 000 m is the last band, inside a city or between two towns; 60 000.5 m is refused.
     */
    @Test void theEdgesOfTheCityRule() {
        var served = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v5", (from, to) -> distance.get(), com.waka.geo.ServedAreas.LAUNCH, clock);
        distance.set(new BigDecimal("30000.4"));
        var edge = served.preview(1, point("4.0500", "9.7000"), point("3.8000", "10.1300"));
        assertEquals(List.of(30000, 1640L, 4500L), List.of(edge.distanceMetres(), edge.sharedXaf(), edge.vipXaf()),
                "Akwa to Edea at 30 000.4 m: still the price of launch-v4");
        distance.set(new BigDecimal("30000.5"));
        var beyond = served.preview(1, point("4.0300", "9.6950"), point("3.8100", "10.1300"));
        assertEquals(List.of(30001, 1700L, 4650L), List.of(beyond.distanceMetres(), beyond.sharedXaf(), beyond.vipXaf()),
                "Douala to Edea at 30 000.5 m: the next band, two towns allowed since 21 December");
        distance.set(new BigDecimal("60000"));
        var longest = served.preview(1, point("4.0717", "9.6600"), point("4.0600", "9.7100"));
        assertEquals(List.of(60000, 3320L, 8700L), List.of(longest.distanceMetres(), longest.sharedXaf(), longest.vipXaf()),
                "60 000 m inside Douala, the last band");
        var farthest = served.preview(1, point("4.0500", "9.7000"), point("3.6000", "10.2000"));
        assertEquals(List.of(60000, 3320L, 8700L), List.of(farthest.distanceMetres(), farthest.sharedXaf(), farthest.vipXaf()),
                "60 000 m between two towns too");
        distance.set(new BigDecimal("60000.5"));
        assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE, () -> served.preview(1, point("4.0500", "9.7000"), point("3.5900", "10.2100")));
    }
    private static GeoPoint point(String latitude, String longitude) { return new GeoPoint(new BigDecimal(latitude), new BigDecimal(longitude)); }

    /** R04, 6 December 2026: 25 km priced as the founder's table, 30 000 m accepted, 30 001 m refused; the preview follows. */
    @Test void cityRidesGoUpToThirtyKilometresOfRoad() {
        Login login = login(contact);
        distance.set(new BigDecimal("25000"));
        var preview = thirtyKm.preview(2, origin, destination);
        assertEquals(25000, preview.distanceMetres());
        assertEquals(3310, preview.sharedXaf(), "two seats at 1 655 F");
        assertEquals(20688, preview.vipXaf(), "25 x 1 655 / 2 = 20 687.5, rounded once");
        assertEquals("launch-v2", preview.fareVersion());
        var seat = thirtyKm.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination);
        assertEquals("B26", seat.bandCode());
        assertEquals(1655, seat.placePriceXaf());
        assertEquals(1655, seat.totalXaf());
        assertEquals("launch-v2", seat.fareVersion());
        var vip = thirtyKm.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 4, origin, destination);
        assertEquals(20688, vip.totalXaf());
        assertEquals(1655, vip.placePriceXaf());

        // Kept half a day for the same two neighbourhoods: another destination is measured again.
        distance.set(new BigDecimal("30000"));
        assertEquals(23938, thirtyKm.preview(1, origin, away(1)).vipXaf());
        var last = thirtyKm.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, away(1));
        assertEquals(30000, last.distanceMetres());
        assertEquals("B30", last.bandCode());
        assertEquals(1915, last.totalXaf());
        assertEquals(30000, jdbc.queryForObject("SELECT distance_metres FROM quote WHERE gate_hash=? AND id=?", Integer.class,
                gate, last.quoteId().toString()), "the stored quote accepts the new limit");

        int step = 2;
        for (String refused : List.of("30001", "30000.5")) {
            GeoPoint further = away(step++);
            distance.set(new BigDecimal(refused));
            assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE, () -> thirtyKm.preview(1, origin, further));
            assertFailure(QuoteException.Code.DISTANCE_OUT_OF_RANGE,
                    () -> thirtyKm.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 1, origin, further));
        }
        assertEquals(3, jdbc.queryForObject("SELECT COUNT(*) FROM quote WHERE gate_hash=?", Integer.class, gate));
    }

    /** Founder, 15 December 2026: 4.5 km at 320 F a place and 800 F the whole car; a price given before stays as it was. */
    @Test void theGridBelowYangoPricesNewQuotesAndLeavesTheOlderOnesAlone() {
        var belowYango = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                new JdbcFareScheduleRepository(jdbc), "launch-v3", (from, to) -> distance.get(),
                point -> point.latitude().compareTo(new BigDecimal("3.9")) < 0 && point.longitude().compareTo(new BigDecimal("11")) > 0,
                clock);
        Login login = login(contact);
        distance.set(new BigDecimal("4500"));
        UUID key = UUID.randomUUID();
        var before = thirtyKm.create(login.token, client, key, PersistentQuoteService.Mode.VIP, 1, origin, destination);
        assertEquals(5375, before.totalXaf());
        var again = belowYango.create(login.token, client, key, PersistentQuoteService.Mode.VIP, 1, origin, destination);
        assertTrue(again.idempotentReplay());
        assertEquals(5375, again.totalXaf(), "the same order after the update keeps its price");
        assertEquals("launch-v2", again.fareVersion());

        var preview = belowYango.preview(3, origin, destination);
        assertEquals(960, preview.sharedXaf());
        assertEquals(800, preview.vipXaf());
        assertEquals("launch-v3", preview.fareVersion());
        for (int people : new int[] { 1, 4 }) {
            var vip = belowYango.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, people, origin, destination);
            assertEquals(800, vip.totalXaf(), "whatever the occupants");
            assertEquals(320, vip.placePriceXaf());
            assertEquals("launch-v3", vip.fareVersion());
        }
        assertEquals(320, belowYango.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination).totalXaf());
    }

    /**
     * Founder, 21 December 2026: « augmenter légèrement les prix des places partagé sans touché aux vip », then « 20% » and
     * « Moitié-moitié » (V96): 4.5 km, 380 F a seat instead of 320 F, the VIP still 950 F; a price given before keeps its grid.
     */
    @Test void sharedSeatsRiseTwentyPercentAndTheVipStays() {
        java.util.function.Function<String, PersistentQuoteService> selling = version ->
                new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                        new JdbcFareScheduleRepository(jdbc), version, (from, to) -> distance.get(), com.waka.geo.ServedAreas.LAUNCH, clock);
        Login login = login(contact);
        distance.set(new BigDecimal("4500"));
        GeoPoint akwa = point("4.0500", "9.7000"), bonapriso = point("4.0300", "9.6950");
        UUID key = UUID.randomUUID();
        var before = selling.apply("launch-v5").create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        assertEquals(320, before.totalXaf());
        var again = selling.apply("launch-v6").create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 1, akwa, bonapriso);
        assertTrue(again.idempotentReplay());
        assertEquals(List.of(320L, "launch-v5"), List.of(again.totalXaf(), again.fareVersion()), "the same order keeps its price");
        var now = selling.apply("launch-v6");
        var seats = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 3, akwa, bonapriso);
        assertEquals(List.of(1140L, 380L, "launch-v6", "B06"), List.of(seats.totalXaf(), seats.placePriceXaf(), seats.fareVersion(), seats.bandCode()));
        var car = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 4, akwa, bonapriso);
        assertEquals(List.of(950L, "launch-v6"), List.of(car.totalXaf(), car.fareVersion()), "the VIP does not move");
        var preview = now.preview(2, akwa, bonapriso);
        assertEquals(List.of(760L, 950L), List.of(preview.sharedXaf(), preview.vipXaf()));
    }

    /**
     * Founder, 21 December 2026, after the seats rose: « reajuste encore que le prix du vip soit plus grand », then « VIP + 10% »
     * and « Moitié-moitié » (V97): 4.5 km, the VIP 1 050 F instead of 950 F, the seats still 380 F; a price given before keeps it.
     */
    @Test void theVipRisesTenPercentAndTheSeatsStay() {
        java.util.function.Function<String, PersistentQuoteService> selling = version ->
                new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                        new JdbcFareScheduleRepository(jdbc), version, (from, to) -> distance.get(), com.waka.geo.ServedAreas.LAUNCH, clock);
        Login login = login(contact);
        distance.set(new BigDecimal("4500"));
        GeoPoint akwa = point("4.0500", "9.7000"), bonapriso = point("4.0300", "9.6950");
        UUID key = UUID.randomUUID();
        var before = selling.apply("launch-v6").create(login.token, client, key, PersistentQuoteService.Mode.VIP, 4, akwa, bonapriso);
        assertEquals(950, before.totalXaf());
        var again = selling.apply("launch-v7").create(login.token, client, key, PersistentQuoteService.Mode.VIP, 4, akwa, bonapriso);
        assertTrue(again.idempotentReplay());
        assertEquals(List.of(950L, "launch-v6"), List.of(again.totalXaf(), again.fareVersion()), "the same order keeps its price");
        var now = selling.apply("launch-v7");
        var car = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 4, akwa, bonapriso);
        assertEquals(List.of(1050L, "launch-v7", "B06"), List.of(car.totalXaf(), car.fareVersion(), car.bandCode()));
        var seats = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 3, akwa, bonapriso);
        assertEquals(List.of(1140L, 380L), List.of(seats.totalXaf(), seats.placePriceXaf()), "the seats do not move");
        var preview = now.preview(2, akwa, bonapriso);
        assertEquals(List.of(760L, 1050L), List.of(preview.sharedXaf(), preview.vipXaf()));
    }

    /**
     * Founder, 25 December 2026: « augmenter les prix du transport en commun et aussi restreindre le nombre de place à 4 places
     * […] 3 places derriere et une devant », « le prix minimal devra monter à 250 », then « +25 % » (V111), and « 420 francs même »
     * at 3 km (V113): 4.5 km, 580 F a seat, 300 F for a few hundred metres. Founder, 30 December 2026: « baisser le nombre de place de
     * partagé à 3 places », the VIP for « un groupe de 4 » at « yango + 50f », 700 F at least (V123): 900 F. A price given before keeps its grid.
     */
    @Test void aSharedRideSellsThreeSeatsAndAVipCarriesAGroupOfFour() {
        java.util.function.Function<String, PersistentQuoteService> selling = version ->
                new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                        new JdbcFareScheduleRepository(jdbc), version, (from, to) -> distance.get(), com.waka.geo.ServedAreas.LAUNCH, clock);
        Login login = login(contact);
        distance.set(new BigDecimal("4500"));
        GeoPoint akwa = point("4.0500", "9.7000"), bonapriso = point("4.0300", "9.6950");
        UUID key = UUID.randomUUID();
        assertEquals(760, selling.apply("launch-v7").create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 2, akwa, bonapriso).totalXaf());
        var now = selling.apply(com.waka.controls.AppControls.DEFAULT_FARES);
        var again = now.create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 2, akwa, bonapriso);
        assertTrue(again.idempotentReplay());
        assertEquals(List.of(760L, "launch-v7"), List.of(again.totalXaf(), again.fareVersion()), "the same order keeps its price");
        var seats = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 3, akwa, bonapriso);
        assertEquals(List.of(1740L, 580L, "launch-v11", "B06"), List.of(seats.totalXaf(), seats.placePriceXaf(), seats.fareVersion(), seats.bandCode()));
        var car = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 4, akwa, bonapriso);
        assertEquals(List.of(900L, "launch-v11"), List.of(car.totalXaf(), car.fareVersion()), "a group of four in the whole car");
        for (int people : new int[] { 0, 4, 5, 6 }) {
            assertFailure(QuoteException.Code.INVALID_REQUEST,
                    () -> now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, people, akwa, bonapriso));
        }
        for (int people : new int[] { 0, 5, 6 }) {
            assertFailure(QuoteException.Code.INVALID_REQUEST,
                    () -> now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, people, akwa, bonapriso));
        }
        assertFailure(QuoteException.Code.INVALID_REQUEST, () -> now.preview(5, akwa, bonapriso));
        assertEquals(List.of(1740L, 900L), List.of(now.preview(3, akwa, bonapriso).sharedXaf(), now.preview(3, akwa, bonapriso).vipXaf()));
        var four = now.preview(4, akwa, bonapriso);
        assertNull(four.sharedXaf(), "four seats are not for sale");
        assertEquals(900, four.vipXaf());
        distance.set(new BigDecimal("400"));
        var near = now.preview(1, point("4.0600", "9.7100"), point("4.0630", "9.7120"));
        assertEquals(List.of(300L, 700L), List.of(near.sharedXaf(), near.vipXaf()), "the least a seat and the whole car cost");
    }

    /** Founder, 16 December 2026: the whole car close to Yango, 950 F for 4.5 km; a price given before stays as it was. */
    @Test void theVipCloseToYangoPricesNewQuotesAndLeavesTheOlderOnesAlone() {
        java.util.function.Function<String, PersistentQuoteService> selling = version ->
                new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(enc, mac, "test-key", new SecureRandom()),
                        new JdbcFareScheduleRepository(jdbc), version, (from, to) -> distance.get(), point -> true, clock);
        var before = selling.apply("launch-v3");
        var now = selling.apply("launch-v4");
        Login login = login(contact);
        distance.set(new BigDecimal("4500"));
        UUID key = UUID.randomUUID();
        assertEquals(800, before.create(login.token, client, key, PersistentQuoteService.Mode.VIP, 1, origin, destination).totalXaf());
        var again = now.create(login.token, client, key, PersistentQuoteService.Mode.VIP, 1, origin, destination);
        assertTrue(again.idempotentReplay());
        assertEquals(800, again.totalXaf(), "the same order after the update keeps its price");
        assertEquals("launch-v3", again.fareVersion());

        // Just under three seats: the app still advises the whole car from three people.
        var three = now.preview(3, origin, destination);
        assertEquals(960, three.sharedXaf());
        assertEquals(950, three.vipXaf());
        assertEquals("launch-v4", three.fareVersion());
        for (int people : new int[] { 1, 4 }) {
            var vip = now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, people, origin, destination);
            assertEquals(950, vip.totalXaf(), "whatever the occupants");
            assertEquals(320, vip.placePriceXaf());
            assertEquals("launch-v4", vip.fareVersion());
        }
        assertEquals(320, now.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination).totalXaf());
    }

    @Test void sameKeySameRequestIsOneQuoteAndOneProviderCall() {
        Login login = login(contact);
        UUID key = UUID.randomUUID();
        var first = quotes.create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 2, origin, destination);
        distance.set(new BigDecimal("15000"));
        clock.advance(400);
        var again = quotes.create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 2, origin, destination);
        assertTrue(again.idempotentReplay());
        assertEquals(first.quoteId(), again.quoteId());
        assertEquals(first.totalXaf(), again.totalXaf(), "the stored price, not a new calculation");
        assertEquals(first.expiresAt(), again.expiresAt(), "a replay never extends the validity");
        assertEquals(1, providerCalls.get());
        assertFailure(QuoteException.Code.IDEMPOTENCY_KEY_REUSED,
                () -> quotes.create(login.token, client, key, PersistentQuoteService.Mode.SHARED, 3, origin, destination));
        assertFailure(QuoteException.Code.INVALID_REQUEST,
                () -> quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 5, origin, destination));
        assertFailure(QuoteException.Code.INVALID_REQUEST,
                () -> quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, origin));
    }

    /** One account cannot use up the day's maps allowance, shared by everybody, and stop the prices of the others. */
    @Test void oneAccountMeasuresALimitedNumberOfNewRoads() {
        Login login = login(contact);
        UUID kept = UUID.randomUUID();
        int before = providerCalls.get();
        quotes.create(login.token, client, kept, PersistentQuoteService.Mode.SHARED, 1, origin, away(0));
        for (int i = 1; i < PersistentQuoteService.ROADS_PER_TEN_MINUTES; i++) order(login, i);
        assertEquals(before + PersistentQuoteService.ROADS_PER_TEN_MINUTES, providerCalls.get());
        assertFailure(QuoteException.Code.TOO_MANY_REQUESTS, () -> order(login, 500));
        assertEquals(before + PersistentQuoteService.ROADS_PER_TEN_MINUTES, providerCalls.get(), "a refused quote costs no maps call");
        order(login, 0);
        assertEquals(before + PersistentQuoteService.ROADS_PER_TEN_MINUTES, providerCalls.get(), "a road already measured is still priced");
        quotes.preview(1, origin, away(900));
        for (int wave = 1; wave * PersistentQuoteService.ROADS_PER_TEN_MINUTES < PersistentQuoteService.ROADS_PER_DAY; wave++) {
            tenMinutes(login, kept);
            for (int i = 0; i < PersistentQuoteService.ROADS_PER_TEN_MINUTES; i++) order(login, 100 * wave + i);
        }
        tenMinutes(login, kept);
        assertFailure(QuoteException.Code.TOO_MANY_REQUESTS, () -> order(login, 600));
    }
    /** A bit more than ten minutes; the same command sent again keeps the session open and measures nothing. */
    private void tenMinutes(Login login, UUID kept) {
        for (int i = 0; i < 2; i++) {
            clock.advance(301);
            assertTrue(quotes.create(login.token, client, kept, PersistentQuoteService.Mode.SHARED, 1, origin, away(0)).idempotentReplay());
        }
    }
    private void order(Login login, int step) {
        quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, away(step));
    }
    /** Another point about {@code step} times 110 m from the destination: each step another neighbourhood. */
    private GeoPoint away(int step) {
        return new GeoPoint(destination.latitude().subtract(new BigDecimal(step).movePointLeft(3)), destination.longitude());
    }

    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): the road of a neighbourhood towards another is kept half a day for
     * everybody; the price is calculated again each time, and another neighbourhood is measured.
     */
    @Test void theNextClientOfTheSameNeighbourhoodCostsNoMapsCall() {
        Login login = login(contact);
        int before = providerCalls.get();
        var first = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination);
        GeoPoint nextDoor = new GeoPoint(origin.latitude().add(new BigDecimal("0.0002")), origin.longitude().add(new BigDecimal("0.0002")));
        assertEquals(PersistentQuoteService.neighbourhood(origin), PersistentQuoteService.neighbourhood(nextDoor), "about 30 m away");
        clock.advance(6 * 3600);
        login = login(contact);
        var neighbour = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, nextDoor, destination);
        assertEquals(before + 1, providerCalls.get(), "the same two neighbourhoods six hours later: no call");
        assertEquals(first.distanceMetres(), neighbour.distanceMetres());
        assertEquals(first.totalXaf(), neighbour.totalXaf());
        var vip = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.VIP, 1, nextDoor, destination);
        assertNotEquals(first.totalXaf(), vip.totalXaf(), "the price follows the request, only the road is kept");
        assertEquals(before + 1, providerCalls.get());
        quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, away(1));
        assertEquals(before + 2, providerCalls.get(), "110 m further: another neighbourhood, measured");
        clock.advance(PersistentQuoteService.ROAD_KEPT.toSeconds());
        login = login(contact);
        quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination);
        assertEquals(before + 3, providerCalls.get(), "after half a day the road is measured again");
    }

    @Test void pointsAreEncryptedAndBoundToTheirQuote() {
        Login login = login(contact);
        var quote = quotes.create(login.token, client, UUID.randomUUID(), PersistentQuoteService.Mode.SHARED, 1, origin, destination);
        byte[] stored = jdbc.queryForObject("SELECT points_cipher FROM quote WHERE gate_hash=? AND id=?", byte[].class,
                gate, quote.quoteId().toString());
        String raw = new String(stored, StandardCharsets.ISO_8859_1);
        assertFalse(raw.contains("3.848") || raw.contains("11.502"), "no clear coordinate in the database");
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
    private static void assertFailure(QuoteException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(QuoteException.class, operation::run).code());
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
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
