package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertSame;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Founder, 20 December 2026: Google's places only for a screen that shows Google's map; ours for every other. */
class ScreenPlacesProviderTest {
    private final List<String> asked = new ArrayList<>();
    private final OwnPlacesProvider own = new OwnPlacesProvider(new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502")));

    private PlacesProvider named(String name) {
        return new PlacesProvider() {
            @Override public List<Suggestion> suggestions(String query, String token, GeoPoint near) { asked.add(name); return List.of(); }
            @Override public GeoPoint location(String placeId, String token) { asked.add(name); return null; }
        };
    }

    @Test void placesFollowTheScreen() throws Exception {
        var places = new ScreenPlacesProvider(named("google"), named("ours"), own);
        places.suggestions("akwa", "t", null);
        MapScreen.showing(MapProvider.GOOGLE, () -> { try { return places.suggestions("akwa", "t", null); } catch (PlacesProvider.PlacesUnavailableException e) { throw new IllegalStateException(e); } });
        places.location("p", "t");
        assertEquals(List.of("ours", "google", "ours"), asked);
    }

    @Test void withoutGoogleOursForEveryScreen() throws Exception {
        var places = new ScreenPlacesProvider(null, named("ours"), own);
        MapScreen.showing(MapProvider.GOOGLE, () -> { try { return places.suggestions("akwa", "t", null); } catch (PlacesProvider.PlacesUnavailableException e) { throw new IllegalStateException(e); } });
        assertEquals(List.of("ours"), asked);
        assertSame(own, places.own());
    }
}
