package com.waka.mobility.ride;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import java.time.Duration;
import java.time.Instant;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The trip of a waiting client as drawn on the drivers' map, when the drivers' roads come from another service than the
 * clients': the shape of the quote is then not shown to them. One maps call per quote, shared by every driver asked for
 * it; one without answer is not asked again before a minute, and the proposal goes out without its line.
 */
final class DriverTrips {
    static final Duration RETRY = Duration.ofMinutes(1);
    private static final int KEPT = 500;
    private record Drawn(String path, Instant at) { @Override public String toString() { return "Drawn[REDACTED]"; } }

    private final RoutePathProvider paths;
    private final Map<String, Drawn> drawn = Collections.synchronizedMap(new LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, Drawn> eldest) { return size() > KEPT; }
    });

    DriverTrips(RoutePathProvider paths) { this.paths = paths; }

    /** Asked outside every transaction, like every maps call. */
    String of(String quote, GeoPoint pickup, GeoPoint dropoff, Instant now) {
        Drawn known;
        // Marked before the call: two drivers reading the same proposal together never ask twice.
        synchronized (drawn) {
            known = drawn.get(quote);
            if (known != null && (known.path != null || now.isBefore(known.at.plus(RETRY)))) return known.path;
            drawn.put(quote, new Drawn(null, now));
        }
        try {
            String path = paths.encodedPath(List.of(pickup, dropoff));
            drawn.put(quote, new Drawn(path, now));
            return path;
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            return null;
        }
    }
}
