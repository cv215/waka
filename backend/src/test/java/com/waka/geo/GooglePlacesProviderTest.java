package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.sun.net.httpserver.HttpServer;
import java.math.BigDecimal;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** Real local HTTP against a stand-in of the Google Places API (New); no call leaves the machine. */
class GooglePlacesProviderTest {
    private static final String KEY = "AIzaTestKey0123456789abcdefghijklmnopq";
    private static final GeoPoint YAOUNDE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private final String session = UUID.randomUUID().toString();
    private HttpServer server;
    private GooglePlacesProvider provider;
    private final List<String> seen = new CopyOnWriteArrayList<>();
    private volatile String answer = "{}";
    private volatile int code = 200;

    @BeforeEach void start() throws Exception {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/", exchange -> {
            String body = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
            seen.add(exchange.getRequestMethod() + " " + exchange.getRequestURI() + " key="
                    + exchange.getRequestHeaders().getFirst("X-Goog-Api-Key") + " mask="
                    + exchange.getRequestHeaders().getFirst("X-Goog-FieldMask") + " " + body);
            byte[] out = answer.getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(code, out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
        provider = new GooglePlacesProvider(URI.create("http://127.0.0.1:" + server.getAddress().getPort()), KEY, YAOUNDE, 20_000,
                Clock.systemUTC(), 300);
    }
    @AfterEach void stop() { server.stop(0); }

    @Test void suggestionsAreLimitedToCameroonBiasedToTheCityAndAtMostFive() throws Exception {
        StringBuilder many = new StringBuilder("{\"suggestions\":[{\"queryPrediction\":{\"text\":{\"text\":\"mokolo\"}}}");
        for (int i = 0; i < 7; i++) {
            many.append(",{\"placePrediction\":{\"placeId\":\"ChIJplace000").append(i).append("\",\"text\":{\"text\":\"Marche Mokolo, Yaounde\"},")
                    .append("\"structuredFormat\":{\"mainText\":{\"text\":\"Marche Mokolo\"},\"secondaryText\":{\"text\":\"Yaounde, Cameroun\"}}}}");
        }
        answer = many.append("]}").toString();
        var list = provider.suggestions("  Mokolo ", session);
        assertEquals(5, list.size());
        assertEquals("ChIJplace0000", list.getFirst().placeId());
        assertEquals("Marche Mokolo", list.getFirst().mainText());
        assertEquals("Yaounde, Cameroun", list.getFirst().secondaryText());
        String call = seen.getFirst();
        assertTrue(call.startsWith("POST /v1/places:autocomplete key=" + KEY + " "));
        assertTrue(call.contains("\"input\":\"Mokolo\"") && call.contains("\"includedRegionCodes\":[\"cm\"]")
                && call.contains("\"languageCode\":\"fr\"") && call.contains("\"sessionToken\":\"" + session + "\"")
                && call.contains("\"radius\":20000") && call.contains("\"latitude\":3.848"), call);
        answer = "{}";
        assertTrue(provider.suggestions("zzzz", session).isEmpty(), "nothing matches");
        // Founder, 11 December 2026: every city of Cameroon; the phone's point (here Douala) guides the search.
        provider.suggestions("Akwa", session, new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7679")));
        String douala = seen.getLast();
        assertTrue(douala.contains("\"latitude\":4.0511") && douala.contains("\"longitude\":9.7679")
                && douala.contains("\"includedRegionCodes\":[\"cm\"]"), douala);
        // Founder, 18 December 2026: a phone in the Nord searches France and Belgium around it.
        provider.suggestions("Gare", session, new GeoPoint(new BigDecimal("50.6292"), new BigDecimal("3.0573")));
        String lille = seen.getLast();
        assertTrue(lille.contains("\"latitude\":50.6292") && lille.contains("\"includedRegionCodes\":[\"fr\",\"be\"]"), lille);
    }

    /** Founder, 15 December 2026: « Carrefour Warda, Yaoundé » that Google places in Douala is no longer offered. */
    @Test void aPlaceGoogleSitsMoreThanFortyKilometresAwayIsNotOffered() throws Exception {
        answer = "{\"suggestions\":["
                + "{\"placePrediction\":{\"placeId\":\"ChIJnearby0001\",\"distanceMeters\":1500,\"text\":{\"text\":\"Carrefour Warda\"}}},"
                + "{\"placePrediction\":{\"placeId\":\"ChIJdouala0002\",\"distanceMeters\":230400,\"text\":{\"text\":\"Carrefour Warda, Yaounde\"}}},"
                + "{\"placePrediction\":{\"placeId\":\"ChIJborder0003\",\"distanceMeters\":40000,\"text\":{\"text\":\"Soa\"}}},"
                + "{\"placePrediction\":{\"placeId\":\"ChIJbeyond0004\",\"distanceMeters\":40001,\"text\":{\"text\":\"Obala\"}}},"
                + "{\"placePrediction\":{\"placeId\":\"ChIJnodist0005\",\"text\":{\"text\":\"Route de Soa\"}}}]}";
        var near = new GeoPoint(new BigDecimal("3.8742"), new BigDecimal("11.5121"));
        var list = provider.suggestions("Warda", session, near);
        assertEquals(List.of("ChIJnearby0001", "ChIJborder0003", "ChIJnodist0005"), list.stream().map(GooglePlacesProvider.Suggestion::placeId).toList());
        String call = seen.getLast();
        assertTrue(call.contains("\"origin\":{") && call.contains("\"latitude\":3.8742") && call.contains("\"longitude\":11.5121"), call);
        assertEquals(1, seen.size(), "one call, no extra request to measure");
        // Without a point nobody knows where the client is: nothing is hidden and no origin is sent.
        var all = provider.suggestions("Warda", session);
        assertEquals(5, all.size());
        assertFalse(seen.getLast().contains("\"origin\""), seen.getLast());
    }

    @Test void locationAsksOnlyThePointAndKeepsSixDecimals() throws Exception {
        answer = "{\"location\":{\"latitude\":3.87654321,\"longitude\":11.51234567}}";
        GeoPoint point = provider.location("ChIJplace0000", session);
        assertEquals(new BigDecimal("3.876543"), point.latitude());
        assertEquals(new BigDecimal("11.512346"), point.longitude());
        String call = seen.getFirst();
        assertTrue(call.startsWith("GET /v1/places/ChIJplace0000?languageCode=fr&sessionToken=" + session + " key=" + KEY + " mask=location "), call);
        answer = "{}";
        assertNull(provider.location("ChIJplace0000", session));
    }

    @Test void badInputNeverReachesGoogleAndBadAnswersAreUnavailable() {
        assertThrows(IllegalArgumentException.class, () -> provider.suggestions("a", session));
        assertThrows(IllegalArgumentException.class, () -> provider.suggestions("x".repeat(101), session));
        assertThrows(IllegalArgumentException.class, () -> provider.suggestions("Mokolo", "short"));
        assertThrows(IllegalArgumentException.class, () -> provider.location("../../evil?x=1", session));
        assertTrue(seen.isEmpty());
        for (String bad : List.of("{\"suggestions\":{}}", "{\"suggestions\":[{\"placePrediction\":{\"placeId\":\"x\"}}]}", "[]", "nope")) {
            answer = bad;
            assertThrows(GooglePlacesProvider.PlacesUnavailableException.class, () -> provider.suggestions("Mokolo", session), bad);
        }
        answer = "{\"location\":{\"latitude\":\"3.8\",\"longitude\":11.5}}";
        assertThrows(GooglePlacesProvider.PlacesUnavailableException.class, () -> provider.location("ChIJplace0000", session));
        code = 403;
        answer = "{}";
        assertThrows(GooglePlacesProvider.PlacesUnavailableException.class, () -> provider.suggestions("Mokolo", session));
    }

    @Test void dailyAllowanceStopsCallsAndTheKeyIsNeverPrinted() throws Exception {
        var limited = new GooglePlacesProvider(URI.create("http://127.0.0.1:" + server.getAddress().getPort()), KEY, YAOUNDE, 20_000,
                Clock.systemUTC(), 2);
        java.util.List<MapsUsage.Kind> counted = new java.util.concurrent.CopyOnWriteArrayList<>();
        limited.countInto(counted::add);
        limited.suggestions("Mokolo", session);
        answer = "{\"location\":{\"latitude\":3.87,\"longitude\":11.51}}";
        limited.location("ChIJplace0000", session);
        assertThrows(GooglePlacesProvider.PlacesUnavailableException.class, () -> limited.suggestions("Mokolo", session));
        assertEquals(2, seen.size());
        // Cost audit (11 December 2026): each call counted by kind, and the refusal too; a failing counter never stops a call.
        assertEquals(java.util.List.of(MapsUsage.Kind.PLACE_SUGGEST, MapsUsage.Kind.PLACE_DETAILS, MapsUsage.Kind.PLACE_REFUSED), counted);
        provider.countInto(kind -> { throw new IllegalStateException("counter down"); });
        answer = "{\"suggestions\":[]}";
        assertTrue(provider.suggestions("Mokolo", session).isEmpty());
        assertFalse(limited.toString().contains(KEY));
        assertThrows(IllegalArgumentException.class, () -> new GooglePlacesProvider(URI.create("https://evil.example"), KEY, YAOUNDE, 20_000,
                Clock.systemUTC(), 300));
    }
}
