package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Founder, 19 December 2026 (« Puis nos lieux »): Google while today's allowance lasts, then our own list. */
class FallbackPlacesProviderTest {
    private static final GeoPoint MOKOLO = point("3.8741", "11.5008"), POSTE = point("3.8609", "11.5206");

    /** Google: answers until its allowance is spent; knows only its own places. */
    private static final class Google implements PlacesProvider {
        int left = 2, asked;
        @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
            asked++;
            if (left-- <= 0) throw new PlacesUnavailableException();
            return List.of(new Suggestion("ChIJgoogle0001", query, "google"));
        }
        @Override public GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException {
            asked++;
            if (left <= 0) throw new PlacesUnavailableException();
            return placeId.startsWith("ChIJ") ? POSTE : null;
        }
    }

    private static final class Ours implements PlacesProvider {
        int located;
        @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) {
            return List.of(new Suggestion("ouimoon0000001", query, "ouimoon"));
        }
        @Override public GeoPoint location(String placeId, String sessionToken) {
            located++;
            return placeId.startsWith("ouimoon") ? MOKOLO : null;
        }
    }

    @Test void google_first_then_our_names_once_its_day_is_spent_so_the_search_never_stops() throws Exception {
        var google = new Google();
        var places = new FallbackPlacesProvider(google, new Ours());
        assertEquals("google", places.suggestions("Poste", "session-1234567890", MOKOLO).get(0).secondaryText());
        assertEquals("google", places.suggestions("Poste", "session-1234567890", MOKOLO).get(0).secondaryText());
        assertEquals("ouimoon", places.suggestions("Poste", "session-1234567890", MOKOLO).get(0).secondaryText());
        assertEquals("ouimoon", places.suggestions("Mokolo", "session-1234567890", null).get(0).secondaryText());
    }

    @Test void a_chosen_place_is_found_where_its_name_came_from_ours_without_any_google_call() throws Exception {
        var google = new Google();
        var places = new FallbackPlacesProvider(google, new Ours());
        assertEquals(MOKOLO, places.location("ouimoon0000001", "session-1234567890"));
        assertEquals(0, google.asked, "our own place costs no Google call");
        assertEquals(POSTE, places.location("ChIJgoogle0001", "session-1234567890"));
        google.left = 0;
        assertThrows(PlacesProvider.PlacesUnavailableException.class, () -> places.location("ChIJgoogle0001", "session-1234567890"));
        assertNull(new FallbackPlacesProvider(new Ours(), new Ours()).location("inconnu000001", "session-1234567890"));
    }

    @Test void both_are_required() {
        assertThrows(IllegalArgumentException.class, () -> new FallbackPlacesProvider(null, new Ours()));
        assertThrows(IllegalArgumentException.class, () -> new FallbackPlacesProvider(new Ours(), null));
    }

    private static GeoPoint point(String lat, String lon) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lon)); }
}
