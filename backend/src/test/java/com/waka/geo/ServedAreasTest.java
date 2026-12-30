package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Founder, 18 December 2026: « rends la utilisable ici », « en tout cas dans ma région du nord », for everybody. */
class ServedAreasTest {
    private static GeoPoint p(String lat, String lng) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)); }
    private static final ServedAreas AREAS = ServedAreas.LAUNCH;
    private static final GeoPoint LILLE = p("50.6292", "3.0573"), ROUBAIX = p("50.6942", "3.1746"), DUNKERQUE = p("51.0344", "2.3768"),
            DOUALA = p("4.051", "9.768"), YAOUNDE = p("3.848", "11.502"), PARIS = p("48.8566", "2.3522");

    @Test void theTownsOfTheNordAreServed() {
        String[][] towns = { {"Lille", "50.6292", "3.0573"}, {"Roubaix", "50.6942", "3.1746"}, {"Tourcoing", "50.7239", "3.1612"},
                {"Villeneuve-d'Ascq", "50.6233", "3.1450"}, {"Armentières", "50.6880", "2.8810"}, {"Dunkerque", "51.0344", "2.3768"},
                {"Gravelines", "50.9867", "2.1283"}, {"Bergues", "50.9686", "2.4339"}, {"Hazebrouck", "50.7237", "2.5390"},
                {"Bailleul", "50.7389", "2.7347"}, {"Douai", "50.3703", "3.0794"}, {"Valenciennes", "50.3570", "3.5235"},
                {"Denain", "50.3290", "3.3950"}, {"Saint-Amand-les-Eaux", "50.4480", "3.4280"}, {"Le Quesnoy", "50.2480", "3.6380"},
                {"Cambrai", "50.1759", "3.2346"}, {"Caudry", "50.1250", "3.4120"}, {"Maubeuge", "50.2775", "3.9727"},
                {"Avesnes-sur-Helpe", "50.1236", "3.9278"}, {"Fourmies", "50.0158", "4.0536"} };
        for (String[] town : towns) {
            assertEquals(ServedAreas.Region.NORD, AREAS.region(p(town[1], town[2])), town[0]);
            assertTrue(AREAS.covers(p(town[1], town[2])), town[0]);
        }
    }

    /** Founder, 20 December 2026: « 20 km suffit » for the city rule; Douai stays served, but is not Lille. */
    @Test void aCityOfTheNordCountsTwentyKilometresForTheCityRule() {
        GeoPoint douai = p("50.3703", "3.0794"), armentieres = p("50.6880", "2.8810"), tourcoing = p("50.7239", "3.1612");
        assertTrue(ServedAreas.NORD.sameCity(LILLE, ROUBAIX));
        assertTrue(ServedAreas.NORD.sameCity(armentieres, tourcoing));
        assertFalse(ServedAreas.NORD.sameCity(LILLE, douai));
        assertFalse(ServedAreas.NORD.sameCity(LILLE, DUNKERQUE));
        assertTrue(AREAS.covers(douai));
    }

    @Test void cameroonStaysServedEverywhere() {
        for (GeoPoint town : List.of(DOUALA, YAOUNDE, p("9.301", "13.397"), p("12.077", "15.031"))) {
            assertEquals(ServedAreas.Region.CAMEROON, AREAS.region(town));
        }
    }

    @Test void nothingElseInFranceNorAround() {
        String[][] places = { {"Paris", "48.8566", "2.3522"}, {"Amiens", "49.8941", "2.2958"}, {"Arras", "50.2910", "2.7775"},
                {"Calais", "50.9513", "1.8587"}, {"Saint-Quentin", "49.8465", "3.2876"}, {"Bruxelles", "50.8503", "4.3517"},
                {"Lyon", "45.7640", "4.8357"}, {"N'Djamena", "12.107", "15.044"} };
        for (String[] place : places) {
            assertNull(AREAS.region(p(place[1], place[2])), place[0]);
            assertFalse(AREAS.covers(p(place[1], place[2])), place[0]);
        }
        assertNull(AREAS.region(null));
        assertFalse(AREAS.covers(null));
    }

    @Test void aRideStaysInsideOneRegion() {
        assertTrue(AREAS.joins(LILLE, ROUBAIX));
        assertTrue(AREAS.joins(LILLE, DUNKERQUE), "across the Nord");
        assertTrue(AREAS.joins(DOUALA, YAOUNDE), "across Cameroon, as before");
        assertFalse(AREAS.joins(DOUALA, LILLE), "never between Cameroon and France");
        assertFalse(AREAS.joins(LILLE, DOUALA));
        assertFalse(AREAS.joins(LILLE, PARIS), "the destination must be in the Nord too");
        assertFalse(AREAS.joins(PARIS, LILLE));
        assertFalse(AREAS.joins(null, LILLE));
        assertFalse(AREAS.joins(LILLE, null));
    }

    @Test void theNordCitiesAreNamedForTheQuotes() {
        assertEquals("LILLE", ServedAreas.NORD.city(ROUBAIX));
        assertEquals("DUNKERQUE", ServedAreas.NORD.city(DUNKERQUE));
        assertNull(ServedAreas.NORD.city(DOUALA));
    }

    @Test void searchesFollowThePhone() {
        assertEquals(List.of("fr", "be"), GooglePlacesProvider.regions(LILLE));
        assertEquals(List.of("cm"), GooglePlacesProvider.regions(DOUALA));
        assertEquals(List.of("cm"), GooglePlacesProvider.regions(null), "without a point, Cameroon as before");
        assertEquals(List.of("fr", "be"), GooglePlacesProvider.regions(PARIS), "anywhere in France: the switch is checked before");
        assertEquals(List.of("cm"), GooglePlacesProvider.regions(p("50.8503", "4.3517")), "Bruxelles is not France");
    }

    // Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
    // de fermer cette possibilité moi meme depuis mon poste admin ».
    private static final String[][] FRANCE = { {"Paris", "48.8566", "2.3522"}, {"Lyon", "45.7640", "4.8357"}, {"Marseille", "43.2965", "5.3698"},
            {"Bordeaux", "44.8378", "-0.5792"}, {"Brest", "48.3904", "-4.4861"}, {"Strasbourg", "48.5734", "7.7521"}, {"Nice", "43.7102", "7.2620"},
            {"Arras", "50.2910", "2.7775"}, {"Calais", "50.9513", "1.8587"}, {"Amiens", "49.8941", "2.2958"}, {"Perpignan", "42.6887", "2.8948"} };
    private static final String[][] ABROAD = { {"Bruxelles", "50.8503", "4.3517"}, {"Luxembourg", "49.6116", "6.1319"}, {"Barcelone", "41.3874", "2.1686"},
            {"Turin", "45.0703", "7.6869"}, {"Londres", "51.5074", "-0.1278"}, {"Francfort", "50.1109", "8.6821"}, {"N'Djamena", "12.107", "15.044"} };

    @Test void withFranceOpenEveryMainlandTownIsServed() {
        var open = new ServedAreas(() -> true);
        for (String[] town : FRANCE) assertEquals(ServedAreas.Region.FRANCE, open.region(p(town[1], town[2])), town[0]);
        assertEquals(ServedAreas.Region.NORD, open.region(LILLE), "the Nord keeps its cities");
        assertEquals(ServedAreas.Region.CAMEROON, open.region(DOUALA));
        for (String[] place : ABROAD) assertNull(open.region(p(place[1], place[2])), place[0]);
        assertNull(open.region(null));
    }

    @Test void withFranceOpenARideGoesAnywhereInFranceButNeverAbroad() {
        var open = new ServedAreas(() -> true);
        GeoPoint lyon = p("45.7640", "4.8357"), arras = p("50.2910", "2.7775"), bruxelles = p("50.8503", "4.3517");
        assertTrue(open.joins(LILLE, PARIS), "from the Nord to the rest of France");
        assertTrue(open.joins(PARIS, LILLE));
        assertTrue(open.joins(PARIS, lyon));
        assertTrue(open.joins(LILLE, arras));
        assertTrue(open.joins(LILLE, DUNKERQUE));
        assertFalse(open.joins(PARIS, bruxelles));
        assertFalse(open.joins(PARIS, DOUALA), "never between Cameroon and France");
        assertFalse(open.joins(DOUALA, PARIS));
        assertTrue(open.joins(DOUALA, YAOUNDE));
    }

    @Test void theFounderClosesFranceAgain() {
        var open = new java.util.concurrent.atomic.AtomicBoolean(true);
        var areas = new ServedAreas(open::get);
        assertTrue(areas.covers(PARIS));
        assertTrue(areas.frenchSide().covers(PARIS));
        open.set(false);
        assertNull(areas.region(PARIS), "closed: Paris at once");
        assertFalse(areas.joins(LILLE, PARIS));
        assertFalse(areas.frenchSide().covers(PARIS));
        assertEquals(ServedAreas.Region.NORD, areas.region(LILLE), "the Nord stays open");
        assertTrue(areas.frenchSide().covers(LILLE));
        assertFalse(areas.frenchSide().covers(DOUALA));
        assertTrue(areas.joins(LILLE, ROUBAIX));
    }

    @Test void theLaunchAreasKeepFranceClosed() {
        for (String[] town : FRANCE) assertFalse(AREAS.covers(p(town[1], town[2])), town[0]);
    }

    @Test void francePointsAreKnownWhateverTheSwitch() {
        for (String[] town : FRANCE) {
            assertTrue(ServedAreas.inFrance(p(town[1], town[2])), town[0]);
            assertTrue(ServedAreas.servable(p(town[1], town[2])), town[0]);
        }
        assertTrue(ServedAreas.inFrance(LILLE));
        assertFalse(ServedAreas.inFrance(DOUALA));
        assertTrue(ServedAreas.servable(DOUALA));
        for (String[] place : ABROAD) assertFalse(ServedAreas.servable(p(place[1], place[2])), place[0]);
        assertFalse(ServedAreas.inFrance(null));
        assertFalse(ServedAreas.servable(null));
    }
}
