package com.waka.mobility.voyage;

import com.waka.identity.admin.CameroonCities;
import java.text.Normalizer;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

/**
 * Audit of 21 December 2026: which section of a voyage answers a search, by the rule the app already had (the text is part
 * of the stop's name, or both name the same town), without accents or case, and where the next page begins.
 */
final class VoyageSearch {
    private VoyageSearch() { }

    /**
     * The first stop matching the departure and a later one matching the arrival, or null when the voyage does not go that
     * way. An empty text matches any stop: the first one, the last one.
     */
    static int[] section(List<String> places, String from, String to) {
        int last = places.size() - 1, a = 0;
        if (from != null) {
            while (a <= last && !matches(places.get(a), from)) a++;
        }
        if (a >= last) return null;
        if (to == null) return new int[] { a, last };
        for (int b = a + 1; b <= last; b++) if (matches(places.get(b), to)) return new int[] { a, b };
        return null;
    }

    static boolean matches(String place, String search) {
        if (plain(place).contains(plain(search))) return true;
        if (search.strip().contains(" ")) return false;
        String town = CameroonCities.code(search);
        return CameroonCities.city(town) != null && town.equals(CameroonCities.code(place));
    }
    private static String plain(String text) {
        return Normalizer.normalize(text, Normalizer.Form.NFD).replaceAll("\\p{M}+", "").toLowerCase(Locale.ROOT).replaceAll("\\s+", " ").strip();
    }

    /** The last voyage read: the next page starts after it. Its text only holds what the list already shows. */
    record Cursor(Instant departureAt, UUID voyage) {
        String text() { return ChronoUnit.MICROS.between(Instant.EPOCH, departureAt) + "_" + voyage; }
        static Cursor read(String text) {
            if (text == null || !text.matches("[0-9]{1,17}_[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")) {
                throw new VoyageException(VoyageException.Code.INVALID_REQUEST);
            }
            int cut = text.indexOf('_');
            return new Cursor(Instant.EPOCH.plus(Long.parseLong(text.substring(0, cut)), ChronoUnit.MICROS), UUID.fromString(text.substring(cut + 1)));
        }
    }
}
