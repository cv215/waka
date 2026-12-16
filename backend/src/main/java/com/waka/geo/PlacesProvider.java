package com.waka.geo;

import java.util.List;

/** Address search for the pickup and drop-off, limited to Cameroon. What is typed and the points are never logged. */
public interface PlacesProvider {
    record Suggestion(String placeId, String mainText, String secondaryText) {
        @Override public String toString() { return "Suggestion[REDACTED]"; }
    }

    /** The search could not answer reliably, or today's allowance is spent. */
    final class PlacesUnavailableException extends Exception {
        public PlacesUnavailableException() { super("PLACES_UNAVAILABLE", null, false, false); }
    }

    /** At most five places for what was typed (2 to 100 characters), the closest to {@code near} (else the launch city) first. */
    List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException;

    /** The chosen place's point, six decimals; null when the place is not known. */
    GeoPoint location(String placeId, String sessionToken) throws PlacesUnavailableException;
}
