package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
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

/** Real local HTTP against a stand-in of the IGN Géoplateforme search; no call leaves the machine. */
class IgnPlacesProviderTest {
    private static final GeoPoint LILLE = new GeoPoint(new BigDecimal("50.6365"), new BigDecimal("3.0635"));
    private final String session = UUID.randomUUID().toString();
    private HttpServer server;
    private final List<String> seen = new CopyOnWriteArrayList<>();
    private volatile String answer = "{}";
    private volatile int code = 200;

    @BeforeEach void start() throws Exception {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/", exchange -> {
            seen.add(exchange.getRequestMethod() + " " + exchange.getRequestURI().getRawPath() + "?" + exchange.getRequestURI().getRawQuery());
            byte[] out = answer.getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(code, out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
    }
    @AfterEach void stop() { server.stop(0); }

    private IgnPlacesProvider provider(int limit) {
        return new IgnPlacesProvider(URI.create("http://127.0.0.1:" + server.getAddress().getPort()), ServedAreas.NORD, Clock.systemUTC(), limit);
    }

    private static String feature(String type, double lon, double lat, String properties) {
        return "{\"type\":\"Feature\",\"geometry\":{\"type\":\"Point\",\"coordinates\":[" + lon + "," + lat + "]},\"properties\":{\"_type\":\""
                + type + "\"," + properties + "}}";
    }

    @Test void addressesAndPlacesOfTheNordOnlyTheClosestFirstAtMostFive() throws Exception {
        StringBuilder many = new StringBuilder("{\"type\":\"FeatureCollection\",\"features\":[")
                .append(feature("poi", 3.070894, 50.637117, "\"name\":[\"Gare Lille Flandres\"],\"toponym\":\"Gare Lille Flandres\",\"city\":[\"Lille\"],\"postcode\":[\"59000\"]"))
                .append(',').append(feature("address", 3.164275, 50.695571, "\"label\":\"12 Place de la Gare 59100 Roubaix\",\"name\":\"12 Place de la Gare\",\"postcode\":\"59100\",\"city\":\"Roubaix\""))
                // Same name and town again: shown once.
                .append(',').append(feature("poi", 3.072557, 50.634978, "\"name\":[\"Gare Lille Flandres\"],\"toponym\":\"Gare Lille Flandres\",\"city\":[\"Lille\"],\"postcode\":[\"59000\"]"))
                // Far from the served Nord (Rue, in the Somme; Paris): left out.
                .append(',').append(feature("poi", 1.675872, 50.273129, "\"toponym\":\"Gare de Rue\",\"city\":[\"Rue\"]"))
                .append(',').append(feature("address", 2.3522, 48.8566, "\"name\":\"Rue de Rivoli\",\"city\":\"Paris\""));
        for (int i = 0; i < 6; i++) {
            many.append(',').append(feature("address", 3.06 + i / 1000.0, 50.63, "\"name\":\"" + i + " Rue Nationale\",\"postcode\":\"59000\",\"city\":\"Lille\""));
        }
        answer = many.append("]}").toString();
        var list = provider(10).suggestions("  Gare Lille ", session, LILLE);
        assertEquals(5, list.size());
        assertEquals("Gare Lille Flandres", list.get(0).mainText());
        assertEquals("Lille 59000", list.get(0).secondaryText());
        assertEquals("fr_50637117_3070894", list.get(0).placeId());
        assertEquals("12 Place de la Gare", list.get(1).mainText());
        assertEquals("59100 Roubaix", list.get(1).secondaryText());
        assertTrue(list.stream().noneMatch(s -> s.mainText().contains("Rue de Rivoli") || s.mainText().contains("Gare de Rue")));
        String asked = seen.getFirst();
        assertTrue(asked.startsWith("GET /geocodage/search?index=address,poi&limit=15&q=Gare+Lille&lat=50.6365&lon=3.0635"), asked);
    }

    @Test void theChosenPlaceIsTheOneItsSuggestionCarriedWithoutAnyCall() throws Exception {
        var places = provider(10);
        assertEquals(new GeoPoint(new BigDecimal("50.637117"), new BigDecimal("3.070894")), places.location("fr_50637117_3070894", session));
        assertNull(places.location("fr_03848000_11502000", session), "a point in Cameroon is not the Nord's");
        assertNull(places.location("fr_48856600_2352200", session), "Paris is not served");
        assertNull(places.location("ChIJplace0001", session), "another search's place");
        assertThrows(IllegalArgumentException.class, () -> places.location("fr_1", session));
        assertTrue(seen.isEmpty());
    }

    @Test void aRefusalABadAnswerOrTheDaysAllowanceSaySoInsteadOfInventing() throws Exception {
        code = 503;
        assertThrows(PlacesProvider.PlacesUnavailableException.class, () -> provider(10).suggestions("Lille", session, LILLE));
        code = 200; answer = "[1,2]";
        assertThrows(PlacesProvider.PlacesUnavailableException.class, () -> provider(10).suggestions("Lille", session, LILLE));
        answer = "{\"features\":[]}";
        var once = provider(1);
        assertTrue(once.suggestions("Lille", session, LILLE).isEmpty());
        assertThrows(PlacesProvider.PlacesUnavailableException.class, () -> once.suggestions("Lille", session, LILLE));
        assertThrows(IllegalArgumentException.class, () -> once.suggestions("L", session, LILLE));
        assertThrows(IllegalArgumentException.class, () -> once.suggestions("Lille", "court", LILLE));
    }

    @Test void onlyTheGeoplateformeOrThisMachine() {
        assertThrows(IllegalArgumentException.class, () -> new IgnPlacesProvider(URI.create("https://exemple.org"), ServedAreas.NORD, Clock.systemUTC(), 10));
        assertEquals("IgnPlacesProvider[REDACTED]", new IgnPlacesProvider(ServedAreas.NORD).toString());
    }
}
