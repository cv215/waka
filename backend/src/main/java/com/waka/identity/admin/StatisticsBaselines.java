package com.waka.identity.admin;

import com.fasterxml.jackson.annotation.JsonInclude;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 13 December 2026 (« mettre à 0 certaines statistiques […] ces boutons ne doivent être présents que pour les
 * admin […] me donner le rôle de confier certains boutons importants à certains membres du staff »): a reset never
 * deletes anything. It records, for one category, the moment from which the dashboard (STATISTICS) or the connection
 * map (CONNECTION_ZONES) counts again; restoring removes that moment and the full figures come back.
 * <p>Allowed to the holders of STATISTICS_RESET only, checked here on the server, and only for a category the holder
 * may read (CONNECTIONS needs CONNECTION_ZONES, the others STATISTICS). STATISTICS_RESET is granted by the super
 * administrator and his deputy (K106); of the posts, only the deputy's carries it ({@link StaffPost#functions}): another member who
 * received it cannot hand it on. Every reset and restore is written to the audit journal, in the transaction of the
 * rights check. A second reset of the same category within 10 seconds (a double click) changes nothing.
 */
public final class StatisticsBaselines {
    /** What a reset applies to; one moment per category. */
    public enum Category {
        ACCOUNTS, DRIVERS, RIDES, VOYAGES, REFERRALS, OFFERS, MAPS, CONNECTIONS;
        AdminFunction reads() { return this == CONNECTIONS ? AdminFunction.CONNECTION_ZONES : AdminFunction.STATISTICS; }
        static Category parse(String value) {
            if (value == null) return null;
            for (Category category : values()) if (category.name().equals(value)) return category;
            return null;
        }
    }
    /** A category counted from {@code countFrom} (an instant, ISO-8601 UTC), or with its full figures (null). */
    public record Baseline(String category, @JsonInclude(JsonInclude.Include.ALWAYS) String countFrom) { }
    static final Duration REPEAT = Duration.ofSeconds(10);
    private record Outcome<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;

    public StatisticsBaselines(PersistentAdminService admin) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    /** The moments recorded for this gate; a category absent counts in full. */
    static Map<Category, Instant> read(JdbcTemplate jdbc, String gate) {
        Map<Category, Instant> moments = new EnumMap<>(Category.class);
        jdbc.query("SELECT category,count_from FROM admin_statistics_baseline WHERE gate_hash=?", rs -> {
            Category category = Category.parse(rs.getString(1));
            if (category != null) moments.put(category, rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC));
        }, gate);
        return moments;
    }

    /** The recorded moments as the answers give them, in the order of the categories. */
    static List<Baseline> view(Map<Category, Instant> moments) {
        List<Baseline> list = new ArrayList<>();
        moments.forEach((category, at) -> list.add(new Baseline(category.name(), at.toString())));
        return List.copyOf(list);
    }

    /** Counts {@code category} again from now. */
    public Baseline reset(char[] token, String client, char[] adminToken, String category) {
        Category parsed = Category.parse(category);
        if (parsed == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS_RESET, (session, context) -> {
            if (!context.allows(parsed.reads())) return new Outcome<Baseline>(null, AdminException.Code.NOT_AUTHORIZED);
            Instant now = context.serverTime();
            List<LocalDateTime[]> existing = jdbc.query("SELECT count_from,set_at FROM admin_statistics_baseline WHERE gate_hash=? AND category=? FOR UPDATE",
                    (rs, i) -> new LocalDateTime[] { rs.getObject(1, LocalDateTime.class), rs.getObject(2, LocalDateTime.class) }, gate, parsed.name());
            if (!existing.isEmpty()) {
                Instant setAt = existing.getFirst()[1].toInstant(ZoneOffset.UTC);
                if (!now.isBefore(setAt) && now.isBefore(setAt.plus(REPEAT))) {
                    return new Outcome<>(new Baseline(parsed.name(), existing.getFirst()[0].toInstant(ZoneOffset.UTC).toString()), null);
                }
            }
            String actor = context.accountId().toString();
            jdbc.update("INSERT INTO admin_statistics_baseline (gate_hash,category,count_from,set_by,set_at) VALUES (?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE count_from=VALUES(count_from),set_by=VALUES(set_by),set_at=VALUES(set_at)",
                    gate, parsed.name(), sql(now), actor, sql(now));
            admin.auditEvent(now, "STATISTICS_RESET", actor, AdminFunction.STATISTICS_RESET.name(), "statistics_category", parsed.name(),
                    "COUNT_FROM_NOW", context.adminSessionId().toString());
            return new Outcome<>(new Baseline(parsed.name(), now.toString()), null);
        }, code -> new Outcome<Baseline>(null, code)));
    }

    /** Gives {@code category} its full figures back; repeating it changes nothing and writes nothing. */
    public Baseline restore(char[] token, String client, char[] adminToken, String category) {
        Category parsed = Category.parse(category);
        if (parsed == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS_RESET, (session, context) -> {
            if (!context.allows(parsed.reads())) return new Outcome<Baseline>(null, AdminException.Code.NOT_AUTHORIZED);
            int removed = jdbc.update("DELETE FROM admin_statistics_baseline WHERE gate_hash=? AND category=?", gate, parsed.name());
            if (removed > 0) {
                admin.auditEvent(context.serverTime(), "STATISTICS_RESTORE", context.accountId().toString(), AdminFunction.STATISTICS_RESET.name(),
                        "statistics_category", parsed.name(), "FULL_FIGURES", context.adminSessionId().toString());
            }
            return new Outcome<>(new Baseline(parsed.name(), null), null);
        }, code -> new Outcome<Baseline>(null, code)));
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal());
        return outcome.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "StatisticsBaselines[REDACTED]"; }
}
