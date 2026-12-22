package com.waka.mobility.voyage;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * R11, intercity voyages: prices set by the driver per pair of stops (1 to 10 000 F per seat), 10 %
 * WAKA commission, part of the driver's money paid at boarding and the rest at the arrival, and cancellation fees. Integer francs;
 * each amount is rounded once, half up, and the parts always add up to the price paid.
 */
public final class VoyageRules {
    public static final int MAX_SEAT_PRICE_XAF = 10_000;
    /** {@code MAX_SEATS}: seats of one booking (and of a client's request); {@code MAX_VEHICLE_SEATS}: seats a voyage may
     *  offer, when an examiner set them for the car (founder, 11 December 2026), otherwise the five of the approved file. */
    public static final int MIN_STOPS = 2, MAX_STOPS = 6, MAX_SEATS = 5, MAX_VEHICLE_SEATS = 30;
    public static final Duration FREE_CANCELLATION = Duration.ofHours(12), REDUCED_FEE = Duration.ofHours(3);
    /** Founder, 15 December 2026 (« Tout lui rendre après 1 h »): this long after his planned time, in a voyage the driver never started. */
    public static final Duration NEVER_LEFT = Duration.ofHours(1);
    /** Audit of 21 December 2026: how long after the planned time a driver waits at the stop before declaring a passenger absent. */
    public static final Duration ABSENCE_WAIT = Duration.ofMinutes(10);
    /** The same audit: seats booked and never paid, in a day, after which an account waits before booking again. */
    public static final int UNPAID_LIMIT = 5;
    public static final Duration UNPAID_PERIOD = Duration.ofHours(24);
    /** A Mobile Money payment still on its way for this long is not counted as « never paid ». */
    public static final Duration UNPAID_PAYMENT_TIME = Duration.ofMinutes(30);

    /** Who receives what. {@code feePercent} is 0, 15 or 30 for a client cancellation, 0 otherwise. */
    public record Settlement(long priceXaf, long refundXaf, long driverXaf, long wakaXaf, int feePercent) {
        public Settlement {
            if (priceXaf < 1 || refundXaf < 0 || driverXaf < 0 || wakaXaf < 0 || refundXaf + driverXaf + wakaXaf != priceXaf) {
                throw new IllegalArgumentException("INVALID_SETTLEMENT");
            }
        }
    }

    private VoyageRules() { }

    /**
     * Founder, 22 December 2026 (« 30 % de sa part », « Après 4 heures »): what the driver receives when the passenger gives his
     * code, for his fuel, and how long after he said he had arrived the rest is paid when the passenger says nothing.
     */
    public static final int ADVANCE_PERCENT = 30;
    public static final Duration SILENCE = Duration.ofHours(4);
    /** The soonest a passenger boards before the time of his stop: as soon as his driver may pick him up at home. */
    public static final Duration BOARDS_WITHIN = Duration.ofHours(3);
    /** The advance on {@code driverXaf}, his part of a seat; the rest is what is left of it. */
    public static long advance(long driverXaf) {
        if (driverXaf < 0) throw new IllegalArgumentException("INVALID_PRICE");
        return halfUp(driverXaf * ADVANCE_PERCENT, 100);
    }

    /** A seat travelled: the driver's part is the price minus the 10 % commission, rounded half up. */
    public static Settlement boarding(long priceXaf) {
        requirePrice(priceXaf);
        long commission = halfUp(priceXaf, 10);
        return new Settlement(priceXaf, 0, priceXaf - commission, commission, 0);
    }

    /** The driver cancels before boarding: full refund, nothing kept. */
    public static Settlement cancelledByDriver(long priceXaf) {
        requirePrice(priceXaf);
        return new Settlement(priceXaf, priceXaf, 0, 0, 0);
    }

    /**
     * The client cancels before boarding: free at 12 h or more before departure, 15 % from 12 h to 3 h,
     * 30 % under 3 h (an exact limit falls in the cheaper tier). The fee is split: the driver gets half
     * rounded down, WAKA the rest.
     */
    public static Settlement cancelledByClient(long priceXaf, Instant departure, Instant cancelledAt) {
        requirePrice(priceXaf);
        Duration before = Duration.between(Objects.requireNonNull(cancelledAt), Objects.requireNonNull(departure));
        int percent = before.compareTo(FREE_CANCELLATION) >= 0 ? 0 : before.compareTo(REDUCED_FEE) >= 0 ? 15 : 30;
        long fee = halfUp(priceXaf * percent, 100);
        long driver = fee / 2;
        return new Settlement(priceXaf, priceXaf - fee, driver, fee - driver, percent);
    }

    /** The client cancels, {@code started} or not: an hour after his planned time in a voyage never started, he loses nothing. */
    public static Settlement cancelledByClient(long priceXaf, Instant departure, Instant cancelledAt, boolean started) {
        return !started && !cancelledAt.isBefore(departure.plus(NEVER_LEFT)) ? cancelledByDriver(priceXaf)
                : cancelledByClient(priceXaf, departure, cancelledAt);
    }

    /**
     * A driver's price list is valid when it names exactly every pair (from, to) with from &lt; to over
     * the stops, each at 1 to 10 000 F per seat. Keys are "from-to" stop indexes, starting at 0.
     */
    public static boolean validPrices(int stops, Map<String, Integer> prices) {
        if (stops < MIN_STOPS || stops > MAX_STOPS || prices == null || prices.size() != stops * (stops - 1) / 2) return false;
        for (int from = 0; from < stops; from++) {
            for (int to = from + 1; to < stops; to++) {
                Integer price = prices.get(from + "-" + to);
                if (price == null || price < 1 || price > MAX_SEAT_PRICE_XAF) return false;
            }
        }
        return true;
    }

    /** Every pair of stops, in a stable order, for screens and price forms. */
    public static List<String> pairs(int stops) {
        var pairs = new java.util.ArrayList<String>();
        for (int from = 0; from < stops; from++) for (int to = from + 1; to < stops; to++) pairs.add(from + "-" + to);
        return List.copyOf(pairs);
    }

    private static void requirePrice(long priceXaf) {
        if (priceXaf < 1 || priceXaf > (long) MAX_SEAT_PRICE_XAF * MAX_SEATS) throw new IllegalArgumentException("INVALID_PRICE");
    }
    private static long halfUp(long numerator, long denominator) {
        return numerator / denominator + (2 * (numerator % denominator) >= denominator ? 1 : 0);
    }
}
