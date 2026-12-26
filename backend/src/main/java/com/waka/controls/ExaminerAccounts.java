package com.waka.controls;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.HashSet;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.locks.ReentrantLock;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 25 December 2026 (« Compte d'examen isolé »): the accounts Google Play's examiner opens (V114). Asked at every
 * signed-in request, so read from the database at most every {@link #KEPT}, by one reader at a time, and at once after the
 * founder's own change. When the database cannot be read, the last list stays; before any, the request fails like everything
 * else that needs the database: an examiner's account is never taken for an ordinary one.
 */
public final class ExaminerAccounts {
    static final Duration KEPT = Duration.ofSeconds(10);
    private record Read(Set<UUID> accounts, Instant until) { }

    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;
    private final ReentrantLock reading = new ReentrantLock();
    private final java.util.concurrent.atomic.AtomicLong changes = new java.util.concurrent.atomic.AtomicLong();
    private volatile Read read;

    public ExaminerAccounts(JdbcTemplate jdbc, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    public boolean is(UUID account) { return accounts().contains(account); }

    /** The founder has just changed the list: the next request reads it again. */
    public void changed() { changes.incrementAndGet(); read = null; }

    private Set<UUID> accounts() {
        Read known = read;
        Instant now = clock.instant();
        if (known != null && now.isBefore(known.until())) return known.accounts();
        if (known == null) reading.lock();
        else if (!reading.tryLock()) return known.accounts();
        try {
            Set<UUID> found;
            long seen = changes.get();
            try {
                found = Set.copyOf(new HashSet<>(jdbc.query("SELECT account_id FROM examiner_account WHERE gate_hash=? AND active=1",
                        (rs, n) -> UUID.fromString(rs.getString(1)), gate)));
            } catch (org.springframework.dao.DataAccessException unread) {
                if (known == null) throw unread;
                found = known.accounts();
            }
            read = new Read(found, now.plus(KEPT));
            // Changed while it was being read: what was read may be the list of before, so it is neither kept nor believed.
            if (changes.get() == seen) return found;
            read = null;
            return accounts();
        } finally {
            reading.unlock();
        }
    }
}
