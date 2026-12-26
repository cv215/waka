package com.waka.identity.admission;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;

/** How many different people an agent opens in 24 hours, per kind of reading ({@code people_lookup}). Opening the same person again is free. */
final class DailyReadings {
    private static final Duration DAY = Duration.ofDays(1);
    private DailyReadings() { }

    /** Inside the agent's own transaction, their account locked. False: the limit is reached, nothing was written. */
    static boolean counted(JdbcTemplate jdbc, String gate, String agent, String kind, String person, int limit, Instant now) {
        LocalDateTime at = LocalDateTime.ofInstant(now, ZoneOffset.UTC);
        jdbc.queryForObject("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, agent);
        jdbc.update("DELETE FROM people_lookup WHERE gate_hash=? AND agent_account_id=? AND kind=? AND looked_at<=?", gate, agent, kind, at.minus(DAY));
        List<String> opened = jdbc.queryForList("SELECT DISTINCT opened_account_id FROM people_lookup WHERE gate_hash=? AND agent_account_id=? AND kind=?",
                String.class, gate, agent, kind);
        if (opened.contains(person)) return true;
        if (opened.size() >= limit) return false;
        jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,?,?,?)", gate, agent, kind, person, at);
        return true;
    }
}
