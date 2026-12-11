package com.waka.identity.admin;

import com.waka.geo.MapsUsage;
import java.time.Clock;
import java.time.LocalDate;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Cost audit of 11 December 2026 (founder: « Réduire les appels »): the paid Google calls counted per Douala day and
 * kind in {@code maps_usage}, so that the real cost of a ride can be measured on the STATISTICS page. Each call adds
 * one in its own statement, outside any transaction (the maps calls already run outside them); a failed count is
 * dropped, never the call. Only counts leave this class.
 */
public final class MapsCalls implements MapsUsage {
    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;

    public MapsCalls(JdbcTemplate jdbc, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    @Override
    public void counted(Kind kind) {
        if (kind == null) return;
        try {
            jdbc.update("INSERT INTO maps_usage (gate_hash,day,kind,calls) VALUES (?,?,?,1) ON DUPLICATE KEY UPDATE calls=calls+1",
                    gate, LocalDate.ofInstant(clock.instant(), AdminStatistics.DOUALA), kind.code());
        } catch (org.springframework.dao.DataAccessException lost) {
            // The count is lost, the call goes on.
        }
    }

    @Override public String toString() { return "MapsCalls[REDACTED]"; }
}
