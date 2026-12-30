package com.waka.mobility.voyage;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement », « +10 %, 10 min au moins »):
 * each leg is its road time, its share of the announced breaks and a safety margin, rounded up to five minutes.
 */
class VoyageTimesTest {
    private static final Instant SEVEN = Instant.parse("2026-12-23T07:00:00Z");

    private static Instant at(String time) { return Instant.parse("2026-12-23T" + time + ":00Z"); }

    @Test void longLegGetsTenPercent() {
        assertEquals(Duration.ofMinutes(235), VoyageTimes.leg(12_600, Duration.ZERO), "3 h 30 + 21 min, rounded up to 3 h 55");
        var times = VoyageTimes.plan(SEVEN, List.of(12_600), List.of(0, 0), 0, 0);
        assertEquals(new VoyageTimes.StopTime(SEVEN, SEVEN), times.getFirst());
        assertEquals(new VoyageTimes.StopTime(at("10:55"), at("10:55")), times.getLast());
    }

    @Test void shortLegGetsTenMinutes() {
        assertEquals(Duration.ofMinutes(30), VoyageTimes.leg(1_200, Duration.ZERO));
        assertEquals(Duration.ofMinutes(15), VoyageTimes.leg(60, Duration.ZERO), "1 + 10 min rounded up to 15");
    }

    @Test void breaksSharedByDriving() {
        var times = VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(0, 15, 0), 0, 1);
        assertEquals(at("08:25"), times.get(1).arrivesAt(), "60 + 15 of the meal + 10 of margin");
        assertEquals(at("10:05"), times.get(2).arrivesAt(), "15 min of stopover, then 85 again");
    }

    @Test void stopoverWaitMovesTheRest() {
        var times = VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(0, 30, 0), 0, 0);
        assertEquals(new VoyageTimes.StopTime(at("08:10"), at("08:40")), times.get(1));
        assertEquals(new VoyageTimes.StopTime(at("09:50"), at("09:50")), times.get(2));
    }

    @Test void unknownWaitRefused() {
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(0, 0, 0), 0, 0),
                "a stopover lasts 15 minutes at least");
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(0, 20, 0), 0, 0));
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(15, 30, 0), 0, 0),
                "the departure has no wait");
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(3_600, 3_600), List.of(0, 30, 15), 0, 0),
                "neither has the arrival");
    }

    @Test void lengthsMustMatch() {
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(3_600), List.of(0, 0, 0), 0, 0));
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(), List.of(0), 0, 0));
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(SEVEN, List.of(-5), List.of(0, 0), 0, 0));
        assertThrows(IllegalArgumentException.class, () -> VoyageTimes.plan(null, List.of(60), List.of(0, 0), 0, 0));
    }
}
