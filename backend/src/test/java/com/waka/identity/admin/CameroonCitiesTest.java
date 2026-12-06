package com.waka.identity.admin;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** Active clients by city: a voyage stop's free text only ever becomes a known town, never the text itself. */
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
}
