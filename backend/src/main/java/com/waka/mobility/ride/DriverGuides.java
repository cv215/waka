package com.waka.mobility.ride;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.TurnByTurn;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The voice guide of each driver (K69): a road from our own engine when he starts, leaves it by more than 50 m, or his
 * next stop changes. The engine is free but shared by everyone on one machine, so each driver has his own limit, as
 * {@link DriverRoads} has for the maps: a phone that asks at every position, or a stranger's script, cannot take the
 * engine from the other drivers. The same question asked again within a few seconds gets the road already computed.
 */
final class DriverGuides {
    /** A whole day of rides with their detours; the app asks the same leg again 15 seconds apart at the most (40 in 10 minutes). */
    static final int PER_TEN_MINUTES = 40, PER_DAY = 400;
    /** Asked again sooner than this, from nearly the same place to the same stops: the road already computed. */
    static final Duration SAME_QUESTION = Duration.ofSeconds(10);
    static final double SAME_PLACE_METRES = 25;
    private static final Duration FORGOTTEN_AFTER = Duration.ofDays(1);

    private record Last(String ride, List<GeoPoint> stops, Instant at, TurnByTurn.Guide guide) {
        @Override public String toString() { return "Last[REDACTED]"; }
    }

    private final Map<String, Last> last = new ConcurrentHashMap<>();
    private final Map<String, Deque<Instant>> asked = new ConcurrentHashMap<>();
    private volatile Instant swept = Instant.EPOCH;

    /**
     * The road of this driver through {@code stops} (his position first), or null when no road joins them.
     * Throws {@link RideException.Code#TOO_MANY_GUIDES} past his own limit, {@link RideException.Code#SERVICE_UNAVAILABLE}
     * when the engine cannot answer.
     */
    TurnByTurn.Guide guide(String driver, String ride, List<GeoPoint> stops, TurnByTurn engine, Instant now) {
        sweep(now);
        Last known = last.get(driver);
        if (known != null && known.ride.equals(ride) && now.isBefore(known.at.plus(SAME_QUESTION)) && sameRoad(known.stops, stops)) {
            return known.guide;
        }
        if (!allowed(driver, now)) throw new RideException(RideException.Code.TOO_MANY_GUIDES);
        TurnByTurn.Guide guide;
        try {
            guide = engine.guide(stops);
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            throw new RideException(RideException.Code.SERVICE_UNAVAILABLE);
        }
        last.put(driver, new Last(ride, List.copyOf(stops), now, guide));
        return guide;
    }

    int size() { return last.size() + asked.size(); }

    /** The same stops, and a start within a few metres. */
    private static boolean sameRoad(List<GeoPoint> before, List<GeoPoint> now) {
        if (before.size() != now.size() || CircleServiceArea.metres(before.getFirst(), now.getFirst()) > SAME_PLACE_METRES) return false;
        return before.subList(1, before.size()).equals(now.subList(1, now.size()));
    }

    private boolean allowed(String driver, Instant now) {
        // Counted inside the map's own lock: the hourly sweep cannot take the list away between reading and adding.
        boolean[] yes = {false};
        asked.compute(driver, (d, mine) -> {
            Deque<Instant> list = mine == null ? new ArrayDeque<>() : mine;
            synchronized (list) {
                while (!list.isEmpty() && !list.peekFirst().isAfter(now.minus(FORGOTTEN_AFTER))) list.removeFirst();
                if (list.size() < PER_DAY && list.stream().filter(at -> at.isAfter(now.minus(Duration.ofMinutes(10)))).count() < PER_TEN_MINUTES) {
                    list.addLast(now);
                    yes[0] = true;
                }
            }
            return list;
        });
        return yes[0];
    }

    /** Once an hour at most: the roads of drivers who stopped asking are not kept. */
    private void sweep(Instant now) {
        if (now.isBefore(swept.plus(Duration.ofHours(1)))) return;
        swept = now;
        last.values().removeIf(l -> l.at.isBefore(now.minus(Duration.ofHours(1))));
        asked.values().removeIf(mine -> {
            synchronized (mine) { return mine.isEmpty() || mine.peekLast().isBefore(now.minus(FORGOTTEN_AFTER)); }
        });
    }
}
