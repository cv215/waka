package com.waka.identity.api;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.web.server.ResponseStatusException;

/** Founder, 20 December 2026: the screen says which map it shows; Google's lines and places go only to a Google map. */
class MapScreenHeaderTest {
    private static MockHttpServletRequest request(String... values) {
        var request = new MockHttpServletRequest("GET", "/api/v1/rides/x/driver-way");
        for (String value : values) request.addHeader("X-Ouimoon-Carte", value);
        return request;
    }

    @Test void readsTheScreen() {
        assertEquals(MapProvider.OUIMOON, MeRequestReader.mapScreen(request()), "an older app: our map");
        assertEquals(MapProvider.GOOGLE, MeRequestReader.mapScreen(request("google")));
        assertEquals(MapProvider.OUIMOON, MeRequestReader.mapScreen(request("ouimoon")));
    }

    @Test void oneExactValue() {
        for (String[] bad : new String[][] { { "google", "ouimoon" }, { "mapbox" }, { "Google" }, { "" } }) {
            assertEquals(400, assertThrows(ResponseStatusException.class, () -> MeRequestReader.mapScreen(request(bad))).getStatusCode().value());
        }
    }

    @Test void theScreenLastsTheRequest() throws Exception {
        var seen = new AtomicReference<MapProvider>();
        var response = new MockHttpServletResponse();
        new MapScreenFilter().doFilter(request("google"), response, (req, res) -> seen.set(MapScreen.current()));
        assertEquals(MapProvider.GOOGLE, seen.get());
        assertEquals(MapProvider.OUIMOON, MapScreen.current(), "gone with the request");
        assertEquals(200, response.getStatus());
    }

    @Test void aWrongScreenIsRefusedBeforeAnything() throws Exception {
        var seen = new AtomicReference<MapProvider>();
        var response = new MockHttpServletResponse();
        new MapScreenFilter().doFilter(request("mapbox"), response, (req, res) -> seen.set(MapScreen.current()));
        assertNull(seen.get());
        assertEquals(400, response.getStatus());
    }
}
