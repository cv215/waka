package com.waka.mobility.ride;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.geo.PickupTimeProvider;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import com.waka.mobility.ride.DriverChoice.Candidate;
import com.waka.mobility.ride.DriverChoice.Outcome;
import com.waka.mobility.ride.DriverChoice.Round;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Random;
import java.util.Set;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 15 December 2026: fewer paid calls to Google when many drivers are near, the driver chosen unchanged.
 * {@link Before} is the choice as it was written until that day, kept here word for word as the reference.
 */
class DriverChoiceTest {
    private static final GeoPoint PICKUP = at(0, 0), DROPOFF = at(4000, 0), FAR_EAST = at(9000, 0), FAR_WEST = at(-9000, 0);
    private final Instant now = Instant.parse("2026-12-15T21:00:00Z");
    private final UUID search = UUID.randomUUID();
    private final Roads roads = new Roads();
    private final DriverChoice choice = new DriverChoice(roads);

    /** Metres east and north of the client. */
    private static GeoPoint at(double east, double north) {
        return new GeoPoint(BigDecimal.valueOf(3.848 + north / 111_320).setScale(6, RoundingMode.HALF_UP),
                BigDecimal.valueOf(11.502 + east / (111_320 * Math.cos(Math.toRadians(3.848)))).setScale(6, RoundingMode.HALF_UP));
    }
    private Round round(Integer trip, Candidate... drivers) { return new Round(search, PICKUP, DROPOFF, trip, List.of(drivers), now); }
    private record Offered(String driver, int seconds, int detour) { }

    /** Roads whose time depends only on the two points, never faster than 25 m/s in a straight line; every call is counted. */
    private static class Roads implements PickupTimeProvider {
        final List<String> asked = new ArrayList<>();
        final Set<String> missing = new HashSet<>();
        final Map<String, Integer> fixed = new HashMap<>();
        /** What Google counts: the same trip asked again within minutes is answered from memory (CachedPickupTimes). */
        int paid() { return new HashSet<>(asked).size(); }
        static String key(GeoPoint a, GeoPoint b) { return a.canonical() + ">" + b.canonical(); }
        @Override public Integer pickupSeconds(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
            String key = key(from, to);
            asked.add(key);
            if (missing.contains(key)) { if (key.hashCode() % 2 == 0) throw new RouteUnavailableException(); return null; }
            if (fixed.containsKey(key)) return fixed.get(key);
            double speed = 4 + Math.floorMod(key.hashCode(), 1000) / 1000.0 * 20;
            return (int) Math.ceil(CircleServiceArea.metres(from, to) / speed);
        }
    }

    // ---- The same driver, round after round ----

    @Test void theDriverChosenIsTheOneChosenBefore() {
        Random random = new Random(20261215);
        int offers = 0, before = 0, after = 0;
        for (int town = 0; town < 3000; town++) {
            Roads old = new Roads(), recent = new Roads();
            Before reference = new Before(old);
            DriverChoice tried = new DriverChoice(recent);
            UUID id = UUID.randomUUID();
            GeoPoint dropoff = at(random.nextInt(-8000, 8000), random.nextInt(-8000, 8000));
            double spread = List.of(500, 2000, 8000, 14000).get(random.nextInt(4));
            List<Candidate> drivers = new ArrayList<>();
            for (int d = 0, many = random.nextInt(0, 25); d < many; d++) {
                drivers.add(new Candidate("chauffeur-" + d, at(random.nextDouble(-spread, spread), random.nextDouble(-spread, spread)),
                        random.nextBoolean() ? null : at(random.nextInt(-9000, 9000), random.nextInt(-9000, 9000))));
            }
            for (Candidate c : drivers) {
                if (c.destination() != null && random.nextInt(12) == 0) for (Roads r : List.of(old, recent)) r.missing.add(Roads.key(c.position(), c.destination()));
                if (random.nextInt(15) == 0) for (Roads r : List.of(old, recent)) r.missing.add(Roads.key(c.position(), PICKUP));
            }
            drivers.sort(Comparator.comparingDouble((Candidate c) -> CircleServiceArea.metres(c.position(), PICKUP)).thenComparing(Candidate::driver));
            Set<String> answered = new HashSet<>();
            for (int round = 0; round < 8; round++) {
                Instant at = now.plusSeconds(round * 4L);
                List<Candidate> left = drivers.stream().filter(c -> !answered.contains(c.driver())).toList();
                // One chosen driver in ten is no longer free when the proposal leaves.
                Set<String> busy = new HashSet<>();
                for (Candidate c : left) if (random.nextInt(10) == 0) busy.add(c.driver());
                Offered[] first = new Offered[1], second = new Offered[1];
                Outcome said = reference.choose(id, PICKUP, dropoff, left, at, (d, s, w) -> { if (busy.contains(d)) return false; first[0] = new Offered(d, s, w); return true; });
                Outcome says = tried.choose(new Round(id, PICKUP, dropoff, null, left, at), (d, s, w) -> { if (busy.contains(d)) return false; second[0] = new Offered(d, s, w); return true; });
                assertEquals(first[0], second[0], "town " + town + ", round " + round);
                assertEquals(said, says, "town " + town + ", round " + round);
                if (first[0] != null) { offers++; answered.add(first[0].driver()); }
            }
            assertTrue(recent.paid() <= old.paid(), "town " + town + ": " + recent.paid() + " calls instead of " + old.paid());
            before += old.paid();
            after += recent.paid();
        }
        assertTrue(offers > 8000, "offers " + offers);
        System.out.println("DRIVER_CHOICE_REFUSALS offers=" + offers + " callsBefore=" + before + " callsAfter=" + after);
        assertTrue(after < before, after + " calls instead of " + before);
    }

    /** Founder, 16 December 2026 (« 12 min 30 »): the limit counted with Mapbox's times; ten minutes otherwise. */
    @Test void theLongestWayToAClientFollowsTheMapsService() {
        Candidate near = new Candidate("chauffeur", at(3000, 0), null);
        for (int[] c : new int[][] { { 0, 600, 1 }, { 0, 601, 0 }, { 750, 750, 1 }, { 750, 751, 0 } }) {
            Roads slow = new Roads();
            slow.fixed.put(Roads.key(near.position(), PICKUP), c[1]);
            DriverChoice tried = new DriverChoice(slow);
            if (c[0] > 0) tried.pickupWithin(c[0]);
            List<Offered> offered = new ArrayList<>();
            Outcome said = tried.choose(round(null, near), (d, s, w) -> offered.add(new Offered(d, s, w)));
            assertEquals(c[2] == 1 ? Outcome.OFFERED : Outcome.NOBODY, said, c[1] + " seconds");
            assertEquals(c[2], offered.size());
        }
    }

    /** An ordinary ride in a busy town: twelve drivers within three kilometres, half with a direction; five out of six accept. */
    @Test void anOrdinaryRideInABusyTownCostsHalfTheCalls() {
        Random random = new Random(15);
        int before = 0, after = 0, rides = 300;
        for (int ride = 0; ride < rides; ride++) {
            Roads old = new Roads(), recent = new Roads();
            Before reference = new Before(old);
            DriverChoice tried = new DriverChoice(recent);
            UUID id = UUID.randomUUID();
            GeoPoint dropoff = at(random.nextInt(-5000, 5000), random.nextInt(-5000, 5000));
            List<Candidate> drivers = new ArrayList<>();
            for (int d = 0; d < 12; d++) drivers.add(new Candidate("chauffeur-" + d, at(random.nextDouble(-3000, 3000), random.nextDouble(-3000, 3000)),
                    d % 2 == 0 ? at(random.nextInt(-9000, 9000), random.nextInt(-9000, 9000)) : null));
            drivers.sort(Comparator.comparingDouble((Candidate c) -> CircleServiceArea.metres(c.position(), PICKUP)));
            // The price has measured the trip already: the new choice is given its time, the old one asked for it.
            int trip = Math.toIntExact(Math.round(CircleServiceArea.metres(PICKUP, dropoff) / 7));
            Set<String> refused = new HashSet<>();
            for (int round = 0; round < 20; round++) {
                List<Candidate> left = drivers.stream().filter(c -> !refused.contains(c.driver())).toList();
                String[] chosen = new String[2];
                reference.choose(id, PICKUP, dropoff, left, now, (d, s, w) -> { chosen[0] = d; return true; });
                tried.choose(new Round(id, PICKUP, dropoff, trip, left, now), (d, s, w) -> { chosen[1] = d; return true; });
                assertEquals(chosen[0], chosen[1]);
                if (chosen[0] == null) continue;
                if (random.nextInt(6) != 0) break;
                refused.add(chosen[0]);
            }
            before += old.paid();
            after += recent.paid();
        }
        System.out.println("DRIVER_CHOICE_ORDINARY callsBefore=" + (double) before / rides + " callsAfter=" + (double) after / rides);
        assertTrue(after * 2 <= before, after + " calls instead of " + before);
    }

    // ---- Where the calls are saved ----

    @Test void theDirectionsAreAskedOnlyForTheDriverWhoWouldBeChosen() {
        Candidate near = new Candidate("a", at(300, 0), FAR_EAST), next = new Candidate("b", at(400, 0), FAR_EAST), third = new Candidate("c", at(500, 0), FAR_WEST);
        roads.fixed.put(Roads.key(near.position(), PICKUP), 60);
        roads.fixed.put(Roads.key(next.position(), PICKUP), 70);
        roads.fixed.put(Roads.key(third.position(), PICKUP), 80);
        List<Offered> offered = new ArrayList<>();
        assertEquals(Outcome.OFFERED, choice.choose(round(null, near, next, third), (d, s, w) -> offered.add(new Offered(d, s, w))));
        assertEquals("a", offered.getFirst().driver());
        // Three pickups; then, for him alone: pickup to his direction, drop-off to his direction, the client's trip, his own way.
        assertEquals(7, roads.asked.size(), roads.asked.toString());
    }

    @Test void theClientsTripMeasuredForThePriceIsNotAskedAgain() {
        Candidate jean = new Candidate("a", at(300, 0), FAR_EAST);
        int[] detour = new int[1];
        assertEquals(Outcome.OFFERED, choice.choose(round(480, jean), (d, s, w) -> { detour[0] = w; return true; }));
        assertFalse(roads.asked.contains(Roads.key(PICKUP, DROPOFF)));
        assertEquals(4, roads.asked.size());
        Roads same = new Roads();
        try {
            assertEquals(same.pickupSeconds(jean.position(), PICKUP) + 480 + same.pickupSeconds(DROPOFF, FAR_EAST)
                    - same.pickupSeconds(jean.position(), FAR_EAST), detour[0]);
        } catch (RouteUnavailableException never) { throw new AssertionError(never); }
    }

    @Test void aDriverGoingTheOtherWayCostsNoMoreThanTheCheckOfHisDirection() {
        Candidate away = new Candidate("a", at(300, 0), FAR_WEST);
        roads.fixed.put(Roads.key(PICKUP, FAR_WEST), 600);
        roads.fixed.put(Roads.key(DROPOFF, FAR_WEST), 721);
        assertEquals(Outcome.NOBODY, choice.choose(round(null, away), (d, s, w) -> fail("not his way")));
        assertEquals(3, roads.asked.size());
        assertEquals(Boolean.FALSE, choice.known(search, away, now));
        // Two minutes farther is still his way (R15).
        UUID other = UUID.randomUUID();
        roads.fixed.put(Roads.key(DROPOFF, FAR_WEST), 720);
        assertEquals(Outcome.OFFERED, choice.choose(new Round(other, PICKUP, DROPOFF, null, List.of(away), now), (d, s, w) -> true));
    }

    @Test void aDriverTooFarToBeFasterIsNotTimed() {
        Candidate here = new Candidate("a", at(500, 0), null), far = new Candidate("b", at(4000, 0), null);
        roads.fixed.put(Roads.key(here.position(), PICKUP), 100);
        assertEquals(Outcome.OFFERED, choice.choose(round(null, here, far), (d, s, w) -> "a".equals(d)));
        assertEquals(1, roads.asked.size(), "4 km in less than 100 s is no car in town");
        assertEquals(Boolean.TRUE, choice.known(search, far, now), "weighed all the same: he leaves his place among the five to the next ones");
        assertEquals(Outcome.OFFERED, choice.choose(round(null, far), (d, s, w) -> "b".equals(d)));
        assertEquals(2, roads.asked.size());
    }

    // ---- What was already kept ----

    @Test void aTimeIsReusedForAMinuteWhileTheDriverStaysThere() {
        Candidate jean = new Candidate("a", at(500, 0), null), moved = new Candidate("a", at(700, 0), null), gone = new Candidate("a", at(760, 0), null);
        choice.choose(round(null, jean), (d, s, w) -> true);
        assertEquals(Boolean.TRUE, choice.known(search, moved, now.plusSeconds(59)));
        assertNull(choice.known(search, moved, now.plusSeconds(60)));
        assertNull(choice.known(search, gone, now.plusSeconds(1)));
        assertNull(choice.known(search, new Candidate("a", at(500, 0), FAR_EAST), now), "a new direction");
        assertNull(choice.known(UUID.randomUUID(), jean, now), "another search");
    }

    @Test void nobodyIsOfferedWhileANearerDriverWaitsForHisTime() {
        Candidate[] drivers = new Candidate[6];
        for (int i = 0; i < 6; i++) drivers[i] = new Candidate("chauffeur-" + i, at(1000 + i, 0), null);
        for (int i = 0; i < 5; i++) roads.missing.add(Roads.key(drivers[i].position(), PICKUP));
        assertEquals(Outcome.WAITING, choice.choose(round(null, drivers), (d, s, w) -> fail("the sixth is not timed yet")));
        assertEquals(5, roads.asked.size());
        assertEquals(Outcome.OFFERED, choice.choose(round(null, drivers), (d, s, w) -> "chauffeur-5".equals(d)));
    }

    @Test void nobodyAroundIsSaidOnlyWhenNobodyCouldBeChosen() {
        assertEquals(Outcome.NOBODY, choice.choose(round(null), (d, s, w) -> fail("nobody")));
        Candidate jean = new Candidate("a", at(500, 0), null);
        assertEquals(Outcome.GONE, choice.choose(round(null, jean), (d, s, w) -> false), "he was there a moment ago");
    }

    /** The choice until 15 December 2026, as it was. */
    private static final class Before {
        private record Timing(GeoPoint position, GeoPoint destination, Integer seconds, int detour, Instant at) { }
        private record Timed(String driver, int seconds, int detour) { }
        private final Map<String, Timing> timings = new HashMap<>();
        private final PickupTimeProvider pickupTimes;
        private Before(PickupTimeProvider pickupTimes) { this.pickupTimes = pickupTimes; }

        private Outcome choose(UUID searchId, GeoPoint pickup, GeoPoint dropoff, List<Candidate> near, Instant now, DriverChoice.Offer offer) {
            List<Timed> timed = new ArrayList<>();
            int asked = 0;
            double waitingMetres = Double.MAX_VALUE;
            Map<String, Double> metresOf = new HashMap<>();
            for (Candidate c : near) {
                double metres = CircleServiceArea.metres(c.position(), pickup);
                metresOf.put(c.driver(), metres);
                String timingKey = searchId + "|" + c.driver();
                Timing known = timings.get(timingKey);
                if (known != null && now.isBefore(known.at().plus(Duration.ofSeconds(60))) && Objects.equals(known.destination(), c.destination())
                        && CircleServiceArea.metres(known.position(), c.position()) < 250) {
                    if (known.seconds() != null) timed.add(new Timed(c.driver(), known.seconds(), known.detour()));
                    continue;
                }
                if (asked >= 5) { waitingMetres = Math.min(waitingMetres, metres); continue; }
                asked++;
                Timing refused = new Timing(c.position(), c.destination(), null, 0, now);
                try {
                    Integer seconds = pickupTimes.pickupSeconds(c.position(), pickup);
                    if (seconds == null || seconds < 0 || seconds > 600) { timings.put(timingKey, refused); continue; }
                    int detour = 0;
                    if (c.destination() != null) {
                        Integer ride = pickupTimes.pickupSeconds(pickup, dropoff);
                        Integer fromPickup = pickupTimes.pickupSeconds(pickup, c.destination());
                        Integer onward = pickupTimes.pickupSeconds(dropoff, c.destination());
                        Integer direct = pickupTimes.pickupSeconds(c.position(), c.destination());
                        if (ride == null || fromPickup == null || onward == null || direct == null || onward > fromPickup + 120) {
                            timings.put(timingKey, refused);
                            continue;
                        }
                        detour = Math.min(7200, Math.max(0, seconds + ride + onward - direct));
                    }
                    timings.put(timingKey, new Timing(c.position(), c.destination(), seconds, detour, now));
                    timed.add(new Timed(c.driver(), seconds, detour));
                } catch (RouteUnavailableException | RuntimeException hidden) {
                    timings.put(timingKey, refused);
                }
            }
            timed.sort(Comparator.comparingInt(Timed::seconds).thenComparing(Timed::driver));
            boolean waiting = waitingMetres < Double.MAX_VALUE;
            if (timed.isEmpty()) return waiting ? Outcome.WAITING : Outcome.NOBODY;
            if (waiting && waitingMetres < metresOf.getOrDefault(timed.getFirst().driver(), Double.MAX_VALUE)) return Outcome.WAITING;
            for (Timed t : timed) if (offer.made(t.driver(), t.seconds(), t.detour())) return Outcome.OFFERED;
            return Outcome.GONE;
        }
    }
}
