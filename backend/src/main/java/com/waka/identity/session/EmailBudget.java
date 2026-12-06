package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import java.util.function.LongSupplier;

/**
 * The service-wide budget of code and request e-mails (security review M1, 6 December 2026), in parts on one clock.
 * Memory only, like {@link RateWindows}: a restart forgets the counts; the limits per e-mail address remain.
 * <ul>
 *   <li>the whole budget ({@link EmailAccounts#EMAILS_PER_HOUR} an hour and {@link EmailAccounts#EMAILS_PER_DAY} a day,
 *   the cost the founder accepted), in two pools for the hour and two for the day: the ordinary e-mails (sign-up, new
 *   password, invitations...) use 90 % of each, and stop there;</li>
 *   <li>a reserve of 10 % of the hour and of the day that only account-deletion code e-mails may use, so a flood of
 *   sign-up or reset requests cannot stop a person from deleting their account. Review 5 (M2, 6 December 2026): a
 *   deletion code takes its own reserve first, whatever the ordinary e-mails counted, then the room they leave; in all,
 *   never more than the whole budget;</li>
 *   <li>per network address, at most 10 % of the hourly budget for the ordinary e-mails it asks for, so one address
 *   cannot use up the service.</li>
 * </ul>
 * Second review M-1 (6 December 2026): the deletion codes asked from one network address (IPv6 counted per /64, as
 * the address limits do) have their own share, at most {@value #DELETIONS_PER_NETWORK_HOUR} an hour, apart from the 10 %
 * of the ordinary e-mails, so one address cannot empty the reserve either. Many phones share one carrier address in
 * Cameroon: five an hour still lets several people of one neighbourhood close their accounts. Only the account whose
 * address is verified draws on the reserve (see {@link EmailAccounts#startDeletion(char[], String, String)}).
 * <p>A refusal counts nothing and gives the whole seconds to wait.
 * <p>Founder, 6 December 2026: the budget can be raised from the administration for a chosen time ({@link #raise}); the
 * reserve and the shares follow in the same proportions, and the default comes back by itself at the end of the raise
 * ({@link #reset} ends it earlier). The counts are kept when the limits go up. Review 5 (M2): when they go down (the end
 * of a raise, early or at its time, or a lower raise), the hour and day windows of the service start again from zero, so
 * the e-mails of a raised hour never hold back the sign-in and deletion codes of the default budget.
 * <p>Review 7 (M3, 6 December 2026): two counts are never emptied, so that raising and ending again and again never
 * sends more. The ordinary e-mails of any 24 hours stop at {@value #MAX_PER_DAY}, the highest daily budget a raise may
 * set (the deletion reserve apart); and each network address keeps its shares (ordinary and deletion codes) across an end
 * or a lowering: one that used its share of a raised hour waits until those e-mails are an hour old.
 * <p>A watcher hears of every counted e-mail from 80 % of the hourly or daily limit, or once the ordinary e-mails are
 * refused, to alert the founder; it must return at once (it runs on the caller's thread).
 */
public final class EmailBudget {
    /** What an e-mail is for: only {@link #DELETION} codes may use the reserve. */
    public enum Use { ORDINARY, DELETION }

    public static final int SHARE_PERCENT = 10, RESERVE_PERCENT = 10;
    /** Review M-1: deletion codes asked from one network address in an hour. */
    public static final int DELETIONS_PER_NETWORK_HOUR = 5;
    /**
     * Review 7 (M3): the highest daily budget a raise may set, and the ordinary e-mails of any 24 hours at most, whatever
     * the raises and their ends.
     */
    public static final int MAX_PER_DAY = 10_000;
    private static final String ALL = "service";

    /**
     * What one e-mail counted ({@code waitSeconds} 0), to give back with {@link #release(Ticket)} when it never leaves;
     * otherwise refused, with the whole seconds to wait, and nothing counted.
     */
    public static final class Ticket {
        private record Part(RateWindows windows, RateWindows.Taken taken) { }
        private final long waitSeconds;
        private final List<Part> parts;
        private boolean released;

        private Ticket(long waitSeconds, List<Part> parts) {
            this.waitSeconds = waitSeconds;
            this.parts = List.copyOf(parts);
        }
        public long waitSeconds() { return waitSeconds; }
        public boolean counted() { return waitSeconds == 0; }
        @Override public String toString() { return "EmailBudget.Ticket[REDACTED]"; }
    }

    /**
     * The limits in force and what the budget counts now, in its own hour and day windows: every e-mail ({@code usedHour},
     * {@code usedDay}), and the ordinary pools, which deletion codes past their reserve also fill ({@code ordinaryHour},
     * {@code ordinaryDay}, limited to {@code ordinaryPerHour} and {@code ordinaryPerDay}). Review 7 (M3):
     * {@code ordinaryLeft24h}, the ordinary e-mails the last 24 hours still allow under {@value #MAX_PER_DAY}, whatever
     * the raises and their ends.
     */
    public record Usage(int perHour, int perDay, int usedHour, int usedDay, int ordinaryPerHour, int ordinaryPerDay,
            int ordinaryHour, int ordinaryDay, int ordinaryLeft24h) {
        /** 80 % or more of the hourly limit. */
        public boolean nearHour() { return usedHour * 5L >= perHour * 4L; }
        /** 80 % or more of the daily limit. */
        public boolean nearDay() { return usedDay * 5L >= perDay * 4L; }
        public boolean near() { return nearHour() || nearDay(); }
        /** Review 5 (M3): the ordinary e-mails (sign-up and new-password codes) are refused for the rest of the hour. */
        public boolean reachedHour() { return ordinaryHour >= ordinaryPerHour; }
        /** The same for the day, or the ordinary e-mails of the last 24 hours at {@value #MAX_PER_DAY}. */
        public boolean reachedDay() { return ordinaryDay >= ordinaryPerDay || ceilingReached(); }
        /** Review 7 (M3): the ordinary e-mails of the last 24 hours reached {@value #MAX_PER_DAY}. */
        public boolean ceilingReached() { return ordinaryLeft24h <= 0; }
        public boolean reached() { return reachedHour() || reachedDay(); }
    }

    /** The limits in force, changed together under this object's lock. */
    private record Limits(int perHour, int perDay, int ordinaryHour, int ordinaryDay, int reserveHour, int reserveDay,
            int network, int deletionNetwork) { }

    private final RateWindows ordinaryHour, ordinaryDay, reserveHour, reserveDay, networks, deletionNetworks;
    /** Review 7 (M3): the ordinary e-mails of the last 24 hours; never emptied, its limit never changed. */
    private final RateWindows ceiling;
    private final LongSupplier millis;
    private final Limits defaults;
    /** The end of the raise in force, in milliseconds; 0 when the default applies. Changed under this object's lock. */
    private volatile long raisedUntil;
    private volatile Limits limits;
    private volatile Consumer<Usage> watcher;

    /** The founder's budget: 10 % of the hour per network address, 10 % of the hour and of the day in reserve. */
    public static EmailBudget standard(LongSupplier millis) {
        int hour = EmailAccounts.EMAILS_PER_HOUR, day = EmailAccounts.EMAILS_PER_DAY;
        return new EmailBudget(millis, hour, day, hour * SHARE_PERCENT / 100, hour * RESERVE_PERCENT / 100, day * RESERVE_PERCENT / 100);
    }

    public EmailBudget(LongSupplier millis, int perHour, int perDay, int perNetworkHour, int reserveHour, int reserveDay) {
        if (reserveHour < 1 || reserveDay < 1 || reserveHour >= perHour || reserveDay >= perDay || perNetworkHour < 1) {
            throw new IllegalArgumentException("EMAIL_BUDGET");
        }
        this.millis = millis;
        this.defaults = new Limits(perHour, perDay, perHour - reserveHour, perDay - reserveDay, reserveHour, reserveDay,
                perNetworkHour, DELETIONS_PER_NETWORK_HOUR);
        this.limits = defaults;
        this.ordinaryHour = hour(millis, defaults.ordinaryHour());
        this.ordinaryDay = new RateWindows(millis, new RateWindows.Window(defaults.ordinaryDay(), Duration.ofDays(1)));
        this.reserveHour = hour(millis, defaults.reserveHour());
        this.reserveDay = new RateWindows(millis, new RateWindows.Window(defaults.reserveDay(), Duration.ofDays(1)));
        this.networks = hour(millis, perNetworkHour);
        this.deletionNetworks = hour(millis, DELETIONS_PER_NETWORK_HOUR);
        this.ceiling = new RateWindows(millis, new RateWindows.Window(MAX_PER_DAY, Duration.ofDays(1)));
    }

    /**
     * Counts one e-mail asked from {@code network} (null when no visitor asked for it, as for an agent's request) for
     * {@code use}: 0 when counted, otherwise the seconds to wait, and nothing is counted. For an e-mail that may not
     * leave, use {@link #take} and give it back.
     */
    public long acquire(String network, Use use) { return take(network, use).waitSeconds(); }

    /** Counts one e-mail as {@link #acquire} does, and gives what it counted, to give back by {@link #release(Ticket)}. */
    public Ticket take(String network, Use use) {
        expire();
        List<Ticket.Part> parts = new ArrayList<>(3);
        boolean deletion = use == Use.DELETION;
        // The share of the network address: the ordinary one, or the deletion codes' own (review M-1).
        long wait = network == null ? 0 : take(parts, deletion ? deletionNetworks : networks, network);
        // Review 5 (M2): a deletion code takes its own reserve first, whatever the ordinary e-mails counted, then the room
        // they leave; for the hour and for the day each.
        if (wait == 0) wait = deletion ? either(parts, reserveHour, ordinaryHour) : take(parts, ordinaryHour, ALL);
        if (wait == 0) wait = deletion ? either(parts, reserveDay, ordinaryDay) : take(parts, ordinaryDay, ALL);
        // Review 7 (M3): the ordinary e-mails of any 24 hours, whatever the raises and their ends.
        if (wait == 0 && !deletion) wait = take(parts, ceiling, ALL);
        if (wait > 0) {
            give(parts);
            return new Ticket(wait, List.of());
        }
        Consumer<Usage> listening = watcher;
        if (listening != null) {
            Usage now = usage();
            if (now.near() || now.reached()) {
                try { listening.accept(now); } catch (RuntimeException ignored) { /* an alert never stops an e-mail */ }
            }
        }
        return new Ticket(0, parts);
    }

    /**
     * Raises the whole budget to {@code hour} and {@code day} until {@code untilMillis}, replacing a raise in force. The
     * deletion reserve stays {@value #RESERVE_PERCENT} % of each, a network address's share {@value #SHARE_PERCENT} % of
     * the hour, and the deletion codes of one address grow with the hour from {@value #DELETIONS_PER_NETWORK_HOUR}. Lower
     * than the limits in force (a smaller raise replacing a larger one), the service's hour and day windows start again
     * from zero; the network addresses' shares and the 24-hour count of the ordinary e-mails stay (review 7, M3).
     */
    public synchronized void raise(int hour, int day, long untilMillis) {
        if (hour < defaults.perHour() || day < defaults.perDay() || hour > day || untilMillis <= millis.getAsLong()) {
            throw new IllegalArgumentException("EMAIL_BUDGET");
        }
        int reserveOfHour = hour * RESERVE_PERCENT / 100, reserveOfDay = day * RESERVE_PERCENT / 100;
        Limits next = new Limits(hour, day, hour - reserveOfHour, day - reserveOfDay, reserveOfHour, reserveOfDay,
                Math.max(defaults.network(), hour * SHARE_PERCENT / 100),
                Math.max(DELETIONS_PER_NETWORK_HOUR, hour * DELETIONS_PER_NETWORK_HOUR / EmailAccounts.EMAILS_PER_HOUR));
        Limits current = limits;
        apply(next, hour < current.perHour() || day < current.perDay());
        raisedUntil = untilMillis;
    }

    /**
     * Back to the default budget at once (a raise ended early, or none in force). Review 5 (M2): when a raise was in
     * force, the service's hour and day windows start again from zero; with none, nothing changes (the counts stay). The
     * network addresses' shares and the 24-hour count of the ordinary e-mails always stay (review 7, M3).
     */
    public synchronized void reset() {
        boolean raised = raisedUntil != 0;
        apply(defaults, raised);
        raisedUntil = 0;
    }

    /** The limits in force now (a finished raise has given way to the default) and what the budget counts. */
    public Usage usage() {
        expire();
        Limits now = limits;
        int ordinaryOfHour = ordinaryHour.counts(ALL)[0], ordinaryOfDay = ordinaryDay.counts(ALL)[0];
        return new Usage(now.perHour(), now.perDay(), ordinaryOfHour + reserveHour.counts(ALL)[0], ordinaryOfDay + reserveDay.counts(ALL)[0],
                now.ordinaryHour(), now.ordinaryDay(), ordinaryOfHour, ordinaryOfDay, MAX_PER_DAY - ceiling.counts(ALL)[0]);
    }

    public int defaultPerHour() { return defaults.perHour(); }
    public int defaultPerDay() { return defaults.perDay(); }

    /** Hears of each counted e-mail from 80 % of a limit, or once the ordinary e-mails are refused; must only hand the work over (null to stop). */
    public void watch(Consumer<Usage> watcher) { this.watcher = watcher; }

    private void expire() {
        if (raisedUntil == 0) return;
        synchronized (this) {
            if (raisedUntil != 0 && millis.getAsLong() >= raisedUntil) reset();
        }
    }

    /**
     * Under this object's lock: the new limits, and the service's hour and day windows empty when {@code afresh}. Review 7
     * (M3): never the network addresses' shares, nor the 24-hour count of the ordinary e-mails.
     */
    private void apply(Limits next, boolean afresh) {
        if (afresh) {
            for (RateWindows windows : List.of(ordinaryHour, ordinaryDay, reserveHour, reserveDay)) windows.clear();
        }
        ordinaryHour.limits(next.ordinaryHour());
        ordinaryDay.limits(next.ordinaryDay());
        reserveHour.limits(next.reserveHour());
        reserveDay.limits(next.reserveDay());
        networks.limits(next.network());
        deletionNetworks.limits(next.deletionNetwork());
        limits = next;
    }

    /** Gives back an e-mail counted by {@link #take} that never left: its own counts, once. */
    public void release(Ticket ticket) {
        if (ticket == null) return;
        synchronized (ticket) {
            if (ticket.released) return;
            ticket.released = true;
        }
        give(ticket.parts);
    }

    private static RateWindows hour(LongSupplier millis, int limit) {
        return new RateWindows(millis, new RateWindows.Window(limit, Duration.ofHours(1)));
    }

    private static long take(List<Ticket.Part> parts, RateWindows windows, String key) {
        RateWindows.Taken taken = windows.take(key);
        if (taken.counted()) parts.add(new Ticket.Part(windows, taken));
        return taken.waitSeconds();
    }

    /** The reserve, else the room left in {@code rest}: 0 when one counted, otherwise the shorter wait of the two. */
    private static long either(List<Ticket.Part> parts, RateWindows reserve, RateWindows rest) {
        long first = take(parts, reserve, ALL);
        if (first == 0) return 0;
        long second = take(parts, rest, ALL);
        return second == 0 ? 0 : Math.min(first, second);
    }

    private static void give(List<Ticket.Part> parts) {
        for (Ticket.Part part : parts) part.windows().release(part.taken());
    }

    @Override public String toString() { return "EmailBudget[REDACTED]"; }
}
