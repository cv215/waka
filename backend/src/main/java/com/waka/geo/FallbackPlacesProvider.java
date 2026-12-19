package com.waka.geo;

import java.util.List;

/**
 * Address search with the clients' Google map (founder, 19 December 2026: « on va migrer sur google map sur ouimoon
 * passager comme chauffeur », then « Puis nos lieux »): Google answers while today's allowance lasts, then our own list
 * until midnight, so the search never stops. A chosen place is found again where its name came from: ours first (no call),
 * else Google.
 */
public final class FallbackPlacesProvider implements PlacesProvider {
    private final PlacesProvider first, then;

    public FallbackPlacesProvider(PlacesProvider first, PlacesProvider then) {
        if (first == null || then == null) throw new IllegalArgumentException("PLACES_CONFIGURATION");
        this.first = first;
        this.then = then;
    }

    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
        try {
            return first.suggestions(query, sessionToken, near);
        } catch (PlacesUnavailableException spentOrDown) {
            return then.suggestions(query, sessionToken, near);
        }
    }

    @Override public GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException {
        GeoPoint ours = then.location(placeId, sessionToken);
        return ours != null ? ours : first.location(placeId, sessionToken);
    }
}
