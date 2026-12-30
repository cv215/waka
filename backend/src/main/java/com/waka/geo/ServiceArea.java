package com.waka.geo;

/** The served territory is still to be established (R10): no implementation is assembled by default. */
public interface ServiceArea {
    boolean covers(GeoPoint point);

    /** Whether one ride may go from {@code origin} to {@code destination}: both served (and, where it matters, in the same region). */
    default boolean joins(GeoPoint origin, GeoPoint destination) { return covers(origin) && covers(destination); }
}
