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
     * The same drawing, with one section per pair of stops when the provider supplies their boundaries.
     * An overview alone is never split by guessing which crossing is somebody's destination.
     */
    record Tour(String path, List<List<GeoPoint>> legs) {
        public static final Tour EMPTY = new Tour(null, List.of());
        public Tour { legs = legs.stream().map(List::copyOf).toList(); }
        @Override public String toString() { return "Tour[REDACTED]"; }
    }

    default Tour tour(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
        return new Tour(encodedPath(stops), List.of());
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
