package com.waka.geo;

import java.util.List;

/**
 * Address search with the clients' Mapbox map: our own list of names for Cameroon, Google for a phone in the Nord of France
 * (opened 18 December 2026; our list holds no French name). A chosen place is found again where its name came from: ours
 * first, then Google. Without a Google key, the Nord finds nothing rather than a Cameroonian place.
 */
public final class RegionPlacesProvider implements PlacesProvider {
    private final PlacesProvider own, google;
    private final ServiceArea nord;

    public RegionPlacesProvider(PlacesProvider own, PlacesProvider google, ServiceArea nord) {
        if (own == null || nord == null) throw new IllegalArgumentException("PLACES_CONFIGURATION");
        this.own = own;
        this.google = google;
        this.nord = nord;
    }

    /** Our own list, which also writes the names on the clients' map. */
    public PlacesProvider own() { return own; }

    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
        if (near != null && nord.covers(near)) {
            if (google == null) return List.of();
            return google.suggestions(query, sessionToken, near);
        }
        return own.suggestions(query, sessionToken, near);
    }

    @Override public GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException {
        GeoPoint ours = own.location(placeId, sessionToken);
        if (ours != null || google == null) return ours;
        return google.location(placeId, sessionToken);
    }
}
