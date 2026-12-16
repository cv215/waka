package com.waka.finance;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * FINANCE (R14): the totals of the ledger, the money WAKA should find at the provider, and the cases a person
 * must settle after checking the provider's dashboard: a payment whose amount did not match, a payment or
 * a withdrawal without a final status after an hour. Each decision is written to the audit journal; an agent
 * never settles their own money. No identity or phone number is shown.
 */
public final class FinanceAdminService {
    /** K43: {@code promotionsXaf} is the balance of the launch offers' account, minus what Ouimoon paid for them (≤ 0). */
    public record Overview(long creditXaf, long earningsXaf, long heldXaf, long payoutsInFlightXaf, long revenueXaf,
            long promotionsXaf, long expectedAtProviderXaf, int openCases, Instant at) { }
    public record Case(String kind, UUID id, String state, String method, long amountXaf, Instant createdAt) { }
    /**
     * The gauge of WAKA's balance at the provider (founder, 3 December 2026). {@code supported} is false when the provider
     * does not give its balance; {@code fresh} is false when it could not be read just now (the last reading is shown).
     * {@code percent} compares what can leave now with the starting balance; {@code low} warns below 20 % of it, or when
     * the provider blocks every outflow.
     */
    public record ProviderBalance(String provider, boolean supported, boolean fresh, Long availableXaf, Long pendingXaf, Long frozenXaf,
            boolean frozen, long referenceXaf, Instant referenceAt, Instant readAt, Integer percent, boolean low) { }
    /** Below this share of the starting balance, the administration warns. */
    public static final int LOW_PERCENT = 20;
    /** A reading younger than this is reused: SasPay allows 300 requests a minute for the whole account. */
    static final long READ_EVERY_SECONDS = 60;
    /** After a failed reading, the provider is left alone this long: a provider that is down is not asked on every click. */
    static final long RETRY_AFTER_SECONDS = 30;
    /** One reading at a time per provider, so that two agents never ask together nor write an older reading last. */
    private final java.util.concurrent.ConcurrentHashMap<String, Object> reading = new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.concurrent.ConcurrentHashMap<String, Instant> failedAt = new java.util.concurrent.ConcurrentHashMap<>();
    private record Out<T>(T value, AdminException.Code refusal) { }
    private static final String REASON = "[A-Z][A-Z0-9_]{2,47}";

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final PaymentProvider provider;

    public FinanceAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc) {
        this(sessions, admin, jdbc, null);
    }

    /** {@code provider} is the one WAKA uses now; null when none is assembled (the gauge then says so). */
    public FinanceAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, PaymentProvider provider) {
        this.provider = provider;
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!Objects.requireNonNull(sessions).usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FINANCE_MISMATCH");
        gate = sessions.identityGateHash();
    }

    public Overview overview(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> new Out<>(new Overview(
                total("acct:%"), total("earn:%"), total("hold:%"), total("payout:%"), Ledger.balance(jdbc, gate, Ledger.REVENUE),
                Ledger.balance(jdbc, gate, PromotionService.ACCOUNT), -total("provider:%"), cases(session.serverTime()).size(), session.serverTime()), null),
                code -> new Out<Overview>(null, code)));
    }

    public List<Case> cases(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE,
                (session, context) -> new Out<>(cases(session.serverTime()), null), code -> new Out<List<Case>>(null, code)));
    }

    /**
     * After checking the provider's dashboard: {@code received} credits what really arrived (1 F up to the
     * amount asked) to the payer's WAKA credit, never to the service; {@code not_received} closes it as failed.
     *
     * <p>15 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
     * personnes »): the provider is asked too. Nobody credits a payment it says failed, nor more than it received. What it
     * does not confirm (no final word, or received without a readable amount) and closing one it did receive are for a
     * super administrator only. The journal keeps the amount.
     */
    public Case resolvePayment(char[] token, String client, char[] adminToken, UUID paymentId, String outcome, long receivedXaf, String reasonCode) {
        if (paymentId == null || reasonCode == null || !reasonCode.matches(REASON) || !Set.of("received", "not_received").contains(outcome)
                || ("received".equals(outcome) ? receivedXaf < 1 : receivedXaf != 0)) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        PaymentProvider.Status said = said(token, client, adminToken, "payment", paymentId);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            var rows = jdbc.query("SELECT account_id,state,charged_xaf,created_at,provider FROM payment WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getLong(3), rs.getObject(4, LocalDateTime.class), rs.getString(5) },
                    gate, paymentId.toString());
            if (rows.isEmpty() || rows.getFirst()[0].equals(context.accountId().toString())) return new Out<Case>(null, AdminException.Code.NOT_FOUND);
            Object[] p = rows.getFirst();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            if (!open("payment", (String) p[1], (LocalDateTime) p[3], now)) return new Out<Case>(null, AdminException.Code.NOT_FOUND);
            boolean superAdmin = context.allows(AdminFunction.HABILITATIONS);
            if (said == null && !superAdmin) return new Out<Case>(null, AdminException.Code.PROVIDER_UNCONFIRMED);
            // A payment changed by hand credits nobody, whoever asks for it.
            if ("received".equals(outcome) && !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PAYMENT, paymentId.toString())) {
                return new Out<Case>(null, AdminException.Code.PROVIDER_DISAGREES);
            }
            if ("received".equals(outcome)) {
                if (receivedXaf > (Long) p[2] || p[4] == null) return new Out<Case>(null, AdminException.Code.INVALID_REQUEST);
                if (said != null && (said.state() == PaymentProvider.State.FAILED || said.amountXaf() != null && receivedXaf > said.amountXaf())) {
                    return new Out<Case>(null, AdminException.Code.PROVIDER_DISAGREES);
                }
                if (said != null && said.amountXaf() == null && !superAdmin) return new Out<Case>(null, AdminException.Code.PROVIDER_UNCONFIRMED);
                Ledger.post(jdbc, gate, "payment:" + paymentId, now, List.of(
                        new Ledger.Line("provider:" + p[4], Ledger.account((String) p[0]), receivedXaf)));
            } else if (said != null && said.state() == PaymentProvider.State.SUCCEEDED && !superAdmin) {
                return new Out<Case>(null, AdminException.Code.PROVIDER_DISAGREES);
            }
            jdbc.update("UPDATE payment SET state=?,applied=0,settled_at=? WHERE gate_hash=? AND id=?",
                    "received".equals(outcome) ? "succeeded" : "failed", sql(now), gate, paymentId.toString());
            audit(now, context, "PAYMENT_RESOLVED", "payment", paymentId, reasonCode,
                    outcome.toUpperCase(java.util.Locale.ROOT) + "_" + ("received".equals(outcome) ? receivedXaf : (Long) p[2]));
            return new Out<>(payment(paymentId.toString()), null);
        }, code -> new Out<Case>(null, code)));
    }

    /**
     * After checking the provider's dashboard: {@code sent} closes the withdrawal; {@code not_sent} gives everything back.
     * 15 December 2026: the provider is asked too. Nobody declares the opposite of what it says, and what it does not
     * confirm is decided by a super administrator only. The journal keeps the amount taken from the pocket.
     */
    public Case resolveWithdrawal(char[] token, String client, char[] adminToken, UUID withdrawalId, String outcome, String reasonCode) {
        if (withdrawalId == null || reasonCode == null || !reasonCode.matches(REASON) || !Set.of("sent", "not_sent").contains(outcome)) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        PaymentProvider.Status said = said(token, client, adminToken, "withdrawal", withdrawalId);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            var rows = jdbc.query("SELECT account_id,state,amount_xaf,fee_xaf,pocket,provider,created_at FROM withdrawal WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getLong(3), rs.getLong(4), rs.getString(5), rs.getString(6),
                            rs.getObject(7, LocalDateTime.class) }, gate, withdrawalId.toString());
            if (rows.isEmpty() || rows.getFirst()[0].equals(context.accountId().toString())) return new Out<Case>(null, AdminException.Code.NOT_FOUND);
            Object[] w = rows.getFirst();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            if (!open("withdrawal", (String) w[1], (LocalDateTime) w[6], now)) return new Out<Case>(null, AdminException.Code.NOT_FOUND);
            if (said != null && said.state() != ("sent".equals(outcome) ? PaymentProvider.State.SUCCEEDED : PaymentProvider.State.FAILED)) {
                return new Out<Case>(null, AdminException.Code.PROVIDER_DISAGREES);
            }
            if (said == null && !context.allows(AdminFunction.HABILITATIONS)) return new Out<Case>(null, AdminException.Code.PROVIDER_UNCONFIRMED);
            String id = withdrawalId.toString();
            if ("sent".equals(outcome)) PaymentService.sent(jdbc, gate, id, (String) w[5], now);
            else PaymentService.giveBack(jdbc, gate, id, now);
            jdbc.update("UPDATE withdrawal SET state=?,settled_at=? WHERE gate_hash=? AND id=?",
                    "sent".equals(outcome) ? "succeeded" : "failed", sql(now), gate, id);
            audit(now, context, "WITHDRAWAL_RESOLVED", "withdrawal", withdrawalId, reasonCode,
                    outcome.toUpperCase(java.util.Locale.ROOT) + "_" + ((Long) w[2] + (Long) w[3]));
            return new Out<>(withdrawal(id), null);
        }, code -> new Out<Case>(null, code)));
    }

    /**
     * What the provider says of this payment or withdrawal now, asked once the agent is checked and outside any database
     * transaction; null when it says nothing final (still waiting, unreachable, another provider or currency, no reference).
     */
    private PaymentProvider.Status said(char[] token, String client, char[] adminToken, String kind, UUID id) {
        boolean payment = "payment".equals(kind);
        String[] item = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            var rows = jdbc.query("SELECT account_id,provider,provider_reference FROM " + (payment ? "payment" : "withdrawal") + " WHERE gate_hash=? AND id=?",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) }, gate, id.toString());
            return rows.isEmpty() || rows.getFirst()[0].equals(context.accountId().toString())
                    ? new Out<String[]>(null, AdminException.Code.NOT_FOUND) : new Out<>(rows.getFirst(), null);
        }, code -> new Out<String[]>(null, code)));
        if (provider == null || item[2] == null || !provider.name().equals(item[1])) return null;
        // Never the word of the provider about another operation: a reference it did not give for this one is not used.
        if (!MoneySeals.genuine(jdbc, gate, payment ? MoneySeals.Kind.PAYMENT_REFERENCE : MoneySeals.Kind.WITHDRAWAL_REFERENCE, id.toString())) return null;
        try {
            PaymentProvider.Status status = payment ? provider.payment(item[2]) : provider.transfer(item[2]);
            boolean francs = status.currency() == null || "XAF".equals(status.currency());
            return status.state() == PaymentProvider.State.PENDING || !francs ? null : status;
        } catch (PaymentProvider.ProviderUnavailable silent) {
            return null;
        }
    }

    /**
     * FINANCE: the gauge. The agent is checked first; the provider is then asked (read-only) at most once a minute,
     * outside any database transaction, and the reading is kept. A provider that cannot be reached leaves the last
     * reading, marked not fresh.
     */
    public ProviderBalance providerBalance(char[] token, String client, char[] adminToken) {
        Instant now = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE,
                (session, context) -> new Out<>(session.serverTime().truncatedTo(ChronoUnit.MICROS), null), code -> new Out<Instant>(null, code)));
        if (provider == null) return new ProviderBalance("none", false, false, null, null, null, false, 0, null, null, null, false);
        String name = provider.name();
        synchronized (reading.computeIfAbsent(name, n -> new Object())) {
            return read(name, now);
        }
    }

    private ProviderBalance read(String name, Instant now) {
        ProviderBalance kept = gauge(name, true);
        if (kept != null && kept.readAt() != null && kept.readAt().isAfter(now.minusSeconds(READ_EVERY_SECONDS))) return kept;
        ProviderBalance stale = kept == null ? new ProviderBalance(name, true, false, null, null, null, false, 0, null, null, null, false)
                : gauge(name, false);
        Instant failed = failedAt.get(name);
        if (failed != null && failed.isAfter(now.minusSeconds(RETRY_AFTER_SECONDS))) return stale;
        PaymentProvider.Balance balance;
        try {
            balance = provider.balance();
        } catch (PaymentProvider.ProviderUnavailable unreachable) {
            failedAt.put(name, now);
            return stale;
        }
        failedAt.remove(name);
        if (balance == null) return new ProviderBalance(name, false, false, null, null, null, false, 0, null, null, null, false);
        // The first reading above zero becomes the starting balance; later readings never move it.
        jdbc.update("INSERT INTO provider_balance_gauge (gate_hash,provider,reference_xaf,reference_at,available_xaf,pending_xaf,frozen_xaf,is_frozen,read_at) "
                + "VALUES (?,?,?,?,?,?,?,?,?) ON DUPLICATE KEY UPDATE "
                + "reference_at=IF(reference_xaf=0 AND VALUES(available_xaf)>0, VALUES(read_at), reference_at), "
                + "reference_xaf=IF(reference_xaf=0, VALUES(available_xaf), reference_xaf), "
                + "available_xaf=VALUES(available_xaf), pending_xaf=VALUES(pending_xaf), frozen_xaf=VALUES(frozen_xaf), "
                + "is_frozen=VALUES(is_frozen), read_at=VALUES(read_at)",
                gate, name, balance.availableXaf(), balance.availableXaf() > 0 ? sql(now) : null, balance.availableXaf(), balance.pendingXaf(),
                balance.frozenXaf(), balance.frozen(), sql(now));
        return gauge(name, true);
    }

    /**
     * FINANCE: the balance read last becomes the new starting balance (after a top-up, or to restart the gauge). Audited
     * with its reason and the amount kept; refused while nothing above zero has been read, and on a reading older than a
     * minute (a provider that does not answer is never the base of a new start). Asking again changes nothing.
     */
    public ProviderBalance resetProviderBalance(char[] token, String client, char[] adminToken, String reasonCode) {
        if (reasonCode == null || !reasonCode.matches(REASON)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            if (provider == null) return new Out<ProviderBalance>(null, AdminException.Code.NOT_FOUND);
            String name = provider.name();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            ProviderBalance current = gauge(name, true);
            if (current == null || current.availableXaf() == null || current.availableXaf() <= 0 || current.readAt() == null
                    || !current.readAt().isAfter(now.minusSeconds(READ_EVERY_SECONDS))) {
                return new Out<ProviderBalance>(null, AdminException.Code.NOT_FOUND);
            }
            if (current.referenceXaf() == current.availableXaf()) return new Out<>(current, null);
            int changed = jdbc.update("UPDATE provider_balance_gauge SET reference_xaf=available_xaf,reference_at=? "
                    + "WHERE gate_hash=? AND provider=? AND available_xaf=? AND read_at=?", sql(now), gate, name, current.availableXaf(),
                    sql(current.readAt()));
            if (changed == 0) return new Out<ProviderBalance>(null, AdminException.Code.NOT_FOUND);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), "PROVIDER_GAUGE_RESET", context.accountId().toString(), "FINANCE", "provider_balance_gauge",
                    name + ":" + current.availableXaf(), reasonCode, "APPLIED", context.adminSessionId().toString());
            return new Out<>(gauge(name, true), null);
        }, code -> new Out<ProviderBalance>(null, code)));
    }

    private ProviderBalance gauge(String name, boolean fresh) {
        var rows = jdbc.query("SELECT * FROM provider_balance_gauge WHERE gate_hash=? AND provider=?", (rs, n) -> {
            long reference = rs.getLong("reference_xaf"), available = rs.getLong("available_xaf");
            boolean frozen = rs.getBoolean("is_frozen");
            Integer percent = reference > 0 ? (int) Math.min(available * 100 / reference, 999) : null;
            boolean low = frozen || reference > 0 && available * 100 < reference * LOW_PERCENT;
            return new ProviderBalance(name, true, fresh, available, rs.getLong("pending_xaf"), rs.getLong("frozen_xaf"), frozen, reference,
                    instant(rs.getObject("reference_at", LocalDateTime.class)), instant(rs.getObject("read_at", LocalDateTime.class)), percent, low);
        }, gate, name);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }

    // ---- Helpers ----

    /** A case needs a person: an amount mismatch at once, anything else without a final status after an hour. */
    private static boolean open(String kind, String state, LocalDateTime created, Instant now) {
        if ("review".equals(state)) return true;
        boolean waiting = "payment".equals(kind) ? "pending".equals(state) : Set.of("pending", "sent").contains(state);
        return waiting && !created.toInstant(ZoneOffset.UTC).isAfter(now.minusSeconds(3600));
    }

    private List<Case> cases(Instant now) {
        LocalDateTime hourAgo = sql(now.minusSeconds(3600));
        List<Case> cases = new ArrayList<>(jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND (state='review' OR (state='pending' AND created_at<=?)) "
                + "ORDER BY created_at LIMIT 100", (rs, n) -> paymentCase(rs), gate, hourAgo));
        cases.addAll(jdbc.query("SELECT * FROM withdrawal WHERE gate_hash=? AND state IN ('pending','sent') AND created_at<=? ORDER BY created_at LIMIT 100",
                (rs, n) -> withdrawalCase(rs), gate, hourAgo));
        return List.copyOf(cases);
    }
    private Case payment(String id) { return jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND id=?", (rs, n) -> paymentCase(rs), gate, id).getFirst(); }
    private Case withdrawal(String id) { return jdbc.query("SELECT * FROM withdrawal WHERE gate_hash=? AND id=?", (rs, n) -> withdrawalCase(rs), gate, id).getFirst(); }
    private static Case paymentCase(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Case("payment", UUID.fromString(rs.getString("id")), rs.getString("state"), rs.getString("method"), rs.getLong("charged_xaf"),
                rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC));
    }
    private static Case withdrawalCase(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Case("withdrawal", UUID.fromString(rs.getString("id")), rs.getString("state"), rs.getString("method"), rs.getLong("amount_xaf"),
                rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC));
    }
    /** Received minus given, over every account whose name starts the same way. */
    private long total(String pattern) {
        Long in = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND credit_account LIKE ?", Long.class, gate, pattern);
        Long out = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND debit_account LIKE ?", Long.class, gate, pattern);
        return in - out;
    }
    private void audit(Instant now, PersistentAdminService.AdminContext context, String event, String objectType, UUID id, String reason, String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(), "FINANCE", objectType, id.toString(), reason, outcome, context.adminSessionId().toString());
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "FinanceAdminService[REDACTED]"; }
}
