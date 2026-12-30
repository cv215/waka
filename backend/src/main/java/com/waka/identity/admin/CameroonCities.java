package com.waka.identity.admin;

import java.text.Normalizer;
import java.util.List;
import java.util.Locale;

/**
 * Active clients city by city (founder, 6 December 2026): the towns of Cameroon an intercity departure is matched
 * against. A voyage stop is free text typed by the driver ("Douala, Akwa", "Yaoundé (Mvan)"): only a known town ever
 * leaves this class, so a stop's text never reaches a page. A served city of the city rides keeps its own code
 * ({@code YAOUNDE}).
 */
public final class CameroonCities {
    /**
     * A town, with its centre (degrees, about 100 m) and the radius in kilometres within which a phone is « in » it
     * (connections by town, founder, 7 December 2026). The phone keeps the same list
     * (apps/mobile/lib/features/home/data/connection_zone.dart): CameroonCitiesTest compares them.
     */
    public record City(String code, String label, List<String> names, double lat, double lng, int radiusKm) { }
    public static final String OTHER = "AUTRE", UNKNOWN = "INCONNUE";
    static final List<City> CITIES = List.of(
            new City("YAOUNDE", "Yaoundé", List.of("yaounde", "yde"), 3.848, 11.502, 20),
            new City("DOUALA", "Douala", List.of("douala", "dla"), 4.051, 9.768, 20),
            new City("BAFOUSSAM", "Bafoussam", List.of("bafoussam"), 5.478, 10.418, 12),
            new City("BAMENDA", "Bamenda", List.of("bamenda"), 5.960, 10.146, 12),
            new City("GAROUA", "Garoua", List.of("garoua"), 9.301, 13.397, 12),
            new City("MAROUA", "Maroua", List.of("maroua"), 10.591, 14.316, 12),
            new City("NGAOUNDERE", "Ngaoundéré", List.of("ngaoundere"), 7.327, 13.584, 12),
            new City("BERTOUA", "Bertoua", List.of("bertoua"), 4.578, 13.684, 12),
            new City("EBOLOWA", "Ebolowa", List.of("ebolowa"), 2.900, 11.150, 10),
            new City("KRIBI", "Kribi", List.of("kribi"), 2.940, 9.910, 10),
            new City("LIMBE", "Limbé", List.of("limbe"), 4.023, 9.207, 8),
            new City("BUEA", "Buea", List.of("buea"), 4.155, 9.241, 8),
            new City("KUMBA", "Kumba", List.of("kumba"), 4.636, 9.446, 10),
            new City("EDEA", "Édéa", List.of("edea"), 3.800, 10.133, 10),
            new City("NKONGSAMBA", "Nkongsamba", List.of("nkongsamba"), 4.955, 9.940, 10),
            new City("DSCHANG", "Dschang", List.of("dschang"), 5.444, 10.053, 10),
            new City("FOUMBAN", "Foumban", List.of("foumban"), 5.727, 10.900, 10),
            new City("MBALMAYO", "Mbalmayo", List.of("mbalmayo"), 3.517, 11.500, 10),
            new City("SANGMELIMA", "Sangmélima", List.of("sangmelima"), 2.933, 11.983, 10),
            new City("KOUSSERI", "Kousseri", List.of("kousseri"), 12.077, 15.031, 10),
            new City("LOUM", "Loum", List.of("loum"), 4.718, 9.735, 8),
            new City("OBALA", "Obala", List.of("obala"), 4.167, 11.533, 8),
            new City("BAFANG", "Bafang", List.of("bafang"), 5.157, 10.183, 8),
            new City("MBOUDA", "Mbouda", List.of("mbouda"), 5.627, 10.254, 8),
            new City("BATOURI", "Batouri", List.of("batouri"), 4.433, 14.364, 8),
            new City("MEIGANGA", "Meiganga", List.of("meiganga"), 6.517, 14.300, 8),
            new City("KUMBO", "Kumbo", List.of("kumbo"), 6.200, 10.667, 8));

    private CameroonCities() { }

    /** Cameroon with a margin: 1.5 to 13.2 degrees north, 8.3 to 16.3 degrees east. */
    public static boolean inCameroon(double lat, double lng) {
        return lat >= 1.5 && lat <= 13.2 && lng >= 8.3 && lng <= 16.3;
    }

    /**
     * The town a point is in: the nearest centre within its radius, else {@link #OTHER} (elsewhere in Cameroon); null
     * outside Cameroon. Straight-line distance, good enough at this scale.
     */
    public static String nearest(double lat, double lng) {
        if (!Double.isFinite(lat) || !Double.isFinite(lng) || !inCameroon(lat, lng)) return null;
        City best = null;
        double bestKm = Double.MAX_VALUE;
        for (City city : CITIES) {
            double dy = (lat - city.lat()) * 110.57, dx = (lng - city.lng()) * 111.32 * Math.cos(Math.toRadians((lat + city.lat()) / 2));
            double km = Math.sqrt(dx * dx + dy * dy);
            if (km <= city.radiusKm() && km < bestKm) { best = city; bestKm = km; }
        }
        return best == null ? OTHER : best.code();
    }

    /**
     * Founder, 19 December 2026 (« Départ et arrivée dans le rayon »): both points within the radius of one same town of
     * the list, so a city ride may go beyond 30 km of road. Elsewhere in Cameroon, never.
     */
    public static boolean sameTown(double lat1, double lng1, double lat2, double lng2) {
        if (!Double.isFinite(lat1) || !Double.isFinite(lng1) || !Double.isFinite(lat2) || !Double.isFinite(lng2)) return false;
        for (City city : CITIES) if (km(lat1, lng1, city) <= city.radiusKm() && km(lat2, lng2, city) <= city.radiusKm()) return true;
        return false;
    }

    private static double km(double lat, double lng, City city) {
        double dy = (lat - city.lat()) * 110.57, dx = (lng - city.lng()) * 111.32 * Math.cos(Math.toRadians((lat + city.lat()) / 2));
        return Math.sqrt(dx * dx + dy * dy);
    }

    /** A town of the list, or null. */
    public static City city(String code) {
        for (City city : CITIES) if (city.code().equals(code)) return city;
        return null;
    }

    /** What a phone may send: a town of the list, or {@link #OTHER}. Never {@link #UNKNOWN}. */
    public static boolean reportable(String code) {
        return OTHER.equals(code) || city(code) != null;
    }

    /** The known town a stop's text names (its first words), or {@link #OTHER}; null text gives {@link #UNKNOWN}. */
    public static String code(String place) {
        if (place == null) return UNKNOWN;
        String plain = Normalizer.normalize(place, Normalizer.Form.NFD).replaceAll("\\p{M}+", "").toLowerCase(Locale.ROOT)
                .replaceAll("[^a-z]+", " ").strip();
        if (plain.isEmpty()) return OTHER;
        String[] words = plain.split(" ");
        // The first word decides ("Douala Akwa", "Yaounde Mvan"); a known town later in the text ("gare de Douala") too.
        for (String word : words) {
            for (City city : CITIES) if (city.names().contains(word)) return city.code();
        }
        return OTHER;
    }

    /** The label of a code; served city codes not in the list keep a readable form. */
    public static String label(String code) {
        if (code == null || UNKNOWN.equals(code)) return "Ville non connue";
        if (OTHER.equals(code)) return "Autre ville";
        for (City city : CITIES) if (city.code().equals(code)) return city.label();
        return code.charAt(0) + code.substring(1).toLowerCase(Locale.ROOT);
    }
}
