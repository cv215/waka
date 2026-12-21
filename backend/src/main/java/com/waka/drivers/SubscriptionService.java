package com.waka.drivers;

import com.waka.controls.SubscriptionPolicy;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * R06/R12 for private drivers: one trial, started by the first completed paid service as a driver; paid periods of thirty
 * 24-hour periods, bought only once the trial has started, starting at payment confirmation or after the trial or paid period
 * still running. Since 21 December 2026 the founder decides from the administration whether a subscription is asked for, from
 * which day, at what price and with how long a trial ({@link SubscriptionPolicy}): off, nothing is sold and nothing is asked.
 */
public final class SubscriptionService {
    public static final Duration PERIOD = Duration.ofHours(30 * 24);
    public record PeriodView(UUID periodId, String state, int priceXaf, Instant startsAt, Instant endsAt, Instant createdAt) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final ProfileCrypto crypto;
    private final TransactionTemplate transactions;
    private final Clock clock;
    private final String gate;

    public SubscriptionService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager manager,
            PersistentDriverApplicationService applications, ProfileCrypto crypto, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        this.crypto = Objects.requireNonNull(crypto);
        this.transactions = new TransactionTemplate(Objects.requireNonNull(manager));
        this.clock = Objects.requireNonNull(clock);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock)) throw new IllegalArgumentException("SUBSCRIPTION_MISMATCH");
        gate = sessions.identityGateHash();
    }

    /**
     * Called inside the transaction that completes a paid service (end of a city ride, boarding of a
     * voyage): starts the trial of a private driver once, never again (a new phone or car does not restart it).
     */
    public static void startTrialIfFirst(JdbcTemplate jdbc, String gate, String driver, Instant now, String sourceType, String sourceId) {
        var category = jdbc.query("SELECT requested_category FROM driver_application WHERE gate_hash=? AND account_id=? AND state='approved'",
                (rs, n) -> rs.getString(1), gate, driver);
        if (category.isEmpty() || !"private".equals(category.getFirst())) return;
        jdbc.update("INSERT IGNORE INTO driver_trial (gate_hash,account_id,started_at,ends_at,source_type,source_id) VALUES (?,?,?,?,?,?)",
                gate, driver, sql(now), sql(now.plus(SubscriptionPolicy.read(jdbc, gate).trial())), sourceType, sourceId);
    }

    /** A33: a private driver whose trial has started buys a period; it waits for payment. Same key, same purchase. */
    public PeriodView purchase(char[] token, String client, UUID key) {
        if (key == null) throw new SubscriptionException(SubscriptionException.Code.INVALID_REQUEST);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "subscription-purchase-v1", key.toString());
            var previous = jdbc.query("SELECT id FROM subscription_period WHERE gate_hash=? AND request_mac=?", (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) return new Object[] { period(previous.getFirst()), null };
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            var basis = applications.accessBasisLocked(session.accountId(), now);
            if (basis == null || !"approved".equals(basis.state()) || !"private".equals(basis.category())) {
                return new Object[] { null, SubscriptionException.Code.NOT_PRIVATE_DRIVER };
            }
            SubscriptionPolicy policy = SubscriptionPolicy.read(jdbc, gate);
            if (!policy.started(now)) return new Object[] { null, SubscriptionException.Code.NOT_ON_SALE };
            // R12: no purchase before the first service; the trial must be able to start first.
            if (basis.trialEndsAt() == null) return new Object[] { null, SubscriptionException.Code.TRIAL_NOT_STARTED };
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO subscription_period (gate_hash,id,account_id,state,price_xaf,request_mac,created_at) VALUES (?,?,?,'awaiting_payment',?,?,?)",
                    gate, id, actor, policy.priceXaf(), request, sql(now));
            return new Object[] { period(id), null };
        }));
    }

    public List<PeriodView> mine(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> jdbc.query(
                "SELECT id FROM subscription_period WHERE gate_hash=? AND account_id=? ORDER BY created_at DESC,id LIMIT 50",
                (rs, n) -> rs.getString(1), gate, session.accountId().toString()).stream().map(this::period).toList());
    }

    /**
     * For the payment confirmation (to be wired with the provider): the period starts at the latest of now,
     * the trial end and the end of paid periods already scheduled, and lasts thirty 24-hour periods. Switched off, it waits
     * where the paid days stopped counting ({@link SubscriptionPolicy#frozenAt}). Repeating it changes nothing.
     */
    public PeriodView markPaid(UUID periodId) {
        return transactions.execute(status -> {
            var rows = jdbc.query("SELECT state FROM subscription_period WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, periodId.toString());
            if (rows.isEmpty()) throw new SubscriptionException(SubscriptionException.Code.NOT_FOUND);
            markPaidLocked(jdbc, gate, periodId.toString(), clock.instant().truncatedTo(ChronoUnit.MICROS));
            return period(periodId.toString());
        });
    }

    /** The same, inside the payment's transaction, with the period row already locked by the caller. */
    public static void markPaidLocked(JdbcTemplate jdbc, String gate, String periodId, Instant now) {
        var rows = jdbc.query("SELECT account_id,state FROM subscription_period WHERE gate_hash=? AND id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, periodId);
        if (rows.isEmpty() || !"awaiting_payment".equals(rows.getFirst()[1])) return;
        String account = rows.getFirst()[0];
        SubscriptionPolicy policy = SubscriptionPolicy.read(jdbc, gate);
        Instant start = policy.active() ? now : policy.paidUsedUntil(now);
        for (Instant end : List.of(
                // Switched off since the purchase: after the trial as it was written, never after one without an end.
                latest(jdbc, "SELECT ends_at FROM driver_trial WHERE gate_hash=? AND account_id=?", gate, account, policy.active() ? policy : null),
                latest(jdbc, "SELECT MAX(ends_at) FROM subscription_period WHERE gate_hash=? AND account_id=? AND state='paid'", gate, account, null))) {
            if (end.isAfter(start)) start = end;
        }
        jdbc.update("UPDATE subscription_period SET state='paid',starts_at=?,ends_at=? WHERE gate_hash=? AND id=?",
                sql(start), sql(start.plus(PERIOD)), gate, periodId);
    }

    /**
     * Inside the founder's change, before the new policy is written: no paid day is lost to a trial. The days each driver has
     * paid and not used yet keep their length and move to the end of his trial as {@code after} gives it; where they were is
     * said by {@code before} (the end of the former trial, where they stopped while it was off, or now). {@code longerDays}:
     * the trials still running are lengthened to that many days, null when they are not.
     */
    public static void followPolicy(JdbcTemplate jdbc, String gate, SubscriptionPolicy before, SubscriptionPolicy after, Integer longerDays, Instant now) {
        if (!after.active()) return;
        LocalDateTime used = sql(before.paidUsedUntil(now)), next = sql(after.paidUsedUntil(now)), at = sql(now);
        int days = longerDays == null ? 0 : longerDays;
        jdbc.update("UPDATE subscription_period p JOIN (SELECT f.account_id,TIMESTAMPDIFF(MICROSECOND,GREATEST(f.first_start,CAST(? AS DATETIME(6)),"
                + "COALESCE(t.ends_at,CAST(? AS DATETIME(6)))),GREATEST(CAST(? AS DATETIME(6)),COALESCE(IF(?>0 AND t.ends_at>CAST(? AS DATETIME(6)),"
                + "GREATEST(t.ends_at,t.started_at+INTERVAL ? DAY),t.ends_at),CAST(? AS DATETIME(6))))) AS moved FROM (SELECT account_id,MIN(starts_at) AS first_start "
                + "FROM subscription_period WHERE gate_hash=? AND state='paid' AND ends_at>? GROUP BY account_id) f LEFT JOIN driver_trial t ON t.gate_hash=? "
                + "AND t.account_id=f.account_id) m ON m.account_id=p.account_id SET p.starts_at=p.starts_at+INTERVAL m.moved MICROSECOND,"
                + "p.ends_at=p.ends_at+INTERVAL m.moved MICROSECOND WHERE p.gate_hash=? AND p.state='paid' AND p.ends_at>? AND m.moved<>0",
                used, used, next, days, at, days, next, gate, used, gate, gate, used);
        if (days > 0) {
            jdbc.update("UPDATE driver_trial SET ends_at=started_at+INTERVAL ? DAY WHERE gate_hash=? AND ends_at>? AND ends_at<started_at+INTERVAL ? DAY",
                    days, gate, at, days);
        }
    }

    /** The date asked for (the trial's as {@code policy} gives it), or the beginning of time without one. */
    private static Instant latest(JdbcTemplate jdbc, String sql, String gate, String account, SubscriptionPolicy policy) {
        for (var end : jdbc.query(sql, (rs, n) -> rs.getObject(1, LocalDateTime.class), gate, account)) {
            if (end != null) return policy == null ? end.toInstant(ZoneOffset.UTC) : policy.trialEnd(end.toInstant(ZoneOffset.UTC));
        }
        return Instant.EPOCH;
    }

    private PeriodView period(String id) {
        return jdbc.query("SELECT * FROM subscription_period WHERE gate_hash=? AND id=?", (rs, n) -> new PeriodView(UUID.fromString(id),
                rs.getString("state"), rs.getInt("price_xaf"), nullable(rs.getObject("starts_at", LocalDateTime.class)),
                nullable(rs.getObject("ends_at", LocalDateTime.class)), rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC)),
                gate, id).getFirst();
    }
    private static PeriodView unwrap(Object[] out) {
        if (out[1] != null) throw new SubscriptionException((SubscriptionException.Code) out[1]);
        return (PeriodView) out[0];
    }
    private static Instant nullable(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "SubscriptionService[REDACTED]"; }
}
