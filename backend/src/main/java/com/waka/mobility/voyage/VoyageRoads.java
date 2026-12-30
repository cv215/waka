package com.waka.mobility.voyage;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import com.waka.geo.RoutePathProvider;
import com.waka.identity.admin.CameroonCities;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.HashMap;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The road between two towns of Ouimoon's list: distance, driving time and drawn shape, from town centre to town centre
 * (founder, 15 December 2026: « Google, 1 fois par jour »). One maps call a day at most for a pair of towns, shared by
 * every client, and never more than {@link #MAX_READS_A_DAY} in all: someone walking through all the pairs cannot spend
 * the allowance the prices of the city rides need, nor alone ({@link #PER_ACCOUNT_A_DAY}) the roads of the other clients.
 * Kept in memory only.
 */
public final class VoyageRoads {
    /** {@code road} is empty when no road joins the towns. */
    public record Road(long metres, int seconds, String path) { }
    private record Kept(Optional<Road> road, Instant at) { }

    static final Duration FRESH = Duration.ofDays(1);
    /** After a call without answer, nobody asks again for the same towns before this. */
    static final Duration RETRY = Duration.ofMinutes(10);
    static final int MAX_READS_A_DAY = 100;
    /** Roads nobody had opened yet today, for one account; the roads already read stay open to it without limit. */
    static final int PER_ACCOUNT_A_DAY = 15;

    private final RoutePathProvider roads;
    private final Clock clock;
    private final int perAccountADay, maxReadsADay;
    private final Map<String, Kept> kept = new ConcurrentHashMap<>();
    private final Map<String, Instant> failed = new ConcurrentHashMap<>();
    private final Object[] locks = new Object[16];
    private final Map<String, Integer> asked = new HashMap<>();
    private LocalDate day;
    private int reads;

    public VoyageRoads(RoutePathProvider roads, Clock clock) { this(roads, clock, PER_ACCOUNT_A_DAY, MAX_READS_A_DAY); }

    /** With other limits: the times of the voyages are read from our own engine, which costs nothing. */
    public VoyageRoads(RoutePathProvider roads, Clock clock, int perAccountADay, int maxReadsADay) {
        if (perAccountADay < 1 || maxReadsADay < perAccountADay) throw new IllegalArgumentException("VOYAGE_ROADS");
        this.roads = java.util.Objects.requireNonNull(roads);
        this.clock = java.util.Objects.requireNonNull(clock);
        this.perAccountADay = perAccountADay;
        this.maxReadsADay = maxReadsADay;
        for (int i = 0; i < locks.length; i++) locks[i] = new Object();
    }

    /**
     * The road of two different known towns, for this signed-in account; empty without any road between them, or when it
     * cannot be read now.
     */
    public Optional<Road> between(String account, String fromCity, String toCity) {
        java.util.Objects.requireNonNull(account);
        CameroonCities.City from = CameroonCities.city(fromCity), to = CameroonCities.city(toCity);
        if (from == null || to == null || from.code().equals(to.code())) return Optional.empty();
        // Founder, 20 December 2026: a road drawn for one map is never shown on the other.
        String key = com.waka.geo.MapScreen.current().wire() + ";" + from.code() + ">" + to.code();
        Kept known = kept.get(key);
        if (fresh(known)) return known.road();
        // Two people opening the same trip together: one call, the second waits for the first.
        synchronized (locks[Math.floorMod(key.hashCode(), locks.length)]) {
            known = kept.get(key);
            if (fresh(known)) return known.road();
            Instant miss = failed.get(key);
            if ((miss == null || !miss.plus(RETRY).isAfter(clock.instant())) && allowed(account)) {
                try {
                    var road = roads.road(centre(from), centre(to));
                    known = new Kept(road == null ? Optional.empty()
                            : Optional.of(new Road(road.metres(), road.seconds(), road.path())), clock.instant());
                    kept.put(key, known);
                    failed.remove(key);
                } catch (RouteUnavailableException unavailable) {
                    failed.put(key, clock.instant()); // yesterday's road, if any, is still the same road
                }
            }
            return known == null ? Optional.empty() : known.road();
        }
    }

    /**
     * Founder, 22 December 2026: the road between two places of the voyages list, whatever map the screen shows (the times
     * it gives are kept with the voyage). Empty for one place, or when no road joins them; {@link RouteUnavailableException}
     * when it cannot be read now (engine silent, or this account's new roads of the day used up): « try again later ».
     */
    public Optional<Road> betweenPlaces(String account, VoyagePlaces.Place from, VoyagePlaces.Place to) throws RouteUnavailableException {
        java.util.Objects.requireNonNull(account);
        if (from == null || to == null || from.id().equals(to.id())) return Optional.empty();
        String key = "lieux;" + from.id() + ">" + to.id();
        Kept known = kept.get(key);
        if (fresh(known)) return known.road();
        synchronized (locks[Math.floorMod(key.hashCode(), locks.length)]) {
            known = kept.get(key);
            if (fresh(known)) return known.road();
            Instant miss = failed.get(key);
            if ((miss == null || !miss.plus(RETRY).isAfter(clock.instant())) && allowed(account)) {
                try {
                    var road = roads.road(point(from.latitude(), from.longitude()), point(to.latitude(), to.longitude()));
                    known = new Kept(road == null ? Optional.empty()
                            : Optional.of(new Road(road.metres(), road.seconds(), road.path())), clock.instant());
                    kept.put(key, known);
                    failed.remove(key);
                    return known.road();
                } catch (RouteUnavailableException unavailable) {
                    failed.put(key, clock.instant());
                }
            }
            if (known != null) return known.road(); // yesterday's road is still the same road
            throw new RouteUnavailableException();
        }
    }

    private boolean fresh(Kept known) { return known != null && known.at().plus(FRESH).isAfter(clock.instant()); }

    private synchronized boolean allowed(String account) {
        LocalDate today = LocalDate.ofInstant(clock.instant(), ZoneOffset.UTC);
        if (!today.equals(day)) {
            day = today;
            reads = 0;
            asked.clear();
        }
        // A call without answer counts too: it was paid for, or it took the place of one.
        int mine = asked.getOrDefault(account, 0);
        if (mine >= perAccountADay || reads >= maxReadsADay || !roads.spare()) return false;
        asked.put(account, mine + 1);
        reads++;
        return true;
    }

    private static GeoPoint centre(CameroonCities.City city) { return point(city.lat(), city.lng()); }

    private static GeoPoint point(double latitude, double longitude) {
        return new GeoPoint(BigDecimal.valueOf(latitude), BigDecimal.valueOf(longitude));
    }
}
