package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/** Founder, 20 December 2026 (« Bouton dans l'admin »): the two maps, by their names on the wire. */
class MapProviderTest {
    @Test void readsTheTwoNames() {
        assertEquals(MapProvider.GOOGLE, MapProvider.parse("google"));
        assertEquals(MapProvider.OUIMOON, MapProvider.parse("ouimoon"));
        assertEquals("google", MapProvider.GOOGLE.wire());
        assertEquals("ouimoon", MapProvider.OUIMOON.wire());
    }

    @Test void refusesAnyOtherName() {
        assertEquals("MAP_PROVIDER", assertThrows(IllegalArgumentException.class, () -> MapProvider.parse("mapbox")).getMessage());
        assertEquals("MAP_PROVIDER", assertThrows(IllegalArgumentException.class, () -> MapProvider.parse(null)).getMessage());
        assertEquals("MAP_PROVIDER", assertThrows(IllegalArgumentException.class, () -> MapProvider.parse("")).getMessage());
    }

    @Test void aScreenWithoutHeaderShowsOurMap() {
        assertEquals(MapProvider.OUIMOON, MapProvider.fromHeader(null));
        assertEquals(MapProvider.GOOGLE, MapProvider.fromHeader("google"));
        assertEquals(MapProvider.OUIMOON, MapProvider.fromHeader("ouimoon"));
    }

    @Test void theHeaderIsExact() {
        assertThrows(IllegalArgumentException.class, () -> MapProvider.fromHeader("Google"));
        assertThrows(IllegalArgumentException.class, () -> MapProvider.fromHeader(" google"));
        assertThrows(IllegalArgumentException.class, () -> MapProvider.fromHeader(""));
    }
}
