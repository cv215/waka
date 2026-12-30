package com.waka.geo;

import java.util.List;

/**
 * Address search with the clients' Mapbox map: our own list of names for Cameroon, the French State's open addresses
 * ({@link IgnPlacesProvider}) for a phone in the Nord of France (opened 18 December 2026; our list holds no French name;
 * Google's places may not be shown on a Mapbox map: founder, 18 December 2026, « Adresses de l'État »). A chosen place is
 * found again where its name came from: the Nord's (read from its name), else ours. Without a Nord search, the Nord finds
 * nothing rather than a Cameroonian place.
 */
public final class RegionPlacesProvider implements PlacesProvider {
    private final PlacesProvider own, northSearch;
    private final ServiceArea nord;

    public RegionPlacesProvider(PlacesProvider own, PlacesProvider northSearch, ServiceArea nord) {
        if (own == null || nord == null) throw new IllegalArgumentException("PLACES_CONFIGURATION");
        this.own = own;
        this.northSearch = northSearch;
        this.nord = nord;
    }

    /** Our own list, which also writes the names on the clients' map. */
    public PlacesProvider own() { return own; }

    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
        if (near != null && nord.covers(near)) {
            if (northSearch == null) return List.of();
            return northSearch.suggestions(query, sessionToken, near);
        }
        return own.suggestions(query, sessionToken, near);
    }

    /**
     * The Nord's addresses first: their names carry their own point (no call), so one of them never reaches the search
     * behind ours, which may be Google's with the clients' Google map (a paid call that could not find it).
     */
    @Override public GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException {
        GeoPoint nord = northSearch == null ? null : northSearch.location(placeId, sessionToken);
        return nord != null ? nord : own.location(placeId, sessionToken);
    }
}
