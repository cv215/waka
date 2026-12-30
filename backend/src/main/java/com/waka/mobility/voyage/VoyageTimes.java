package com.waka.mobility.voyage;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/**
 * Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement ... avec une marge de sécurité »):
 * the times of a voyage from its departure alone. Each leg is its road time, its share of the announced breaks (pro rata of
 * the driving, as the passengers' screens show them) and a margin of 10 % of the road, 10 minutes at least, the whole rounded
 * up to five minutes. A stopover then adds its wait before the car leaves again.
 */
public final class VoyageTimes {
    /** The only lengths a stopover may have (« Liste de 15 min à 2 h »). */
    public static final Set<Integer> STOPOVER_MINUTES = Set.of(15, 30, 45, 60, 90, 120);
    public static final int MARGIN_PERCENT = 10;
    public static final Duration MIN_MARGIN = Duration.ofMinutes(10);
    public static final Duration STEP = Duration.ofMinutes(5);
    /** The announced breaks, as the passengers' screens count them. */
    public static final int SHORT_BREAK_MINUTES = 10, MEAL_BREAK_MINUTES = 30;

    /** When the car reaches a stop and when it leaves it (the same instant for the departure and the arrival). */
    public record StopTime(Instant arrivesAt, Instant leavesAt) { }

    private VoyageTimes() { }

    /** One leg: road time, its share of the breaks and the margin, rounded up to five minutes. */
    public static Duration leg(int routeSeconds, Duration breakShare) {
        if (routeSeconds < 0 || breakShare == null || breakShare.isNegative()) throw new IllegalArgumentException("VOYAGE_TIMES");
        long route = routeSeconds * 1_000_000_000L;
        long margin = Math.max(route * MARGIN_PERCENT / 100, MIN_MARGIN.toNanos());
        long total = route + breakShare.toNanos() + margin, step = STEP.toNanos();
        return Duration.ofNanos((total + step - 1) / step * step);
    }

    /**
     * The times of every stop. {@code legSeconds}: the road time between consecutive stops (n - 1 values for n stops);
     * {@code waitMinutes}: n values, 0 for the departure and the arrival, one of {@link #STOPOVER_MINUTES} for each stopover.
     */
    public static List<StopTime> plan(Instant departure, List<Integer> legSeconds, List<Integer> waitMinutes, int shortBreaks, int mealBreaks) {
        if (departure == null || legSeconds == null || waitMinutes == null || legSeconds.isEmpty()
                || waitMinutes.size() != legSeconds.size() + 1 || shortBreaks < 0 || mealBreaks < 0) {
            throw new IllegalArgumentException("VOYAGE_TIMES");
        }
        long driving = 0;
        for (Integer seconds : legSeconds) {
            if (seconds == null || seconds < 0) throw new IllegalArgumentException("VOYAGE_TIMES");
            driving += seconds;
        }
        for (int i = 0; i < waitMinutes.size(); i++) {
            Integer wait = waitMinutes.get(i);
            boolean end = i == 0 || i == waitMinutes.size() - 1;
            if (wait == null || (end ? wait != 0 : !STOPOVER_MINUTES.contains(wait))) throw new IllegalArgumentException("VOYAGE_TIMES");
        }
        long breaks = Duration.ofMinutes((long) shortBreaks * SHORT_BREAK_MINUTES + (long) mealBreaks * MEAL_BREAK_MINUTES).toNanos();
        List<StopTime> times = new ArrayList<>(waitMinutes.size());
        times.add(new StopTime(departure, departure));
        Instant leaves = departure;
        for (int i = 0; i < legSeconds.size(); i++) {
            Duration share = Duration.ofNanos(driving == 0 ? 0 : breaks * legSeconds.get(i) / driving);
            Instant arrives = leaves.plus(leg(legSeconds.get(i), share));
            leaves = arrives.plus(Duration.ofMinutes(waitMinutes.get(i + 1)));
            times.add(new StopTime(arrives, leaves));
        }
        return List.copyOf(times);
    }
}
