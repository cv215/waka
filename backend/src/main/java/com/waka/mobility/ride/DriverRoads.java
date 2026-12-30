package com.waka.mobility.ride;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.geo.Polylines;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import com.waka.geo.RoutePathProvider.Tour;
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
 * The road each driver follows: through the clients he carries, else to his direction. Every new road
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
    /**
     * For a tour that has just changed (a client taken, dropped off or lost): four shared clients taken in a row, after a few
     * detours, left the driver without any road to follow for ten minutes (seen on 29 December 2026). The day's limit stays.
     */
    static final int CLIENTS_PER_TEN_MINUTES = 14;
    private static final Duration FORGOTTEN_AFTER = Duration.ofDays(1);

    private record Drawn(String direction, List<StopView> tour, GeoPoint from, Instant at, Tour drawing, boolean retry) {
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

    /** The road of this driver now (encoded polyline), or null when none could be drawn; asked again only when {@link #keep} says so and his own limit leaves room. */
    String road(String driver, GeoPoint position, List<StopView> tour, GeoPoint direction, Instant now) {
        return drawing(driver, position, tour, direction, now).path();
    }

    Tour drawing(String driver, GeoPoint position, List<StopView> tour, GeoPoint direction, Instant now) {
        sweep(now);
        if (tour.isEmpty() && direction == null) { forget(driver); return Tour.EMPTY; }
        String towards = direction == null ? "-" : direction.canonical();
        Drawn known = drawn.get(driver);
        boolean same = known != null && known.direction.equals(towards) && known.tour.equals(tour);
        if (!same && goesOn(known, towards, tour, position)) {
            int served = known.tour.size() - tour.size();
            var legs = known.drawing.legs();
            var remaining = legs.size() >= served ? legs.subList(served, legs.size()) : List.<List<GeoPoint>>of();
            known = new Drawn(towards, List.copyOf(tour), known.from, known.at,
                    new Tour(known.drawing.path(), remaining), known.retry);
            drawn.put(driver, known);
            same = true;
        }
        boolean spare = paths.spare();
        // A passenger is on board when his drop-off remains without a pickup. A real deviation
        // then redraws on this GPS fix, still bounded by the daily quota and the provider retry delay.
        boolean prompt = same && !known.retry && spare && tour.stream().anyMatch(stop ->
                "dropoff".equals(stop.kind()) && tour.stream().noneMatch(s ->
                        "pickup".equals(s.kind()) && s.reservationId().equals(stop.reservationId())));
        if (same && keep(known.at, known.from, known.drawing.path(), position, now, spare, prompt)) return known.drawing;
        Tour waiting = same ? known.drawing : Tour.EMPTY;
        // Past the comfort share of the day, only a driver with paid clients gets a new road; prices keep the rest.
        if ((!spare && tour.isEmpty()) || !allowed(driver, now, same || tour.isEmpty() ? PER_TEN_MINUTES : CLIENTS_PER_TEN_MINUTES)) return waiting;
        List<GeoPoint> points = new ArrayList<>();
        points.add(position);
        for (StopView stop : tour) points.add(stop.point());
        if (direction != null) points.add(direction);
        try {
            List<GeoPoint> stops = points.size() > 12 ? points.subList(0, 12) : points;
            Tour drawing = paths.tour(stops);
            if (drawing.legs().size() != stops.size() - 1) drawing = new Tour(drawing.path(), List.of());
            drawn.put(driver, new Drawn(towards, List.copyOf(tour), position, now, drawing, false));
            return drawing;
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            // Asked again in a minute at the earliest, never at every position sent.
            if (same) drawn.put(driver, new Drawn(towards, known.tour, known.from, now, known.drawing, true));
            return waiting;
        }
    }

    /** A client just got in or out where the car is: the rest of the same road is still the road to follow. */
    private static boolean goesOn(Drawn known, String towards, List<StopView> tour, GeoPoint position) {
        if (known == null || known.drawing.path() == null || !known.direction.equals(towards)) return false;
        int served = known.tour.size() - tour.size();
        return served > 0 && known.tour.subList(served, known.tour.size()).equals(tour)
                && CircleServiceArea.metres(position, known.tour.get(served - 1).point()) <= SERVED_METRES;
    }

    private boolean allowed(String driver, Instant now, int perTenMinutes) {
        Deque<Instant> mine = asked.computeIfAbsent(driver, d -> new ArrayDeque<>());
        synchronized (mine) {
            while (!mine.isEmpty() && !mine.peekFirst().isAfter(now.minus(FORGOTTEN_AFTER))) mine.removeFirst();
            if (mine.size() >= PER_DAY || mine.stream().filter(at -> at.isAfter(now.minus(Duration.ofMinutes(10)))).count() >= perTenMinutes) return false;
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
     * The driver who leaves the drawn road gets a new one after a minute
     * at most, when the day's maps allowance leaves room ({@code spare}) and within his own limit; one who follows it keeps it
     * for half an hour, where it was asked again every five minutes.
     */
    static boolean keep(Instant at, GeoPoint from, String path, GeoPoint position, Instant now, boolean spare) {
        return keep(at, from, path, position, now, spare, false);
    }

    private static boolean keep(Instant at, GeoPoint from, String path, GeoPoint position, Instant now, boolean spare, boolean prompt) {
        if (path == null) return fresh(at, from, position, now);
        if (Polylines.metresTo(path, position) <= OFF_ROUTE_METRES) return now.isBefore(at.plus(ON_ROUTE_KEPT)) || fresh(at, from, position, now);
        if (prompt) return false;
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
