package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/** Founder, 20 December 2026: the map the screen of the request shows; without a word from it, ours. */
class MapScreenTest {
    @Test void withoutAWordOurMap() { assertEquals(MapProvider.OUIMOON, MapScreen.current()); }

    @Test void theScreenOfTheRequestThenBackToOurs() {
        assertEquals(MapProvider.GOOGLE, MapScreen.showing(MapProvider.GOOGLE, MapScreen::current));
        assertEquals(MapProvider.OUIMOON, MapScreen.current());
        assertEquals(MapProvider.OUIMOON, MapScreen.showing(MapProvider.GOOGLE, () -> MapScreen.showing(MapProvider.OUIMOON, MapScreen::current)));
        assertThrows(IllegalStateException.class, () -> MapScreen.showing(MapProvider.GOOGLE, () -> { throw new IllegalStateException(); }));
        assertEquals(MapProvider.OUIMOON, MapScreen.current(), "a failure never leaves Google behind");
    }
}
