package com.waka.mobility.voyage;

import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Audit of 21 December 2026: the app's own rule of matching, now read by the server over every voyage. */
class VoyageSearchTest {
    private static final List<String> TRIP = List.of("Yaounde Mvan", "Édéa, gare routière", "Douala, Akwa");

    @Test void aTextOrTheSameTownInTheRightOrder() {
        assertArrayEquals(new int[] { 0, 2 }, VoyageSearch.section(TRIP, "Yaoundé", "douala"));
        assertArrayEquals(new int[] { 0, 2 }, VoyageSearch.section(TRIP, "yde", "DLA"));
        assertArrayEquals(new int[] { 1, 2 }, VoyageSearch.section(TRIP, "edea", "akwa"));
        assertArrayEquals(new int[] { 0, 1 }, VoyageSearch.section(TRIP, null, "gare routiere"));
        assertArrayEquals(new int[] { 0, 2 }, VoyageSearch.section(TRIP, null, null));
        assertArrayEquals(new int[] { 1, 2 }, VoyageSearch.section(TRIP, "Edéa", null));
        assertNull(VoyageSearch.section(TRIP, "Douala", null), "nobody boards at the last stop");
        assertNull(VoyageSearch.section(TRIP, "Douala", "Yaoundé"));
        assertNull(VoyageSearch.section(TRIP, "Yaoundé", "Kribi"));
        assertNull(VoyageSearch.section(TRIP, "Yaoundé Biyem-Assi", "Douala"), "a precise place is not the whole town");
    }

    @Test void aCursorIsReadBackExactlyOrRefused() {
        var cursor = new VoyageSearch.Cursor(Instant.parse("2026-12-23T07:00:00.123456Z"), UUID.randomUUID());
        assertEquals(cursor, VoyageSearch.Cursor.read(cursor.text()));
        for (String text : new String[] { null, "", "1", "1_x", "-1_" + UUID.randomUUID(), "1_" + UUID.randomUUID() + "0" }) {
            assertEquals(VoyageException.Code.INVALID_REQUEST, assertThrows(VoyageException.class, () -> VoyageSearch.Cursor.read(text)).code());
        }
    }
}
