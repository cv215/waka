package com.waka.notifications;

import java.security.SecureRandom;
import java.time.Duration;
import java.util.ArrayList;
import java.util.EnumSet;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;
import java.util.function.LongSupplier;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Founder, 15 December 2026 (« Oui, après l'installation », second step of the capacity work): the server tells the phones
 * that something changed instead of being asked every four seconds. A phone keeps one question open ({@link #listen}, 25
 * seconds at most); it is answered as soon as something of its own account changes, and the screen then reads again through
 * its usual routes, with their own checks. The answer says which part of the screen to read ({@link Part}) and nothing
 * else: no name, no place, no amount, no identifier.
 * <p>Nothing is kept outside this server's memory. A phone carries a mark of what it has already heard, so a change between
 * two questions is never lost; a mark this server does not know (it restarted, the account was quiet) makes the phone read
 * everything. The old re-reading stays as a net on the phone, so a signal forgotten here delays a screen, never a ride.
 */
public final class ScreenSignals {
    /**
     * {@code RIDES}: the account's searches, rides and their messages. {@code PROPOSALS}: the proposals made to a driver.
     * {@code CALLS} (31 December 2026): a voice call rings, moves on or ends; apart, so that a car on its way costs no reading of it.
     */
    public enum Part { RIDES, PROPOSALS, CALLS }
    /** What the phone hears: the mark to come back with, and the parts of its screen to read again (none: nothing changed). */
    public record News(String next, Set<Part> parts) { }
    /** The places are all taken; the phone goes on reading its screens by itself. */
    public static final class Full extends RuntimeException {
        Full() { super("SIGNALS_FULL", null, false, false); }
    }
    /** A question kept open. */
    public interface Line {
        /** The phone is gone, or its time is over: true when nothing had been answered, and nothing will be. */
        boolean leave();
    }

    /** How long a question stays open before it is answered « nothing », so the session is checked again at the next one. */
    public static final Duration HOLD = Duration.ofSeconds(25);
    /** An account nobody has listened for since then is forgotten. */
    public static final Duration KEEP = Duration.ofMinutes(2);
    /** Two phones and a browser for one account; four thousand in all, above the 2 500 people aimed at. */
    public static final int LINES_PER_ACCOUNT = 3, LINES = 4000;
    private static final Set<Part> EVERYTHING = Set.of(Part.values());

    private static final class Account {
        private final String id;
        private final long[] changedAt = new long[Part.values().length];
        private final List<Waiting> waiting = new ArrayList<>(2);
        private long count, seen;
        private Account(String id) { this.id = id; }
        private String mark() { return id + "." + count; }
        private Set<Part> since(long heard) {
            EnumSet<Part> parts = EnumSet.noneOf(Part.class);
            for (Part part : Part.values()) if (changedAt[part.ordinal()] > heard) parts.add(part);
            return parts;
        }
    }
    private final class Waiting implements Line {
        private final UUID account;
        private final Consumer<News> answer;
        /** Set once, by whoever answers or leaves first. */
        private final AtomicBoolean over = new AtomicBoolean();
        private Waiting(UUID account, Consumer<News> answer) { this.account = account; this.answer = answer; }
        private boolean end() {
            if (!over.compareAndSet(false, true)) return false;
            open.decrementAndGet();
            return true;
        }
        @Override public boolean leave() {
            boolean left = end();
            if (left) accounts.computeIfPresent(account, (id, known) -> { known.waiting.remove(this); known.seen = now.getAsLong(); return known; });
            return left;
        }
    }

    private final int perAccount, total;
    private final LongSupplier now;
    private final SecureRandom random = new SecureRandom();
    /** Each account's entry is read and changed only under its own key's lock; the answers leave outside it. */
    private final Map<UUID, Account> accounts = new ConcurrentHashMap<>();
    private final AtomicInteger open = new AtomicInteger();
    private final AtomicLong swept = new AtomicLong();

    public ScreenSignals() { this(LINES_PER_ACCOUNT, LINES, System::currentTimeMillis); }
    ScreenSignals(int perAccount, int total, LongSupplier now) {
        this.perAccount = perAccount;
        this.total = total;
        this.now = Objects.requireNonNull(now);
    }

    public static boolean isMark(String value) { return value != null && value.matches("[0-9a-f]{16}\\.[0-9]{1,18}"); }

    /**
     * Keeps a question of this account open, or answers it at once and returns null: {@code since} is null (first question)
     * or unknown here, everything is to be read; something changed since then, its parts are. One of the two is called, once at
     * most: {@code atOnce} by the caller's own thread before this returns, {@code later} by whoever makes the change, and never
     * after {@link Line#leave} has returned true. The caller has checked the session.
     */
    public Line listen(UUID account, String since, Consumer<News> atOnce, Consumer<News> later) {
        Objects.requireNonNull(account);
        Objects.requireNonNull(atOnce);
        Objects.requireNonNull(later);
        if (since != null && !isMark(since)) throw new IllegalArgumentException("INVALID_MARK");
        forgetQuietAccountsNowAndThen();
        News[] known = new News[1];
        Waiting waiting = new Waiting(account, later);
        accounts.compute(account, (id, kept) -> {
            Account mine = kept != null ? kept : new Account(HexFormat.of().toHexDigits(random.nextLong()));
            mine.seen = now.getAsLong();
            String mark = since == null ? "" : since.substring(0, 16);
            long heard = mine.id.equals(mark) ? Long.parseLong(since.substring(17)) : -1;
            Set<Part> parts = heard < 0 || heard > mine.count ? EVERYTHING : mine.since(heard);
            if (!parts.isEmpty()) { known[0] = new News(mine.mark(), parts); return mine; }
            if (mine.waiting.size() >= perAccount) throw new Full();
            if (open.incrementAndGet() > total) { open.decrementAndGet(); throw new Full(); }
            mine.waiting.add(waiting);
            return mine;
        });
        if (known[0] == null) return waiting;
        atOnce.accept(known[0]);
        return null;
    }

    Line listen(UUID account, String since, Consumer<News> answer) { return listen(account, since, answer, answer); }

    /** Something this account's screens show has changed, and is kept. Never throws, makes nobody wait. */
    public void changed(UUID account, Part part) {
        if (account == null || part == null) return;
        List<Waiting> told = new ArrayList<>(2);
        News[] news = new News[1];
        accounts.computeIfPresent(account, (id, known) -> {
            known.changedAt[part.ordinal()] = ++known.count;
            news[0] = new News(known.mark(), Set.of(part));
            told.addAll(known.waiting);
            known.waiting.clear();
            return known;
        });
        for (Waiting one : told) {
            if (!one.end()) continue;
            try { one.answer.accept(news[0]); } catch (RuntimeException gone) { /* that phone reads by itself */ }
        }
    }

    /** {@link #changed}, once the current transaction is kept; nothing when it is undone. At once outside a transaction. */
    public void changedOnceKept(UUID account, Part part) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) { changed(account, part); return; }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override public void afterCommit() { changed(account, part); }
        });
    }

    /** The two parties of a city ride, known of the caller, once the current transaction is kept. */
    public void rideOnceKept(UUID client, UUID driver) {
        changedOnceKept(client, Part.RIDES);
        changedOnceKept(driver, Part.RIDES);
    }
    /** The same for a caller who does not know them: they are read once the transaction is kept, and only then. */
    public void rideOnceKept(JdbcTemplate jdbc, String gate, String rideId) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) { tellRide(jdbc, gate, rideId); return; }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override public void afterCommit() { tellRide(jdbc, gate, rideId); }
        });
    }
    private void tellRide(JdbcTemplate jdbc, String gate, String rideId) {
        try {
            for (UUID[] parties : jdbc.query("SELECT client_account_id,driver_account_id FROM ride_reservation WHERE gate_hash=? AND id=?",
                    (rs, n) -> new UUID[] { UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)) }, gate, rideId)) {
                for (UUID party : parties) changed(party, Part.RIDES);
            }
        } catch (RuntimeException unread) { /* the change is kept; the phones read it by themselves */ }
    }

    /** How many questions are open now. */
    public int lines() { return open.get(); }
    int accounts() { return accounts.size(); }

    private void forgetQuietAccountsNowAndThen() {
        long last = swept.get(), at = now.getAsLong();
        if (at - last >= 30_000 && swept.compareAndSet(last, at)) forgetQuietAccounts();
    }
    void forgetQuietAccounts() {
        long limit = now.getAsLong() - KEEP.toMillis();
        for (UUID account : accounts.keySet()) {
            accounts.computeIfPresent(account, (id, known) -> known.waiting.isEmpty() && known.seen < limit ? null : known);
        }
    }

    @Override public String toString() { return "ScreenSignals[lines=" + open.get() + "]"; }
}
