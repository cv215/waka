package com.waka.geo;

import java.util.List;
import java.util.Objects;

/**
 * Founder, 20 December 2026: the address search of the screen's map. Google's places only for a screen that shows Google's
 * map (its terms, 3.2.3), when its key is given; every other screen, and every screen without it, searches our places
 * (and the French State's addresses for the Nord).
 */
public final class ScreenPlacesProvider implements PlacesProvider {
    private final PlacesProvider google, ours;
    private final OwnPlacesProvider own;

    /** {@code google}: null without its key. {@code own}: our list, whose names are written on our map. */
    public ScreenPlacesProvider(PlacesProvider google, PlacesProvider ours, OwnPlacesProvider own) {
        this.google = google;
        this.ours = Objects.requireNonNull(ours);
        this.own = Objects.requireNonNull(own);
    }

    private PlacesProvider now() { return google != null && MapScreen.current() == MapProvider.GOOGLE ? google : ours; }

    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
        return now().suggestions(query, sessionToken, near);
    }

    @Override public GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException {
        return now().location(placeId, sessionToken);
    }

    /** Our own list, for the names written on our map. */
    public OwnPlacesProvider own() { return own; }

    @Override public String toString() { return "ScreenPlacesProvider[REDACTED]"; }
}
