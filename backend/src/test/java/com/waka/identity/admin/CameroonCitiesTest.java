package com.waka.identity.admin;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Active clients by city: a voyage stop's free text only ever becomes a known town, never the text itself. Connections
 * by town (founder, 7 December 2026): the towns a phone may send, and where a point is.
 */
class CameroonCitiesTest {
    @Test void aStopTypedByADriverIsMatchedToItsTown() {
        assertEquals("DOUALA", CameroonCities.code("Douala, Akwa"));
        assertEquals("YAOUNDE", CameroonCities.code("Yaoundé (Mvan)"));
        assertEquals("YAOUNDE", CameroonCities.code("YAOUNDE"));
        assertEquals("DOUALA", CameroonCities.code("gare routière de Douala"));
        assertEquals("EDEA", CameroonCities.code("Édéa"));
        assertEquals("NGAOUNDERE", CameroonCities.code("Ngaoundéré centre"));
        assertEquals("BUEA", CameroonCities.code("Buea"));
    }

    @Test void anythingElseStaysOtherOrUnknown() {
        assertEquals(CameroonCities.OTHER, CameroonCities.code("Mfou"));
        assertEquals(CameroonCities.OTHER, CameroonCities.code("   "));
        assertEquals(CameroonCities.OTHER, CameroonCities.code("<script>alert(1)</script>"));
        assertEquals(CameroonCities.OTHER, CameroonCities.code("Doualaville"), "a word must match whole");
        assertEquals(CameroonCities.UNKNOWN, CameroonCities.code(null));
    }

    @Test void labelsAreReadable() {
        assertEquals("Yaoundé", CameroonCities.label("YAOUNDE"));
        assertEquals("Édéa", CameroonCities.label("EDEA"));
        assertEquals("Autre ville", CameroonCities.label(CameroonCities.OTHER));
        assertEquals("Ville non connue", CameroonCities.label(CameroonCities.UNKNOWN));
        assertEquals("Ville non connue", CameroonCities.label(null));
        assertEquals("Mokolo", CameroonCities.label("MOKOLO"), "a served city outside the list keeps a readable form");
        for (var city : CameroonCities.CITIES) {
            assertTrue(city.code().matches("[A-Z]{3,12}"), "fits quote.city_code: " + city.code());
            assertEquals(city.code(), CameroonCities.code(city.label()), "each label is recognised: " + city.label());
        }
    }

    @Test void theNearestCentreWithinItsRadiusElsewhereInCameroonNothingAbroad() {
        assertEquals("YAOUNDE", CameroonCities.nearest(3.8667, 11.5167));
        assertEquals("YAOUNDE", CameroonCities.nearest(3.83, 11.62), "Nkoabang side, about 13 km out");
        assertEquals("DOUALA", CameroonCities.nearest(4.0511, 9.7085), "Akwa");
        assertEquals("LIMBE", CameroonCities.nearest(4.02, 9.21));
        assertEquals("BUEA", CameroonCities.nearest(4.15, 9.24), "15 km from Limbé: the nearest wins");
        assertEquals("MBALMAYO", CameroonCities.nearest(3.52, 11.50));
        assertEquals(CameroonCities.OTHER, CameroonCities.nearest(4.5, 12.5), "between towns");
        assertNull(CameroonCities.nearest(48.8566, 2.3522), "Paris");
        assertNull(CameroonCities.nearest(1.4, 11.5));
        assertNull(CameroonCities.nearest(Double.NaN, 11.5));
        assertTrue(CameroonCities.reportable("KUMBO"));
        assertTrue(CameroonCities.reportable(CameroonCities.OTHER));
        assertFalse(CameroonCities.reportable(CameroonCities.UNKNOWN));
        assertFalse(CameroonCities.reportable("douala"));
        assertFalse(CameroonCities.reportable(null));
    }

    @Test void everyCentreIsInCameroonAndNoTwoTownsOverlapTheirCentres() {
        for (CameroonCities.City city : CameroonCities.CITIES) {
            assertTrue(CameroonCities.inCameroon(city.lat(), city.lng()), city.code());
            assertEquals(city.code(), CameroonCities.nearest(city.lat(), city.lng()), "a centre is in its own town: " + city.code());
            assertTrue(city.code().matches("[A-Z]{2,16}"), city.code());
        }
    }

    /** The phone keeps the same list: what it sends is what the server knows, and both find the same town. */
    @Test void thePhoneHasTheSameTowns() throws Exception {
        Path dart = Path.of("..", "apps", "mobile", "lib", "features", "home", "data", "connection_zone.dart");
        assumeTrue(Files.exists(dart), "the app is beside the server");
        var line = Pattern.compile("[(]'([A-Z]+)', ([0-9.]+), ([0-9.]+), ([0-9]+)[)],");
        List<String> phone = new ArrayList<>(), server = new ArrayList<>();
        for (String text : Files.readAllLines(dart)) {
            var m = line.matcher(text.strip());
            if (m.matches()) phone.add(m.group(1) + " " + Double.parseDouble(m.group(2)) + " " + Double.parseDouble(m.group(3)) + " " + m.group(4));
        }
        for (CameroonCities.City city : CameroonCities.CITIES) server.add(city.code() + " " + city.lat() + " " + city.lng() + " " + city.radiusKm());
        assertEquals(server, phone);
    }
}
