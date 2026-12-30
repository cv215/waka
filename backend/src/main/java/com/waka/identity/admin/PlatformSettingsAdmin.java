package com.waka.identity.admin;

import com.waka.finance.RatesInForce;
import com.waka.finance.WithdrawalMinimum;
import com.waka.mobility.incident.DisputeWindow;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K49 (founder, 6 December 2026: « on va passer à 1 h minimum et 4 h maximum », « Réglable de 1 à 4 h »): the time to
 * dispute the payment of a city ride, read and changed with SETTINGS only, the founder's and whoever he gave it to (K106). Whole hours from
 * {@value DisputeWindow#MIN_HOURS} to {@value DisputeWindow#MAX_HOURS}, {@value DisputeWindow#DEFAULT_HOURS} until it is
 * changed. Each change is kept with its author and audited; the same Idempotency-Key with the same value is the same
 * change, with another value IDEMPOTENCY_KEY_REUSED. A ride keeps the deadline it got when it ended: a change applies to
 * the rides that end after it, and never moves a deadline already set.
 *
 * <p>K104 (28 December 2026, « que je peux … mettre le minimum de retrait »): the smallest withdrawal, by the same rules
 * ({@link WithdrawalMinimum}); the next withdrawals follow it at once, one already sent never changes.
 */
public final class PlatformSettingsAdmin {
    /** {@code updatedBy}: a post label (« Fondateur »...), never an address; null with {@code updatedAt} until a change. */
    public record WindowView(int hours, int minHours, int maxHours, Instant updatedAt, String updatedBy) { }
    public record ChangeOutcome(WindowView window, boolean idempotentReplay) { }
    public record MinimumView(int minimumXaf, int lowestXaf, int highestXaf, int stepXaf, Instant updatedAt, String updatedBy) { }
    private record Changed(Instant at, String by) { }
    private record Outcome<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final String provider;

    public PlatformSettingsAdmin(PersistentAdminService admin, AdminTeam team, String provider) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.provider = Objects.requireNonNull(provider);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public WindowView disputeWindow(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS,
                (session, context) -> new Outcome<>(view(), null), code -> new Outcome<WindowView>(null, code)));
    }

    /**
     * Sets the window to {@code hours}. {@code hours} null: present but not a whole number. Out of 1 to 4 (or null):
     * WINDOW_OUT_OF_RANGE, after the rights (a caller without SETTINGS always gets NOT_AUTHORIZED first).
     */
    public ChangeOutcome changeDisputeWindow(char[] token, String client, char[] adminToken, UUID key, Long hours) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean[] replay = new boolean[1];
        WindowView window = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS, (session, context) -> {
            if (hours == null || hours < DisputeWindow.MIN_HOURS || hours > DisputeWindow.MAX_HOURS) {
                return new Outcome<WindowView>(null, AdminException.Code.WINDOW_OUT_OF_RANGE);
            }
            Written written = write(session.serverTime(), context, key, DisputeWindow.SETTING, hours.intValue(), "PAYMENT_DISPUTE_WINDOW_" + hours + "H");
            replay[0] = written == Written.BEFORE;
            return written == Written.KEY_REUSED ? new Outcome<WindowView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED) : new Outcome<>(view(), null);
        }, code -> new Outcome<WindowView>(null, code)));
        return new ChangeOutcome(window, replay[0]);
    }

    public MinimumView withdrawalMinimum(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS,
                (session, context) -> new Outcome<>(minimum(), null), code -> new Outcome<MinimumView>(null, code)));
    }

    /**
     * Sets the smallest withdrawal. {@code xaf} null: present but not a whole number. Out of {@link WithdrawalMinimum#allowed}
     * (or null), or so small that the fees of the moment would eat it (K108): SETTING_OUT_OF_RANGE, after the rights.
     */
    public MinimumView changeWithdrawalMinimum(char[] token, String client, char[] adminToken, UUID key, Long xaf) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS, (session, context) -> {
            if (xaf == null || !WithdrawalMinimum.allowed(xaf) || xaf < lowest()) return new Outcome<MinimumView>(null, AdminException.Code.SETTING_OUT_OF_RANGE);
            Written written = write(session.serverTime(), context, key, WithdrawalMinimum.SETTING, xaf.intValue(), "WITHDRAWAL_MINIMUM_" + xaf + "_XAF");
            return written == Written.KEY_REUSED ? new Outcome<MinimumView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED) : new Outcome<>(minimum(), null);
        }, code -> new Outcome<MinimumView>(null, code)));
    }

    private enum Written { NOW, BEFORE, KEY_REUSED }

    /** Writes one change, its author and its audit line, once per key. */
    private Written write(Instant at, PersistentAdminService.AdminContext context, UUID key, String setting, int value, String reason) {
        String actor = context.accountId().toString();
        String request = admin.crypto().requestHash("waka-platform-setting-v1", gate, actor, key.toString());
        String payload = admin.crypto().requestHash("waka-platform-setting-payload-v1", gate, actor, setting, Integer.toString(value));
        List<String> previous = jdbc.query("SELECT payload_mac FROM platform_setting_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                (rs, n) -> rs.getString(1), gate, request);
        if (!previous.isEmpty()) {
            return AdminCrypto.equal(previous.getFirst(), payload) ? Written.BEFORE : Written.KEY_REUSED;
        }
        Instant now = at.truncatedTo(ChronoUnit.MICROS);
        jdbc.update("INSERT INTO platform_setting (gate_hash,name,int_value,updated_at,updated_by) VALUES (?,?,?,?,?) "
                + "ON DUPLICATE KEY UPDATE int_value=?,updated_at=?,updated_by=?", gate, setting, value, sql(now), actor, value, sql(now), actor);
        jdbc.update("INSERT INTO platform_setting_change (gate_hash,id,name,int_value,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), setting, value, sql(now), actor, request, payload);
        admin.auditEvent(now, "PLATFORM_SETTING_CHANGED", actor, context.scope(AdminFunction.SETTINGS), "platform_setting", setting, reason,
                context.adminSessionId().toString());
        return Written.NOW;
    }

    private WindowView view() {
        Changed last = changed(DisputeWindow.SETTING);
        return new WindowView(DisputeWindow.hours(jdbc, gate), DisputeWindow.MIN_HOURS, DisputeWindow.MAX_HOURS, last.at, last.by);
    }

    private MinimumView minimum() {
        Changed last = changed(WithdrawalMinimum.SETTING);
        return new MinimumView(WithdrawalMinimum.xaf(jdbc, gate), lowest(), WithdrawalMinimum.HIGHEST_XAF,
                WithdrawalMinimum.STEP_XAF, last.at, last.by);
    }

    /** K108: the smallest one that still brings something with the provider's rates of the moment. */
    private int lowest() { return RatesInForce.of(jdbc, gate, provider).leastWithdrawalXaf(); }

    /** When and by which post the setting was changed last; both null until a change. */
    private Changed changed(String setting) {
        var rows = jdbc.query("SELECT updated_at,updated_by FROM platform_setting WHERE gate_hash=? AND name=?",
                (rs, n) -> new Changed(rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(2)), gate, setting);
        if (rows.isEmpty()) return new Changed(null, null);
        String by = rows.getFirst().by;
        return new Changed(rows.getFirst().at, team.postLabels(List.of(by)).getOrDefault(by, "Ancien membre"));
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal());
        return outcome.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "PlatformSettingsAdmin[REDACTED]"; }
}
