package com.waka.identity.admin;

import com.waka.identity.email.EmailAddress;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The kind of device each account opens Ouimoon on (founder, 18 December 2026: « tu arrives à reconnaître les téléphones
 * sur lesquels chacun ouvre l'app ? », then « Oui, le type seulement » and « Totaux + recherche »). Never the model, the
 * number nor the point of the phone: one of {@link #KINDS}, with the last opening.
 * <ul>
 *   <li>The phone sends its kind when the app opens; the same kind of the same account is written at most once every 10
 *   minutes. A kind the list does not know is refused before this (400).</li>
 *   <li>The counts (STATISTICS): the open accounts seen on each kind in the last 30 days, and how many people that makes;
 *   never a name nor an identifier. Each reading is written to the audit journal, at most one every 5 seconds per
 *   administrative session.</li>
 *   <li>One account by its e-mail address, with DIRECTION only (the founder, and whoever he gave it to, K106; never his own account to them): its
 *   kinds and their last opening. Each search is written to the audit journal with the account found (never the
 *   address), at most 30 an hour.</li>
 *   <li>The rows go at once when the account is closed (AccountDeletions).</li>
 * </ul>
 */
public final class AccountDevices {
    /** iPhone: icon of the home screen, or a browser; Android: the Play Store app, an icon of the home screen, or a browser. */
    public static final List<String> KINDS = List.of("iphone_home", "iphone_browser", "android_store", "android_home",
            "android_browser", "computer");
    public static final int DAYS = 30;
    static final Duration SPACING = Duration.ofMinutes(10), READING_SPACING = Duration.ofSeconds(5);
    static final int SEARCHES_AN_HOUR = 30;

    /** {@code people}: the accounts seen on this kind in the window. */
    public record KindCount(String kind, long people) { }
    /** {@code people}: the accounts seen on at least one kind in the window (one person may use two kinds). */
    public record Totals(String generatedAt, int days, List<KindCount> kinds, long people) { }
    public record Seen(String kind, String lastOpenedAt) { }
    /** {@code found}: an open account has this address; {@code devices} newest first, empty when it never sent one. */
    public record Found(boolean found, List<Seen> devices) { }
    private record Allowed<T>(T value, AdminException.Code refusal, long retryAfter) { }
    private record Reading(Instant at, Totals totals) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    /** The last reading of each administrative session (a few hundred at most: sessions last 15 minutes idle). */
    private final Map<String, Reading> lastReading = new java.util.concurrent.ConcurrentHashMap<>();

    public AccountDevices(PersistentSessionService sessions, PersistentAdminService admin) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        if (!sessions.identityGateHash().equals(gate)) throw new IllegalArgumentException("DEVICES_DEPENDENCIES_MISMATCH");
    }

    public static boolean known(String kind) { return kind != null && KINDS.contains(kind); }

    /** The caller's kind of device, sent when the app opens. False when nothing was written (the same kind within 10 minutes). */
    public boolean report(char[] token, String client, String kind) {
        if (!known(kind)) throw new IllegalArgumentException("DEVICE_UNKNOWN");
        return sessions.withAuthenticatedSession(token, client,
                session -> write(jdbc, gate, session.accountId().toString(), kind, session.serverTime()));
    }

    static boolean write(JdbcTemplate jdbc, String gate, String account, String kind, Instant now) {
        int written = jdbc.update("UPDATE account_device SET seen_at=? WHERE gate_hash=? AND account_id=? AND kind=? AND seen_at<=?",
                sql(now), gate, account, kind, sql(now.minus(SPACING)));
        if (written == 0) {
            written = jdbc.update("INSERT IGNORE INTO account_device (gate_hash,account_id,kind,seen_at) VALUES (?,?,?,?)",
                    gate, account, kind, sql(now));
        }
        return written > 0;
    }

    /**
     * STATISTICS: how many open accounts opened Ouimoon on each kind in the last 30 days. Read again within 5 seconds by the
     * same administrative session: the same answer, one line in the journal, never a refusal (26 December 2026).
     */
    public Totals totals(char[] token, String client, char[] adminToken) {
        Allowed<Totals> allowed = admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS, (session, context) -> {
            Instant now = context.serverTime();
            String adminSession = context.adminSessionId().toString();
            Reading last = lastReading.get(adminSession);
            if (last != null && now.isBefore(last.at().plus(READING_SPACING))) return new Allowed<>(last.totals(), null, 0);
            admin.auditEvent(now, "ACCOUNT_DEVICES_READ", context.accountId().toString(), AdminFunction.STATISTICS.name(),
                    "account_device", "ALL", "COUNTS_ONLY", adminSession);
            Totals totals = compute(now);
            lastReading.put(adminSession, new Reading(now, totals));
            if (lastReading.size() > 1_000) lastReading.values().removeIf(reading -> reading.at().isBefore(now.minus(Duration.ofHours(1))));
            return new Allowed<>(totals, null, 0);
        }, code -> new Allowed<Totals>(null, code, 0));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal(), allowed.retryAfter());
        return allowed.value();
    }

    Totals compute(Instant now) {
        LocalDateTime since = sql(now.minus(Duration.ofDays(DAYS)));
        Map<String, Long> counts = new LinkedHashMap<>();
        for (String kind : KINDS) counts.put(kind, 0L);
        jdbc.query("SELECT d.kind,COUNT(*) FROM account_device d JOIN identity_account a ON a.gate_hash=d.gate_hash AND a.id=d.account_id "
                + "WHERE d.gate_hash=? AND a.status='ACTIVE' AND d.seen_at>=? GROUP BY d.kind",
                rs -> { if (counts.containsKey(rs.getString(1))) counts.put(rs.getString(1), rs.getLong(2)); }, gate, since);
        Long people = jdbc.queryForObject("SELECT COUNT(DISTINCT d.account_id) FROM account_device d JOIN identity_account a "
                + "ON a.gate_hash=d.gate_hash AND a.id=d.account_id WHERE d.gate_hash=? AND a.status='ACTIVE' AND d.seen_at>=?",
                Long.class, gate, since);
        List<KindCount> kinds = new ArrayList<>();
        counts.forEach((kind, n) -> kinds.add(new KindCount(kind, n)));
        return new Totals(now.toString(), DAYS, List.copyOf(kinds), people == null ? 0 : people);
    }

    /**
     * DIRECTION only: the kinds of the open account with this address. An address that is not one is
     * refused (INVALID_REQUEST) and written nowhere; any other search is written to the journal, found or not.
     */
    public Found search(char[] token, String client, char[] adminToken, String email) {
        String address;
        try { address = EmailAddress.normalize(email); }
        catch (RuntimeException wrong) { throw new AdminException(AdminException.Code.INVALID_REQUEST); }
        String mac = sessions.emailLookupHash(address);
        Allowed<Found> allowed = admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) -> {
            Instant now = context.serverTime();
            String actor = context.accountId().toString();
            // Second review, 18 December 2026: one searcher at a time, so that searches sent together from several
            // administrative sessions cannot each read 29 and all pass.
            jdbc.queryForObject("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, actor);
            Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='ACCOUNT_DEVICE_SEARCH' AND actor_ref=? "
                    + "AND occurred_at>?", Integer.class, actor, sql(now.minus(Duration.ofHours(1))));
            if (recent != null && recent >= SEARCHES_AN_HOUR) return new Allowed<Found>(null, AdminException.Code.RATE_LIMITED, 3600);
            List<String> accounts = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? AND status='ACTIVE'",
                    (rs, n) -> rs.getString(1), gate, mac);
            // Asked about the founder by somebody else: not found, here and in the journal they may read.
            String account = accounts.size() == 1 && !FounderShield.covers(jdbc, gate, accounts.getFirst(), context) ? accounts.getFirst() : null;
            admin.auditEvent(now, "ACCOUNT_DEVICE_SEARCH", actor, context.scope(AdminFunction.DIRECTION), "identity_account",
                    account == null ? "NONE" : account, "DEVICE_KIND_ONLY", context.adminSessionId().toString());
            if (account == null) return new Allowed<>(new Found(false, List.of()), null, 0);
            List<Seen> devices = jdbc.query("SELECT kind,seen_at FROM account_device WHERE gate_hash=? AND account_id=? ORDER BY seen_at DESC,kind",
                    (rs, n) -> new Seen(rs.getString(1), rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC).toString()), gate, account);
            return new Allowed<>(new Found(true, List.copyOf(devices)), null, 0);
        }, code -> new Allowed<Found>(null, code, 0));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal(), allowed.retryAfter());
        return allowed.value();
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "AccountDevices[REDACTED]"; }
}
