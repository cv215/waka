package com.waka.identity.admin;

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
 * dispute the payment of a city ride, read and changed by the super administrator (HABILITATIONS) only. Whole hours from
 * {@value DisputeWindow#MIN_HOURS} to {@value DisputeWindow#MAX_HOURS}, {@value DisputeWindow#DEFAULT_HOURS} until it is
 * changed. Each change is kept with its author and audited; the same Idempotency-Key with the same value is the same
 * change, with another value IDEMPOTENCY_KEY_REUSED. A ride keeps the deadline it got when it ended: a change applies to
 * the rides that end after it, and never moves a deadline already set.
 */
public final class PlatformSettingsAdmin {
    /** {@code updatedBy}: a post label (« Fondateur »...), never an address; null with {@code updatedAt} until a change. */
    public record WindowView(int hours, int minHours, int maxHours, Instant updatedAt, String updatedBy) { }
    public record ChangeOutcome(WindowView window, boolean idempotentReplay) { }
    private record Outcome<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final String gate;

    public PlatformSettingsAdmin(PersistentAdminService admin, AdminTeam team) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public WindowView disputeWindow(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS,
                (session, context) -> new Outcome<>(view(), null), code -> new Outcome<WindowView>(null, code)));
    }

    /**
     * Sets the window to {@code hours}. {@code hours} null: present but not a whole number. Out of 1 to 4 (or null):
     * WINDOW_OUT_OF_RANGE, after the rights (a caller without HABILITATIONS always gets NOT_AUTHORIZED first).
     */
    public ChangeOutcome changeDisputeWindow(char[] token, String client, char[] adminToken, UUID key, Long hours) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean[] replay = new boolean[1];
        WindowView window = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS, (session, context) -> {
            if (hours == null || hours < DisputeWindow.MIN_HOURS || hours > DisputeWindow.MAX_HOURS) {
                return new Outcome<WindowView>(null, AdminException.Code.WINDOW_OUT_OF_RANGE);
            }
            int value = hours.intValue();
            String actor = context.accountId().toString();
            String request = admin.crypto().requestHash("waka-platform-setting-v1", gate, actor, key.toString());
            String payload = admin.crypto().requestHash("waka-platform-setting-payload-v1", gate, actor, DisputeWindow.SETTING, Integer.toString(value));
            List<String> previous = jdbc.query("SELECT payload_mac FROM platform_setting_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                if (!AdminCrypto.equal(previous.getFirst(), payload)) return new Outcome<WindowView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                replay[0] = true;
                return new Outcome<>(view(), null);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            jdbc.update("INSERT INTO platform_setting (gate_hash,name,int_value,updated_at,updated_by) VALUES (?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE int_value=?,updated_at=?,updated_by=?", gate, DisputeWindow.SETTING, value, sql(now), actor,
                    value, sql(now), actor);
            jdbc.update("INSERT INTO platform_setting_change (gate_hash,id,name,int_value,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?,?)",
                    gate, UUID.randomUUID().toString(), DisputeWindow.SETTING, value, sql(now), actor, request, payload);
            admin.auditEvent(now, "PLATFORM_SETTING_CHANGED", actor, AdminFunction.HABILITATIONS.name(), "platform_setting", DisputeWindow.SETTING,
                    "PAYMENT_DISPUTE_WINDOW_" + value + "H", context.adminSessionId().toString());
            return new Outcome<>(view(), null);
        }, code -> new Outcome<WindowView>(null, code)));
        return new ChangeOutcome(window, replay[0]);
    }

    private WindowView view() {
        var rows = jdbc.query("SELECT updated_at,updated_by FROM platform_setting WHERE gate_hash=? AND name=?",
                (rs, n) -> new Object[] { rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(2) }, gate, DisputeWindow.SETTING);
        int hours = DisputeWindow.hours(jdbc, gate);
        if (rows.isEmpty()) return new WindowView(hours, DisputeWindow.MIN_HOURS, DisputeWindow.MAX_HOURS, null, null);
        String by = (String) rows.getFirst()[1];
        return new WindowView(hours, DisputeWindow.MIN_HOURS, DisputeWindow.MAX_HOURS, (Instant) rows.getFirst()[0],
                team.postLabels(List.of(by)).getOrDefault(by, "Ancien membre"));
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal());
        return outcome.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "PlatformSettingsAdmin[REDACTED]"; }
}
