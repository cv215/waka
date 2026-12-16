package com.waka.geo;

import static org.junit.jupiter.api.Assertions.*;

import java.io.ByteArrayInputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.util.List;
import org.junit.jupiter.api.Test;

class OwnPlacesProviderTest {
    private static final String SESSION = "session-0123456789abcdef";
    private static final GeoPoint YAOUNDE = point("3.866", "11.517"), DOUALA = point("4.048", "9.704");
    private static final OwnPlacesProvider REAL = new OwnPlacesProvider(YAOUNDE);

    private static GeoPoint point(String latitude, String longitude) { return new GeoPoint(new BigDecimal(latitude), new BigDecimal(longitude)); }
    private static double metres(GeoPoint a, GeoPoint b) {
        return Math.hypot(a.latitude().subtract(b.latitude()).doubleValue() * 111_000, a.longitude().subtract(b.longitude()).doubleValue() * 110_700);
    }

    /** The first answer must be the right place, on the ground and not only by its name. */
    private static void finds(String typed, GeoPoint near, String latitude, String longitude, int within) {
        var list = REAL.suggestions(typed, SESSION, near);
        assertFalse(list.isEmpty(), typed);
        var at = REAL.location(list.getFirst().placeId(), SESSION);
        double gap = metres(at, point(latitude, longitude));
        assertTrue(gap <= within, typed + " -> " + list.stream().map(s -> s.mainText() + " (" + s.secondaryText() + ")").toList() + " at " + Math.round(gap) + " m");
    }

    @Test void knowsTheUsualPlacesOfYaoundeAndDouala() {
        finds("poste centrale", YAOUNDE, "3.8609", "11.5206", 300);
        finds("carrefour warda", YAOUNDE, "3.8718", "11.5147", 700);
        finds("bastos", YAOUNDE, "3.8940", "11.5109", 1200);
        finds("mokolo", YAOUNDE, "3.8745", "11.4990", 1200);
        finds("chu", YAOUNDE, "3.8638", "11.4961", 400);
        finds("biyem assi", YAOUNDE, "3.8403", "11.4868", 1500);
        finds("stade omnisports", YAOUNDE, "3.8847", "11.5416", 500);
        finds("marché ekounou", YAOUNDE, "3.8454", "11.5415", 400);
        finds("hopital general", YAOUNDE, "3.9070", "11.5410", 900);
        finds("hopital laquintinie", DOUALA, "4.0468", "9.7023", 400);
        finds("ndokoti", DOUALA, "4.0434", "9.7437", 600);
        finds("bonamoussadi", DOUALA, "4.0943", "9.7394", 1200);
        finds("rond point deido", DOUALA, "4.0641", "9.7068", 800);
        finds("akwa palace", DOUALA, "4.0501", "9.6955", 300);
        finds("aeroport", DOUALA, "4.0130", "9.7190", 1800);
    }

    @Test void forgivesAccentsSpellingAndEnglish() {
        finds("BIYEMASSI", YAOUNDE, "3.8403", "11.4868", 1500);
        finds("bona moussadi", DOUALA, "4.0943", "9.7394", 1200);
        finds("ekunou", YAOUNDE, "3.8454", "11.5415", 1500);
        finds("laquintini", DOUALA, "4.0468", "9.7023", 600);
        finds("mokolo market", YAOUNDE, "3.8745", "11.4990", 1200);
        finds("general hospital", YAOUNDE, "3.9070", "11.5410", 900);
        finds("total melen", YAOUNDE, "3.8642", "11.4968", 500);
    }

    @Test void neverOffersAPlaceOfAnotherCity() {
        for (String typed : List.of("bonamoussadi", "akwa", "marché central", "total")) {
            for (var suggestion : REAL.suggestions(typed, SESSION, YAOUNDE)) {
                assertTrue(metres(REAL.location(suggestion.placeId(), SESSION), YAOUNDE) <= 41_000, typed);
            }
        }
    }

    @Test void theWholeListIsSoundAndQuick() {
        assertTrue(REAL.size() > 70_000, "places: " + REAL.size());
        long start = System.nanoTime();
        int asked = 0;
        for (int round = 0; round < 20; round++) {
            for (String typed : List.of("ma", "car", "pharmacie bastos", "ekunou", "hopital", "xqzkw", "rue", "marche mokolo")) {
                assertTrue(REAL.suggestions(typed, SESSION, YAOUNDE).size() <= 5);
                asked++;
            }
        }
        long each = (System.nanoTime() - start) / asked / 1000;
        System.out.println("own places: " + REAL.size() + " places, " + each + " microseconds a search");
        assertTrue(each < 50_000, each + " microseconds");
    }

    /** Same shapes as the phone accepts: an identifier it refuses would make the place impossible to choose. */
    @Test void answersTheShapesThePhoneReads() {
        for (String typed : List.of("marche", "douala", "carrefour", "gare")) {
            for (var s : REAL.suggestions(typed, SESSION, null)) {
                assertTrue(s.placeId().matches("[A-Za-z0-9_-]{10,300}"), s.placeId());
                assertTrue(!s.mainText().isBlank() && s.mainText().length() <= 120 && s.secondaryText().length() <= 120);
                assertTrue(CountryServiceArea.CAMEROON.covers(REAL.location(s.placeId(), SESSION)), s.mainText());
            }
        }
    }

    @Test void refusesWhatGoogleSearchRefuses() {
        for (String bad : new String[]{null, "", "a", " a ", "x".repeat(101)}) {
            assertThrows(IllegalArgumentException.class, () -> REAL.suggestions(bad, SESSION, YAOUNDE));
        }
        assertThrows(IllegalArgumentException.class, () -> REAL.suggestions("bastos", "short", YAOUNDE));
        assertThrows(IllegalArgumentException.class, () -> REAL.location("../etc/passwd", SESSION));
        assertNull(REAL.location("ouimoon-inconnu", SESSION));
        assertEquals(List.of(), REAL.suggestions("?!", SESSION, YAOUNDE));
        assertEquals(List.of(), REAL.suggestions("<script>zzqx</script>", SESSION, YAOUNDE));
    }

    @Test void aBrokenListStopsTheServerAtOnce() {
        var broken = new ByteArrayInputStream("osmn1\tAkwa\tDouala\n".getBytes(StandardCharsets.UTF_8));
        assertThrows(IllegalArgumentException.class, () -> new OwnPlacesProvider(YAOUNDE, broken));
    }
}
