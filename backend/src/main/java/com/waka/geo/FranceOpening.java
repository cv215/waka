package com.waka.geo;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.locks.ReentrantLock;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
 * de fermer cette possibilité moi meme depuis mon poste admin ». Whether all of mainland France is open, read from
 * {@code region_opening} (V95). No row means closed. A value is kept 30 seconds, as the maps' choice is, so that a change
 * reaches every server within half a minute while the prices read it without the database; only one reader reads it again,
 * the others keep the value they have meanwhile. When the database cannot be read, the last value read stays; before any,
 * closed.
 */
public final class FranceOpening {
    static final Duration KEPT = Duration.ofSeconds(30);

    private record Read(boolean open, Instant until) { }

    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;
    private final ReentrantLock reading = new ReentrantLock();
    private volatile Read read;

    public FranceOpening(JdbcTemplate jdbc, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    public boolean open() {
        Read known = read;
        Instant now = clock.instant();
        if (known != null && now.isBefore(known.until())) return known.open();
        if (known != null) {
            if (!reading.tryLock()) return known.open();
        } else {
            reading.lock();
        }
        try {
            Read again = read;
            if (again != null && again != known && now.isBefore(again.until())) return again.open();
            boolean open;
            try {
                List<Boolean> rows = jdbc.query("SELECT opened FROM region_opening WHERE gate_hash=? AND region='france'",
                        (rs, n) -> rs.getBoolean(1), gate);
                open = !rows.isEmpty() && rows.getFirst();
            } catch (org.springframework.dao.DataAccessException unread) {
                open = again != null && again.open();
            }
            read = new Read(open, now.plus(KEPT));
            return open;
        } finally {
            reading.unlock();
        }
    }

    /** After a change on this server: read again at the next call, keeping the last value if the database fails. */
    public void forget() {
        Read known = read;
        if (known != null) read = new Read(known.open(), Instant.MIN);
    }

    @Override public String toString() { return "FranceOpening[REDACTED]"; }
}
