package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import org.junit.jupiter.api.Test;

/** Founder, 11 December 2026: rides in every city of Cameroon, and only in Cameroon. */
class CountryServiceAreaTest {
    private static GeoPoint p(String lat, String lng) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)); }
    private static final CountryServiceArea CM = CountryServiceArea.CAMEROON;

    @Test void everyCityOfCameroonIsServed() {
        String[][] towns = { {"Yaoundé", "3.848", "11.502"}, {"Douala", "4.051", "9.768"}, {"Bafoussam", "5.478", "10.418"},
                {"Bamenda", "5.960", "10.146"}, {"Garoua", "9.301", "13.397"}, {"Maroua", "10.591", "14.316"},
                {"Ngaoundéré", "7.327", "13.584"}, {"Bertoua", "4.578", "13.684"}, {"Ebolowa", "2.900", "11.150"},
                {"Kribi", "2.940", "9.910"}, {"Limbé", "4.023", "9.207"}, {"Buea", "4.155", "9.241"}, {"Kumba", "4.636", "9.446"},
                {"Édéa", "3.800", "10.133"}, {"Dschang", "5.444", "10.053"}, {"Kousseri, au bord du Chari", "12.077", "15.031"},
                {"Kyé-Ossi, à la frontière du Gabon et de la Guinée équatoriale", "2.1667", "11.3333"},
                {"Batouri", "4.433", "14.364"}, {"Kumbo", "6.200", "10.667"}, {"Idenau, presqu'île de la côte", "4.243", "8.988"} };
        for (String[] town : towns) assertTrue(CM.covers(p(town[1], town[2])), town[0]);
    }

    @Test void nothingOutsideCameroonEvenJustAcrossTheBorder() {
        String[][] places = { {"N'Djamena (Tchad), en face de Kousseri", "12.107", "15.044"}, {"Calabar (Nigeria)", "4.95", "8.33"},
                {"Bitam (Gabon)", "2.08", "11.50"}, {"Ebebiyín (Guinée équatoriale)", "2.15", "11.33"}, {"Malabo (Bioko)", "3.75", "8.78"},
                {"Bangui (Centrafrique)", "4.36", "18.56"}, {"Yola (Nigeria)", "9.21", "12.48"}, {"Paris", "48.8566", "2.3522"},
                {"Ouesso (Congo)", "1.61", "16.05"}, {"au large de Kribi, en mer", "2.94", "9.70"} };
        for (String[] place : places) assertFalse(CM.covers(p(place[1], place[2])), place[0]);
        assertFalse(CM.covers(null));
    }

    @Test void theDrawnBorderIsAboutOneKilometrePrecise() {
        // A point 600 m beyond a side of a square is still served, 1.5 km beyond it is not (tolerance 1.2 km).
        var square = new CountryServiceArea(new double[] {4.0, 4.0, 5.0, 5.0}, new double[] {10.0, 11.0, 11.0, 10.0});
        assertTrue(square.covers(p("4.5", "10.5")), "inside");
        assertTrue(square.covers(p("4.5", "11.0054")), "about 600 m east");
        assertFalse(square.covers(p("4.5", "11.0136")), "about 1.5 km east");
        assertEquals(0, square.borderMetres(4.5, 11.0), 1);
        assertEquals(1_106, square.borderMetres(3.99, 10.5), 5, "a hundredth of a degree south");
        assertThrows(IllegalArgumentException.class, () -> new CountryServiceArea(new double[] {1, 2}, new double[] {1, 2}));
        assertThrows(IllegalArgumentException.class, () -> new CountryServiceArea(new double[] {1, 2, 95}, new double[] {1, 2, 3}));
    }
}
