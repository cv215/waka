package com.waka.mobility.ride;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.geo.Polylines;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import com.waka.mobility.ride.PersistentRideService.StopView;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The road each driver follows, with its manoeuvres: through the clients he carries, else to his direction. Every new road
 * is one paid maps call taken from the allowance everyone shares, so each driver has his own limit: an account sending
 * jumping positions or a new direction every second cannot leave the clients without prices.
 */
final class DriverRoads {
    /** A driver farther than this from the drawn road took another one (the shape is an overview: a few tens of metres off). */
    static final double OFF_ROUTE_METRES = 150;
    /** A stop this near is being served: the road already drawn goes on past it. */
    static final double SERVED_METRES = 300;
    static final double ROUTE_MOVE_METRES = 300;
    private static final Duration OFF_ROUTE_SPACING = Duration.ofMinutes(1), ON_ROUTE_KEPT = Duration.ofMinutes(30), REFRESH = Duration.ofMinutes(5);
    /** A working day of rides, their new roads and a few detours; far from what one account would need to empty the allowance. */
    static final int PER_TEN_MINUTES = 6, PER_DAY = 80;
    private static final Duration FORGOTTEN_AFTER = Duration.ofDays(1);

    /** The road sent to the driver: its shape and its manoeuvres, both empty when none could be drawn. */
    record Road(String path, List<RoutePathProvider.Step> steps) {
        static final Road NONE = new Road(null, List.of());
        @Override public String toString() { return "Road[REDACTED]"; }
    }
    private record Drawn(String direction, List<StopView> tour, GeoPoint from, Instant at, String path, List<RoutePathProvider.Step> steps) {
        Road road() { return new Road(path, steps); }
        @Override public String toString() { return "Drawn[REDACTED]"; }
    }

    private final RoutePathProvider paths;
    private final Map<String, Drawn> drawn = new ConcurrentHashMap<>();
    private final Map<String, Deque<Instant>> asked = new ConcurrentHashMap<>();
    private volatile Instant swept = Instant.EPOCH;

    DriverRoads(RoutePathProvider paths) { this.paths = paths; }

    /** The driver is offline or goes nowhere: his road is forgotten, his limit is not. */
    void forget(String driver) { drawn.remove(driver); }

    int size() { return drawn.size() + asked.size(); }

    /** The road of this driver now; asked again only when {@link #keep} says so and his own limit leaves room. */
    Road road(String driver, GeoPoint position, List<StopView> tour, GeoPoint direction, Instant now) {
        sweep(now);
        if (tour.isEmpty() && direction == null) { forget(driver); return Road.NONE; }
        String towards = direction == null ? "-" : direction.canonical();
        Drawn known = drawn.get(driver);
        boolean same = known != null && known.direction.equals(towards) && known.tour.equals(tour);
        if (!same && goesOn(known, towards, tour, position)) {
            known = new Drawn(towards, tour, known.from, known.at, known.path, known.steps);
            drawn.put(driver, known);
            same = true;
        }
        boolean spare = paths.spare();
        if (same && keep(known.at, known.from, known.path, position, now, spare)) return known.road();
        Road waiting = same ? known.road() : Road.NONE;
        // Past the comfort share of the day, only a driver with paid clients gets a new road; prices keep the rest.
        if ((!spare && tour.isEmpty()) || !allowed(driver, now)) return waiting;
        List<GeoPoint> points = new ArrayList<>();
        points.add(position);
        for (StopView stop : tour) points.add(stop.point());
        if (direction != null) points.add(direction);
        try {
            RoutePathProvider.Guided guided = paths.guidedPath(points.size() > 12 ? points.subList(0, 12) : points);
            Drawn fresh = new Drawn(towards, List.copyOf(tour), position, now, guided == null ? null : guided.path(), guided == null ? List.of() : guided.steps());
            drawn.put(driver, fresh);
            return fresh.road();
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            // Asked again in a minute at the earliest, never at every position sent.
            if (same) drawn.put(driver, new Drawn(towards, known.tour, known.from, now, known.path, known.steps));
            return waiting;
        }
    }

    /** A client just got in or out where the car is: the rest of the same road is still the road to follow. */
    private static boolean goesOn(Drawn known, String towards, List<StopView> tour, GeoPoint position) {
        if (known == null || known.path == null || !known.direction.equals(towards)) return false;
        int served = known.tour.size() - tour.size();
        return served > 0 && known.tour.subList(served, known.tour.size()).equals(tour)
                && CircleServiceArea.metres(position, known.tour.get(served - 1).point()) <= SERVED_METRES;
    }

    private boolean allowed(String driver, Instant now) {
        Deque<Instant> mine = asked.computeIfAbsent(driver, d -> new ArrayDeque<>());
        synchronized (mine) {
            while (!mine.isEmpty() && !mine.peekFirst().isAfter(now.minus(FORGOTTEN_AFTER))) mine.removeFirst();
            if (mine.size() >= PER_DAY || mine.stream().filter(at -> at.isAfter(now.minus(Duration.ofMinutes(10)))).count() >= PER_TEN_MINUTES) return false;
            mine.addLast(now);
            return true;
        }
    }

    /** Once an hour at most: drivers who left without going offline are not kept forever. */
    private void sweep(Instant now) {
        if (now.isBefore(swept.plus(Duration.ofHours(1)))) return;
        swept = now;
        drawn.values().removeIf(d -> d.at.isBefore(now.minus(Duration.ofHours(2))));
        asked.values().removeIf(mine -> {
            synchronized (mine) { return mine.isEmpty() || mine.peekLast().isBefore(now.minus(FORGOTTEN_AFTER)); }
        });
    }

    /**
     * Founder, 15 December 2026 (« Guidage dans Ouimoon »): the driver who leaves the drawn road gets a new one after a minute
     * at most, when the day's maps allowance leaves room ({@code spare}) and within his own limit; one who follows it keeps it
     * for half an hour, where it was asked again every five minutes.
     */
    static boolean keep(Instant at, GeoPoint from, String path, GeoPoint position, Instant now, boolean spare) {
        if (path == null) return fresh(at, from, position, now);
        if (Polylines.metresTo(path, position) <= OFF_ROUTE_METRES) return now.isBefore(at.plus(ON_ROUTE_KEPT)) || fresh(at, from, position, now);
        return now.isBefore(at.plus(OFF_ROUTE_SPACING)) || (!spare && fresh(at, from, position, now));
    }

    /**
     * A drawn route is kept for five minutes; after that, only while the driver stays within {@link #ROUTE_MOVE_METRES}
     * of where it started (a car waiting at a pickup does not need a new maps call: its route has not changed).
     */
    static boolean fresh(Instant at, GeoPoint from, GeoPoint position, Instant now) {
        if (now.isBefore(at.plus(REFRESH))) return true;
        return from != null && position != null && CircleServiceArea.metres(from, position) < ROUTE_MOVE_METRES;
    }
}
