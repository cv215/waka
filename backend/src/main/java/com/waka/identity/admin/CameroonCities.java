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
    public record City(String code, String label, List<String> names) { }
    public static final String OTHER = "AUTRE", UNKNOWN = "INCONNUE";
    static final List<City> CITIES = List.of(
            new City("YAOUNDE", "Yaoundé", List.of("yaounde", "yde")),
            new City("DOUALA", "Douala", List.of("douala", "dla")),
            new City("BAFOUSSAM", "Bafoussam", List.of("bafoussam")),
            new City("BAMENDA", "Bamenda", List.of("bamenda")),
            new City("GAROUA", "Garoua", List.of("garoua")),
            new City("MAROUA", "Maroua", List.of("maroua")),
            new City("NGAOUNDERE", "Ngaoundéré", List.of("ngaoundere")),
            new City("BERTOUA", "Bertoua", List.of("bertoua")),
            new City("EBOLOWA", "Ebolowa", List.of("ebolowa")),
            new City("KRIBI", "Kribi", List.of("kribi")),
            new City("LIMBE", "Limbé", List.of("limbe")),
            new City("BUEA", "Buea", List.of("buea")),
            new City("KUMBA", "Kumba", List.of("kumba")),
            new City("EDEA", "Édéa", List.of("edea")),
            new City("NKONGSAMBA", "Nkongsamba", List.of("nkongsamba")),
            new City("DSCHANG", "Dschang", List.of("dschang")),
            new City("FOUMBAN", "Foumban", List.of("foumban")),
            new City("MBALMAYO", "Mbalmayo", List.of("mbalmayo")),
            new City("SANGMELIMA", "Sangmélima", List.of("sangmelima")),
            new City("KOUSSERI", "Kousseri", List.of("kousseri")),
            new City("LOUM", "Loum", List.of("loum")),
            new City("OBALA", "Obala", List.of("obala")),
            new City("BAFANG", "Bafang", List.of("bafang")),
            new City("MBOUDA", "Mbouda", List.of("mbouda")),
            new City("BATOURI", "Batouri", List.of("batouri")),
            new City("MEIGANGA", "Meiganga", List.of("meiganga")),
            new City("KUMBO", "Kumbo", List.of("kumbo")));

    private CameroonCities() { }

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
