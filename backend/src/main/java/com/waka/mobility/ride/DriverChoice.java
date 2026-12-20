package com.waka.mobility.ride;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.geo.PickupTimeProvider;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import java.time.Duration;
import java.time.Instant;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.PriorityQueue;
import java.util.UUID;

/**
 * The driver a search is offered to: the one who reaches the client first by road, within {@link #pickupWithin} and on his way
 * (R13, R15). Founder, 15 December 2026: the same driver as before for fewer paid maps calls. A road time is asked only
 * of a driver who could be faster than the best one found, and the directions only for the one about to be chosen.
 */
final class DriverChoice {
    /** At most this many more drivers are weighed per round, the nearest in a straight line first. */
    static final int NEW_TIMINGS_PER_ROUND = 5;
    /**
     * What is known of a driver for a search is kept for this long while he stays within {@link #TIMING_MOVE_METRES} of
     * where he was weighed: the client's screen reads the search every few seconds, each read weighing the same drivers.
     */
    static final Duration TIMING_KEEP = Duration.ofSeconds(60);
    static final double TIMING_MOVE_METRES = 250;
    /** Stored detours are bounded (database check); longer ones are recorded at this value. */
    static final int DETOUR_RECORD_LIMIT = 7200;
    /** 90 km/h in a straight line: nobody is faster, as for {@link PersistentRideService#MAX_PICKUP_STRAIGHT_METRES}. */
    private static final double FASTEST_METRES_PER_SECOND = PersistentRideService.MAX_PICKUP_STRAIGHT_METRES / PersistentRideService.MAX_PICKUP_SECONDS;
    private static final int SIZE = 5000;

    /** {@code destination}: the direction the driver gave, or null. */
    record Candidate(String driver, GeoPoint position, GeoPoint destination) {
        @Override public String toString() { return "Candidate[REDACTED]"; }
    }
    /**
     * One read of the search. {@code near}: the drivers who can take it, the nearest in a straight line first.
     * {@code tripSeconds}: the client's trip by road, measured for its price, or null when no longer known.
     */
    record Round(UUID search, GeoPoint pickup, GeoPoint dropoff, Integer tripSeconds, List<Candidate> near, Instant now) {
        @Override public String toString() { return "Round[REDACTED]"; }
    }
    /** GONE: those chosen were no longer free; WAITING: a nearer driver is weighed at the next round first. */
    enum Outcome { OFFERED, GONE, WAITING, NOBODY }
    /** Offers the ride to this driver; false when he can no longer take it: the next one is then chosen. */
    interface Offer { boolean made(String driver, int pickupSeconds, int detourSeconds); }

    /** {@code seconds}: his road time, null until asked; {@code detour}: null until his direction is checked; {@code refused}: not proposable. */
    private record Weighed(GeoPoint position, GeoPoint destination, Instant at, Integer seconds, Integer detour, boolean refused) {
        Weighed refuse() { return new Weighed(position, destination, at, seconds, detour, true); }
        Weighed timed(int seconds) { return new Weighed(position, destination, at, seconds, destination == null ? 0 : null, false); }
        Weighed onHisWay(int detour) { return new Weighed(position, destination, at, seconds, detour, false); }
        @Override public String toString() { return "Weighed[REDACTED]"; }
    }
    private record Place(String driver, double metres, Weighed weighed, double atLeast) { }

    private final PickupTimeProvider roads;
    private final Map<String, Weighed> weighed = Collections.synchronizedMap(new LinkedHashMap<>(256, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, Weighed> eldest) { return size() > SIZE; }
    });

    private volatile java.util.function.IntSupplier longest = () -> PersistentRideService.MAX_PICKUP_SECONDS;

    DriverChoice(PickupTimeProvider roads) { this.roads = Objects.requireNonNull(roads); }

    /** The longest road time to a client, as the maps service in use counts it. */
    void pickupWithin(int seconds) { longest = () -> seconds; }

    /** Read at each search: the drivers' map of the moment (founder, 20 December 2026). */
    void pickupWithin(java.util.function.IntSupplier seconds) { longest = java.util.Objects.requireNonNull(seconds); }

    /** Null: to be weighed, as one of the round's {@link #NEW_TIMINGS_PER_ROUND}; false: not proposable for the minute. */
    Boolean known(UUID search, Candidate driver, Instant now) {
        Weighed kept = kept(search, driver, now);
        return kept == null ? null : !kept.refused();
    }

    /** Asks the maps as it goes: to be called outside any transaction. */
    Outcome choose(Round round, Offer offer) {
        // The fastest first; at the same time, whoever is not timed yet, then the order of the accounts.
        var pool = new PriorityQueue<Place>(Comparator.comparingDouble(Place::atLeast)
                .thenComparing(p -> p.weighed().seconds() != null).thenComparing(Place::driver));
        int more = 0;
        // The nearest driver (straight line) still waiting to be weighed, if any.
        double waiting = Double.MAX_VALUE;
        for (Candidate c : round.near()) {
            double metres = CircleServiceArea.metres(c.position(), round.pickup());
            Weighed known = kept(round.search(), c, round.now());
            if (known == null) {
                if (more >= NEW_TIMINGS_PER_ROUND) { waiting = Math.min(waiting, metres); continue; }
                more++;
                known = keep(round.search(), c.driver(), new Weighed(c.position(), c.destination(), round.now(), null, null, false));
            }
            if (!known.refused()) pool.add(place(c.driver(), metres, known, round.pickup()));
        }
        boolean offered = false;
        while (!pool.isEmpty()) {
            Place first = pool.poll();
            if (first.weighed().seconds() == null) {
                Weighed timed = keep(round.search(), first.driver(), time(first.weighed(), round.pickup()));
                if (!timed.refused()) pool.add(place(first.driver(), first.metres(), timed, round.pickup()));
                continue;
            }
            Weighed best = first.weighed();
            if (best.detour() == null) {
                best = keep(round.search(), first.driver(), direct(best, round));
                if (best.refused()) continue;
            }
            // Nobody is proposed while a driver nearer in a straight line waits to be weighed: the next read weighs him.
            if (!offered && waiting < first.metres()) return Outcome.WAITING;
            offered = true;
            if (offer.made(first.driver(), best.seconds(), best.detour())) return Outcome.OFFERED;
        }
        return offered ? Outcome.GONE : waiting < Double.MAX_VALUE ? Outcome.WAITING : Outcome.NOBODY;
    }

    private static Place place(String driver, double metres, Weighed weighed, GeoPoint pickup) {
        return new Place(driver, metres, weighed, weighed.seconds() != null ? weighed.seconds()
                : Math.ceil(CircleServiceArea.metres(weighed.position(), pickup) / FASTEST_METRES_PER_SECOND));
    }

    /** A failure is kept as « not proposable » too: a day's allowance spent is not asked again at every read. */
    private Weighed time(Weighed driver, GeoPoint pickup) {
        try {
            Integer seconds = roads.pickupSeconds(driver.position(), pickup);
            return seconds == null || seconds < 0 || seconds > longest.getAsInt() ? driver.refuse() : driver.timed(seconds);
        } catch (RouteUnavailableException | RuntimeException unavailable) { return driver.refuse(); }
    }

    /**
     * R15: the client's trip must lead towards the driver's direction (the drop-off leaves him no more than two minutes
     * farther from it than the pickup). The detour shown to the driver: position, pickup, drop-off, direction, against
     * position, direction.
     */
    private Weighed direct(Weighed driver, Round round) {
        try {
            Integer fromPickup = roads.pickupSeconds(round.pickup(), driver.destination());
            if (fromPickup == null) return driver.refuse();
            Integer onward = roads.pickupSeconds(round.dropoff(), driver.destination());
            if (onward == null || onward > fromPickup + PersistentRideService.MAX_AWAY_SECONDS) return driver.refuse();
            Integer ride = round.tripSeconds() != null ? round.tripSeconds() : roads.pickupSeconds(round.pickup(), round.dropoff());
            Integer direct = ride == null ? null : roads.pickupSeconds(driver.position(), driver.destination());
            if (direct == null) return driver.refuse();
            return driver.onHisWay(Math.min(DETOUR_RECORD_LIMIT, Math.max(0, driver.seconds() + ride + onward - direct)));
        } catch (RouteUnavailableException | RuntimeException unavailable) { return driver.refuse(); }
    }

    private Weighed kept(UUID search, Candidate driver, Instant now) {
        Weighed known = weighed.get(key(search, driver.driver()));
        return known != null && now.isBefore(known.at().plus(TIMING_KEEP)) && Objects.equals(known.destination(), driver.destination())
                && CircleServiceArea.metres(known.position(), driver.position()) < TIMING_MOVE_METRES ? known : null;
    }
    private Weighed keep(UUID search, String driver, Weighed now) { weighed.put(key(search, driver), now); return now; }
    private static String key(UUID search, String driver) { return search + "|" + driver; }

    @Override public String toString() { return "DriverChoice[REDACTED]"; }
}
