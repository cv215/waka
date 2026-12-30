package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

class RegionPlacesProviderTest {
    private static final GeoPoint LILLE = point("50.6365", "3.0635"), YAOUNDE = point("3.8741", "11.5008");

    /** Answers its own name, and knows only the places it gave. */
    private static final class Fake implements PlacesProvider {
        final String name; final List<GeoPoint> asked = new ArrayList<>();
        Fake(String name) { this.name = name; }
        @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) {
            asked.add(near);
            return List.of(new Suggestion(name + "-lieu-1", query, name));
        }
        @Override public GeoPoint location(String placeId, String sessionToken) {
            return placeId.startsWith(name) ? (name.equals("ouimoon") ? YAOUNDE : LILLE) : null;
        }
    }

    @Test void a_phone_in_the_nord_searches_the_states_addresses_and_cameroon_our_names() throws Exception {
        Fake own = new Fake("ouimoon"), etat = new Fake("etat");
        var places = new RegionPlacesProvider(own, etat, ServedAreas.NORD);
        assertEquals("etat", places.suggestions("Gare Lille Flandres", "session-1234567890", LILLE).get(0).secondaryText());
        assertEquals("ouimoon", places.suggestions("Mokolo", "session-1234567890", YAOUNDE).get(0).secondaryText());
        assertEquals("ouimoon", places.suggestions("Mokolo", "session-1234567890", null).get(0).secondaryText());
        assertEquals(List.of(LILLE), etat.asked);
    }

    @Test void a_chosen_place_is_found_where_its_name_came_from() throws Exception {
        var places = new RegionPlacesProvider(new Fake("ouimoon"), new Fake("etat"), ServedAreas.NORD);
        assertEquals(YAOUNDE, places.location("ouimoon-lieu-1", "session-1234567890"));
        assertEquals(LILLE, places.location("etat-lieu-1", "session-1234567890"));
        assertNull(places.location("autre-lieu-1", "session-1234567890"));
    }

    @Test void without_a_nord_search_the_nord_finds_nothing_rather_than_a_cameroonian_place() throws Exception {
        var places = new RegionPlacesProvider(new Fake("ouimoon"), null, ServedAreas.NORD);
        assertTrue(places.suggestions("Gare Lille Flandres", "session-1234567890", LILLE).isEmpty());
        assertNull(places.location("etat-lieu-1", "session-1234567890"));
    }

    @Test void a_nord_address_never_reaches_the_search_behind_ours_which_may_be_googles() throws Exception {
        int[] located = {0};
        PlacesProvider google = new PlacesProvider() {
            @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) { return List.of(); }
            @Override public GeoPoint location(String placeId, String sessionToken) { located[0]++; return YAOUNDE; }
        };
        var places = new RegionPlacesProvider(google, new IgnPlacesProvider(ServedAreas.NORD), ServedAreas.NORD);
        assertEquals(LILLE.latitude().doubleValue(), places.location("fr_50636500_3063500", "session-1234567890").latitude().doubleValue(), 1e-6);
        assertEquals(0, located[0], "no paid call for an address of the Nord");
        assertEquals(YAOUNDE, places.location("ChIJyaounde0001", "session-1234567890"));
        assertEquals(1, located[0]);
    }

    private static GeoPoint point(String lat, String lng) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)); }
}
