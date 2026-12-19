package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.sun.net.httpserver.HttpServer;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import java.math.BigDecimal;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** Real local HTTP against a stand-in of Mapbox Directions (no call leaves the machine). */
class MapboxRoutesProviderTest {
    private static final String TOKEN = "pk." + "a".repeat(60) + "." + "b".repeat(22);
    private static final GeoPoint AKWA = new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7085"));
    private static final GeoPoint BONAPRISO = new GeoPoint(new BigDecimal("4.0350"), new BigDecimal("9.6930"));
    private HttpServer server;
    private MapboxRoutesProvider provider;
    private final List<String> seen = new CopyOnWriteArrayList<>();
    private volatile String answer = "{}";
    private volatile int code = 200;

    @BeforeEach void start() throws Exception {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/", exchange -> {
            seen.add(exchange.getRequestMethod() + " " + exchange.getRequestURI());
            byte[] out = answer.getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(code, out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
        provider = provider(MapboxRoutesProvider.DAILY_LIMIT);
    }
    @AfterEach void stop() { server.stop(0); }

    private MapboxRoutesProvider provider(int limit) {
        return new MapboxRoutesProvider(URI.create("http://127.0.0.1:" + server.getAddress().getPort()), TOKEN, Clock.systemUTC(), limit);
    }
    private static String route(String fields) { return "{\"code\":\"Ok\",\"routes\":[{" + fields + "}]}"; }

    @Test void asksTheDrivingRoadLongitudeFirstAndNeverTheManoeuvres() throws Exception {
        answer = route("\"distance\":3412.4,\"duration\":611.2,\"geometry\":\"_p~iF~ps|U_ulLnnqC\"");
        var road = provider.roadRoute(AKWA, BONAPRISO);
        assertEquals(new BigDecimal(3412), road.metres());
        assertEquals("_p~iF~ps|U_ulLnnqC", road.path());
        assertEquals(1, seen.size(), "one call for both");
        assertTrue(seen.getFirst().startsWith("GET /directions/v5/mapbox/driving/9.7085,4.0511;9.693,4.035?"), seen.getFirst());
        assertTrue(seen.getFirst().contains("steps=false") && seen.getFirst().contains("geometries=polyline&overview=full"), "in town, every bend");
        assertEquals(612, provider.pickupSeconds(AKWA, BONAPRISO), "a started second counts");
        assertTrue(seen.getLast().contains("overview=false"));
        assertEquals("_p~iF~ps|U_ulLnnqC", provider.encodedPath(List.of(AKWA, BONAPRISO, AKWA)));
        assertTrue(seen.getLast().contains("/9.7085,4.0511;9.693,4.035;9.7085,4.0511?"));
        provider.roadRoute(AKWA, new GeoPoint(new BigDecimal("3.8667"), new BigDecimal("11.5167")));
        assertTrue(seen.getLast().contains("overview=simplified"), "between two towns, a few points");
    }

    @Test void noRoadIsNullAndABadShapeNeverBlocksThePrice() throws Exception {
        for (String none : List.of("NoRoute", "NoSegment")) {
            answer = "{\"code\":\"" + none + "\",\"routes\":[]}";
            assertNull(provider.roadDistanceMetres(AKWA, BONAPRISO));
            assertNull(provider.encodedPath(List.of(AKWA, BONAPRISO)));
        }
        answer = route("\"distance\":0,\"duration\":0,\"geometry\":\"bad shape\"");
        assertEquals(new BigDecimal(0), provider.roadRoute(AKWA, AKWA).metres());
        assertNull(provider.roadRoute(AKWA, AKWA).path());
        assertThrows(RouteUnavailableException.class, () -> provider.encodedPath(List.of(AKWA, BONAPRISO)));
        assertThrows(IllegalArgumentException.class, () -> provider.encodedPath(List.of(AKWA)));
    }

    @Test void anythingElseIsUnavailableNeverAGuess() {
        for (String bad : List.of("{}", "[]", "not json", "{\"code\":\"Ok\",\"routes\":[]}", "{\"code\":\"InvalidInput\"}",
                route("\"distance\":-1,\"duration\":5"), route("\"distance\":\"12\",\"duration\":5"), route("\"distance\":12"),
                route("\"distance\":1e99,\"duration\":5"))) {
            answer = bad;
            assertThrows(RouteUnavailableException.class, () -> provider.roadDistanceMetres(AKWA, BONAPRISO), bad);
        }
        answer = route("\"distance\":12,\"duration\":5");
        for (int refused : new int[] {401, 403, 429, 500}) {
            code = refused;
            assertThrows(RouteUnavailableException.class, () -> provider.roadDistanceMetres(AKWA, BONAPRISO));
        }
    }

    @Test void noCallLeavesOnceTheDailyAllowanceIsSpentAndTheMonthStaysFree() throws Exception {
        answer = route("\"distance\":12,\"duration\":5");
        var limited = provider(5);
        List<MapsUsage.Kind> counted = new CopyOnWriteArrayList<>();
        limited.countInto(counted::add);
        assertTrue(limited.spare());
        for (int i = 0; i < 3; i++) limited.roadDistanceMetres(AKWA, BONAPRISO);
        assertFalse(limited.spare(), "60 % spent: the rest is for the prices");
        limited.pickupSeconds(AKWA, BONAPRISO);
        limited.pickupSeconds(AKWA, BONAPRISO);
        assertThrows(RouteUnavailableException.class, () -> limited.roadDistanceMetres(AKWA, BONAPRISO));
        assertEquals(5, seen.size(), "the sixth call never left");
        assertEquals(MapsUsage.Kind.ROUTE_REFUSED, counted.getLast());
        assertTrue(31 * MapboxRoutesProvider.DAILY_LIMIT <= 100_000, "Mapbox bills nothing up to 100 000 calls a month");
    }

    /** Founder, 19 December 2026 (« Les 4 corrections »): what an earlier run spent today counts, and each call says where the day stands. */
    @Test void aRestartNeverGivesANewAllowanceAndEachCallSaysWhereTheDayStands() throws Exception {
        answer = route("\"distance\":12,\"duration\":5");
        var limited = provider(5);
        List<String> told = new CopyOnWriteArrayList<>();
        limited.countInto(new MapsUsage() {
            @Override public void counted(Kind kind) { }
            @Override public int usedToday(Service service, java.time.LocalDate day) { return service == Service.MAPBOX_ROUTES ? 3 : 0; }
            @Override public void spent(Service service, java.time.LocalDate day, int used, int limit) { told.add(service.code() + " " + used + "/" + limit); }
        });
        limited.roadDistanceMetres(AKWA, BONAPRISO);
        limited.pickupSeconds(AKWA, BONAPRISO);
        assertThrows(RouteUnavailableException.class, () -> limited.roadDistanceMetres(AKWA, BONAPRISO));
        assertEquals(2, seen.size(), "3 spent before the restart: 2 left of 5");
        assertEquals(List.of("mapbox_routes 4/5", "mapbox_routes 5/5", "mapbox_routes 5/5"), told, "the refusal is told too");
        var unreadable = provider(2);
        unreadable.countInto(new MapsUsage() {
            @Override public void counted(Kind kind) { }
            @Override public int usedToday(Service service, java.time.LocalDate day) { throw new IllegalStateException("base"); }
        });
        assertEquals(new BigDecimal(12), unreadable.roadDistanceMetres(AKWA, BONAPRISO), "a count that cannot be read never stops the prices");
    }

    /** Review, 19 December 2026: a database that answers late is asked again, and what it says still counts. */
    @Test void aCountNotReadIsAskedAgainAtTheNextCall() throws Exception {
        answer = route("\"distance\":12,\"duration\":5");
        var limited = provider(6);
        var asked = new java.util.concurrent.atomic.AtomicInteger();
        limited.countInto(new MapsUsage() {
            @Override public void counted(Kind kind) { }
            @Override public int usedToday(Service service, java.time.LocalDate day) {
                if (asked.incrementAndGet() == 1) throw new IllegalStateException("base");
                return 4;
            }
        });
        limited.pickupSeconds(AKWA, BONAPRISO);
        limited.pickupSeconds(AKWA, BONAPRISO);
        limited.pickupSeconds(AKWA, BONAPRISO);
        assertThrows(RouteUnavailableException.class, () -> limited.pickupSeconds(AKWA, BONAPRISO));
        assertEquals(2, asked.get(), "asked again once, then never during the day");
        assertEquals(3, seen.size(), "1 before the answer, then 4 counted elsewhere: 6 reached at the third call");
    }

    /** Review, 19 December 2026: prices stop at 90 % of the day; the last tenth is kept for the rides under way. */
    @Test void theLastTenthOfTheDayIsKeptForTheRidesUnderWay() throws Exception {
        answer = route("\"distance\":12,\"duration\":5");
        var limited = provider(10);
        for (int i = 0; i < 9; i++) limited.roadDistanceMetres(AKWA, BONAPRISO);
        assertThrows(RouteUnavailableException.class, () -> limited.roadDistanceMetres(AKWA, BONAPRISO), "the tenth price waits for tomorrow");
        assertEquals(Integer.valueOf(5), limited.pickupSeconds(AKWA, BONAPRISO), "a ride under way still gets its time");
        assertThrows(RouteUnavailableException.class, () -> limited.pickupSeconds(AKWA, BONAPRISO));
        assertEquals(10, seen.size());
    }

    @Test void onlyMapboxOrALocalStandInAndAPublicTokenThatIsNeverPrinted() {
        assertThrows(IllegalArgumentException.class, () -> new MapboxRoutesProvider(URI.create("https://evil.example"), TOKEN, Clock.systemUTC(), 1));
        for (String bad : List.of("short", "sk." + TOKEN.substring(3), TOKEN + "&x=1", "")) {
            assertThrows(IllegalArgumentException.class, () -> new MapboxRoutesProvider(bad), bad);
        }
        assertFalse(new MapboxRoutesProvider(TOKEN).toString().contains(TOKEN));
        code = 401;
        var error = assertThrows(RouteUnavailableException.class, () -> provider.roadDistanceMetres(AKWA, BONAPRISO));
        assertFalse(String.valueOf(error).contains(TOKEN) || error.getCause() != null);
    }
}
