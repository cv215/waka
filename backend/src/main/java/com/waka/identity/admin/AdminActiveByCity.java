package com.waka.identity.admin;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Active clients city by city (founder, 6 December 2026), STATISTICS. Counts only: never a name, an identifier, an
 * address or a stop's own text.
 * <ul>
 *   <li>Active client: a person with at least one finished city ride or one boarded voyage seat in the last 7, 30 or 90
 *   days, counted in the city of departure (the served city of the ride's quote; the known town named by the voyage's
 *   departure stop, else « Autre ville »). Someone active in two cities counts in each, once in the total.</li>
 *   <li>Connected user: an account still open with a session used in the last 30 days, counted in the city of their
 *   latest trip of the last 90 days (as client or as driver), else « Ville non connue »; a driver is a person whose
 *   driver file is approved, every other person a client.</li>
 * </ul>
 * Rights are checked on every call; the answer is kept 60 seconds, the same for every holder of STATISTICS.
 */
public final class AdminActiveByCity {
    public static final List<Integer> WINDOWS = List.of(7, 30, 90);
    static final int CONNECTED_DAYS = 30;
    static final Duration KEPT = Duration.ofSeconds(60);
    public record CityRow(String city, String label, long active7, long active30, long active90, long connected,
            long connectedDrivers, long connectedClients) { }
    public record View(String generatedAt, List<CityRow> cities, CityRow total) { }
    private record Kept(Instant at, View view) { }
    private record Seen(String account, String city, Instant at) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private volatile Kept kept;
    private final Object computing = new Object();

    public AdminActiveByCity(PersistentAdminService admin) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public View view(char[] token, String client, char[] adminToken) {
        record Out(Instant now, AdminException.Code refusal) { }
        Out allowed = admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS,
                (session, context) -> new Out(context.serverTime(), null), code -> new Out(null, code));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal());
        Instant now = allowed.now();
        Kept entry = kept;
        if (entry != null && !now.isBefore(entry.at()) && now.isBefore(entry.at().plus(KEPT))) return entry.view();
        synchronized (computing) {
            entry = kept;
            if (entry != null && !now.isBefore(entry.at()) && now.isBefore(entry.at().plus(KEPT))) return entry.view();
            View view = compute(now);
            kept = new Kept(now, view);
            return view;
        }
    }

    View compute(Instant now) {
        LocalDateTime since90 = sql(now.minus(Duration.ofDays(90))), until = sql(now);
        // As client: the latest finished ride or boarded seat per person and city.
        List<Seen> asClient = new ArrayList<>();
        jdbc.query("SELECT r.client_account_id,q.city_code,MAX(r.ended_at) FROM ride_reservation r "
                + "JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id "
                + "WHERE r.gate_hash=? AND r.state='finished' AND r.ended_at>=? AND r.ended_at<=? GROUP BY r.client_account_id,q.city_code",
                rs -> { asClient.add(new Seen(rs.getString(1), city(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)))); },
                gate, since90, until);
        jdbc.query("SELECT vr.client_account_id,st.place,MAX(vr.boarded_at) FROM voyage_reservation vr "
                + "JOIN voyage_stop st ON st.gate_hash=vr.gate_hash AND st.voyage_id=vr.voyage_id AND st.stop_index=vr.from_index "
                + "WHERE vr.gate_hash=? AND vr.state='boarded' AND vr.boarded_at>=? AND vr.boarded_at<=? GROUP BY vr.client_account_id,st.place",
                rs -> { asClient.add(new Seen(rs.getString(1), CameroonCities.code(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)))); },
                gate, since90, until);
        // As driver: finished rides and published voyages (departure stop), only to place connected drivers.
        List<Seen> asDriver = new ArrayList<>();
        jdbc.query("SELECT r.driver_account_id,q.city_code,MAX(r.ended_at) FROM ride_reservation r "
                + "JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id "
                + "WHERE r.gate_hash=? AND r.state='finished' AND r.ended_at>=? AND r.ended_at<=? GROUP BY r.driver_account_id,q.city_code",
                rs -> { asDriver.add(new Seen(rs.getString(1), city(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)))); },
                gate, since90, until);
        jdbc.query("SELECT v.driver_account_id,st.place,MAX(v.departure_at) FROM voyage v "
                + "JOIN voyage_stop st ON st.gate_hash=v.gate_hash AND st.voyage_id=v.id AND st.stop_index=0 "
                + "WHERE v.gate_hash=? AND v.state='published' AND v.departure_at>=? AND v.departure_at<=? GROUP BY v.driver_account_id,st.place",
                rs -> { asDriver.add(new Seen(rs.getString(1), CameroonCities.code(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)))); },
                gate, since90, until);

        Map<String, long[]> counts = new HashMap<>();
        long[] total = new long[6];
        int w = 0;
        for (int days : WINDOWS) {
            Instant from = now.minus(Duration.ofDays(days));
            Map<String, Set<String>> perCity = new HashMap<>();
            Set<String> all = new HashSet<>();
            for (Seen seen : asClient) {
                if (seen.at.isBefore(from)) continue;
                perCity.computeIfAbsent(seen.city, c -> new HashSet<>()).add(seen.account);
                all.add(seen.account);
            }
            for (var e : perCity.entrySet()) counts.computeIfAbsent(e.getKey(), c -> new long[6])[w] = e.getValue().size();
            total[w] = all.size();
            w++;
        }

        Set<String> drivers = new HashSet<>(jdbc.queryForList(
                "SELECT DISTINCT account_id FROM driver_application WHERE gate_hash=? AND state='approved'", String.class, gate));
        Map<String, Seen> latest = new HashMap<>();
        for (List<Seen> list : List.of(asClient, asDriver)) {
            for (Seen seen : list) latest.merge(seen.account, seen, (a, b) -> b.at.isAfter(a.at) ? b : a);
        }
        List<String> connected = jdbc.queryForList("SELECT DISTINCT s.account_id FROM identity_session s JOIN identity_account a "
                + "ON a.gate_hash=s.gate_hash AND a.id=s.account_id WHERE s.gate_hash=? AND s.last_seen_at>=? AND a.status IN ('ACTIVE','CLOSING')",
                String.class, gate, sql(now.minus(Duration.ofDays(CONNECTED_DAYS))));
        for (String account : connected) {
            Seen seen = latest.get(account);
            long[] row = counts.computeIfAbsent(seen == null ? CameroonCities.UNKNOWN : seen.city, c -> new long[6]);
            boolean driver = drivers.contains(account);
            row[3]++; row[driver ? 4 : 5]++;
            total[3]++; total[driver ? 4 : 5]++;
        }

        List<CityRow> rows = new ArrayList<>();
        for (var e : counts.entrySet()) {
            long[] c = e.getValue();
            rows.add(new CityRow(e.getKey(), CameroonCities.label(e.getKey()), c[0], c[1], c[2], c[3], c[4], c[5]));
        }
        // The busiest first; the unknown and other towns last.
        rows.sort(Comparator.comparing((CityRow r) -> CameroonCities.UNKNOWN.equals(r.city()) || CameroonCities.OTHER.equals(r.city()))
                .thenComparing(Comparator.comparingLong(CityRow::active30).reversed())
                .thenComparing(Comparator.comparingLong(CityRow::connected).reversed())
                .thenComparing(CityRow::label));
        return new View(now.toString(), List.copyOf(rows),
                new CityRow("TOUTES", "Toutes les villes", total[0], total[1], total[2], total[3], total[4], total[5]));
    }

    private static String city(String code) { return code == null ? CameroonCities.UNKNOWN : code; }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "AdminActiveByCity[REDACTED]"; }
}
