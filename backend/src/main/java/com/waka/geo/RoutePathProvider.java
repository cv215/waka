package com.waka.geo;

import java.util.List;

/**
 * The drawn shape of a road route through ordered stops (first = start, last = end), as an encoded polyline
 * (Google's format). Only for display: distances and prices never come from it.
 */
public interface RoutePathProvider {
    /** Encoded polyline, or {@code null} when no road joins the stops. */
    String encodedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException;

    /**
     * What to do at a point of the road (founder, 15 December 2026: « Guidage dans Ouimoon »): {@code manoeuvre} one of
     * {@link #MANOEUVRES}, {@code exit} the exit of a roundabout, or null. No street name and no text of the provider:
     * the phone says its own sentence, in the driver's language.
     */
    record Step(GeoPoint at, String manoeuvre, Integer exit) { }
    /** The drawn shape and the manoeuvres along it, in order (empty when the provider gives none). */
    record Guided(String path, List<Step> steps) { }

    java.util.Set<String> MANOEUVRES = java.util.Set.of("left", "right", "slight_left", "slight_right", "sharp_left", "sharp_right",
            "uturn", "roundabout");

    /** The same single call as {@link #encodedPath}, with the manoeuvres; {@code null} when no road joins the stops. */
    default Guided guidedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
        String path = encodedPath(stops);
        return path == null ? null : new Guided(path, List.of());
    }

    /**
     * Whether a call may be spent on comfort (drawing again for a driver who took another road): the day's allowance is
     * shared with the prices, which must never run out because of it.
     */
    default boolean spare() { return true; }

    /** The road between two points: its length, its driving time without traffic, and its shape (null when none is given). */
    record Road(long metres, int seconds, String path) { }

    /**
     * One call for the three; {@code null} when no road joins the points. Without a maps provider (local trials only): the
     * straight line a third longer, at 60 km/h.
     */
    default Road road(GeoPoint from, GeoPoint to) throws RouteDistanceProvider.RouteUnavailableException {
        long metres = Math.round(CircleServiceArea.metres(from, to) * 4 / 3);
        return new Road(metres, Math.toIntExact(metres * 3600 / 60_000), encodedPath(List.of(from, to)));
    }

    /** Without a maps provider: straight segments between the stops (local trials only). */
    RoutePathProvider STRAIGHT = Polylines::encode;
}
