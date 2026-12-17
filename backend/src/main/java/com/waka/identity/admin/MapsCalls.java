package com.waka.identity.admin;

import com.waka.geo.MapsUsage;
import com.waka.identity.session.LeftToWrite;
import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Cost audit of 11 December 2026 (founder: « Réduire les appels »): the paid Google calls counted per Douala day and
 * kind in {@code maps_usage}, so that the real cost of a ride can be measured on the STATISTICS page. Each call adds
 * one in its own statement, outside any transaction (the maps calls already run outside them); a failed count is
 * dropped, never the call. Only counts leave this class.
 *
 * <p>2 500 people at once (16 December 2026): everybody's calls add to the same row of the day. One caller writes it for
 * those who came meanwhile, and they go on at once: the count never holds more than one connection to the database.
 */
public final class MapsCalls implements MapsUsage {
    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;
    private record Counted(LocalDate day, Kind kind) { }
    private final LeftToWrite<Counted, Integer> toWrite;

    public MapsCalls(JdbcTemplate jdbc, String gate, Clock clock) { this(jdbc, gate, clock, Duration.ZERO); }
    /** {@code pause}: between two writings of the count, at least; what is counted meanwhile is written when it ends. */
    public MapsCalls(JdbcTemplate jdbc, String gate, Clock clock, Duration pause) {
        toWrite = new LeftToWrite<>(Kind.values().length * 2, pause, Integer::sum, together -> together.forEach(this::write));
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    @Override
    public void counted(Kind kind) {
        if (kind == null) return;
        toWrite.leave(new Counted(LocalDate.ofInstant(clock.instant(), AdminStatistics.DOUALA), kind), 1);
    }

    private void write(Counted counted, int calls) {
        try {
            jdbc.update("INSERT INTO maps_usage (gate_hash,day,kind,calls) VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE calls=calls+?",
                    gate, counted.day(), counted.kind().code(), calls, calls);
        } catch (org.springframework.dao.DataAccessException lost) {
            // The count is lost, the calls go on.
        }
    }

    @Override public String toString() { return "MapsCalls[REDACTED]"; }
}
