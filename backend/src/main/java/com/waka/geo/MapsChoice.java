package com.waka.geo;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.locks.ReentrantLock;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin », « chauffeur compris aussi »): which map the passengers and the
 * drivers use, read from {@code maps_choice}. No row means Google. A value is kept 30 seconds, so that a change reaches
 * every server and phone within half a minute while 2 500 people read it without the database; only one reader of a
 * public reads it again, the others keep the value they have meanwhile. When the database cannot be read, the last value
 * read stays; before any, Google.
 */
public final class MapsChoice {
    /** Who a map is chosen for. */
    public enum Audience {
        PASSENGERS("passengers"),
        DRIVERS("drivers");

        private final String wire;
        Audience(String wire) { this.wire = wire; }
        public String wire() { return wire; }

        /** The exact name, or {@code IllegalArgumentException("MAP_AUDIENCE")}. */
        public static Audience parse(String wire) {
            for (Audience audience : values()) if (audience.wire.equals(wire)) return audience;
            throw new IllegalArgumentException("MAP_AUDIENCE");
        }
    }

    /** A public's map; {@code previous} and {@code changedAt} are null while nothing was ever chosen. */
    public record Current(MapProvider provider, MapProvider previous, Instant changedAt) {
        public Current { Objects.requireNonNull(provider); }
    }

    static final Duration KEPT = Duration.ofSeconds(30);
    private static final Current NOTHING_CHOSEN = new Current(MapProvider.GOOGLE, null, null);

    private record Read(Current current, Instant until) { }

    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;
    private final Map<Audience, Read> read = new EnumMap<>(Audience.class);
    private final Map<Audience, ReentrantLock> reading = new EnumMap<>(Audience.class);

    public MapsChoice(JdbcTemplate jdbc, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
        for (Audience audience : Audience.values()) reading.put(audience, new ReentrantLock());
    }

    public MapProvider of(Audience audience) { return current(audience).provider(); }

    public Current current(Audience audience) {
        Objects.requireNonNull(audience);
        Read known = known(audience);
        Instant now = clock.instant();
        if (known != null && now.isBefore(known.until())) return known.current();
        ReentrantLock lock = reading.get(audience);
        if (known != null) {
            if (!lock.tryLock()) return known.current();
        } else {
            lock.lock();
        }
        try {
            Read again = known(audience);
            if (again != null && again != known && now.isBefore(again.until())) return again.current();
            Current current;
            try {
                current = load(audience);
            } catch (org.springframework.dao.DataAccessException unread) {
                current = again == null ? NOTHING_CHOSEN : again.current();
            }
            synchronized (read) { read.put(audience, new Read(current, now.plus(KEPT))); }
            return current;
        } finally {
            lock.unlock();
        }
    }

    /** After a change on this server: read again at the next call, keeping the last value if the database fails. */
    public void forget() {
        synchronized (read) { read.replaceAll((audience, known) -> new Read(known.current(), Instant.MIN)); }
    }

    private Read known(Audience audience) {
        synchronized (read) { return read.get(audience); }
    }

    private Current load(Audience audience) {
        List<Current> rows = jdbc.query("SELECT provider,previous_provider,changed_at FROM maps_choice WHERE gate_hash=? AND audience=?",
                (rs, n) -> {
                    String previous = rs.getString("previous_provider");
                    LocalDateTime at = rs.getObject("changed_at", LocalDateTime.class);
                    return new Current(MapProvider.parse(rs.getString("provider")), previous == null ? null : MapProvider.parse(previous),
                            at == null ? null : at.toInstant(ZoneOffset.UTC));
                }, gate, audience.wire());
        return rows.isEmpty() ? NOTHING_CHOSEN : rows.getFirst();
    }

    @Override public String toString() { return "MapsChoice[REDACTED]"; }
}
