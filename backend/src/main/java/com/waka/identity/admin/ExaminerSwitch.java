package com.waka.identity.admin;

import com.waka.controls.ExaminerAccounts;
import com.waka.finance.Ledger;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Objects;
import java.util.UUID;

/**
 * Founder, 25 December 2026 (« Compte d'examen isolé »): turning an account into the one Google Play's examiner opens, and
 * back. DIRECTION only (the founder, and whoever he gave it to, K106), on an ordinary account: active, never his own nor a member of the team's, never an
 * approved driver's, nothing under way and nothing in its pockets, so that nobody's ride or money is ever shut behind it.
 * Turning it off is always possible. Each change is in the audit journal; the same request again changes nothing.
 */
public final class ExaminerSwitch {
    /**
     * {@code blockedBy}: why it cannot be turned on now (SELF, TEAM, DRIVER, NOT_ACTIVE, BUSY, MONEY), else null.
     * {@code changedAt}: the last change, or null.
     */
    public record ExaminerView(UUID accountId, boolean examiner, String blockedBy, Instant changedAt) { }
    private record Result(ExaminerView value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AccountSuspensions accounts;
    private final ExaminerAccounts examiners;

    public ExaminerSwitch(PersistentAdminService admin, AccountSuspensions accounts, ExaminerAccounts examiners) {
        this.admin = Objects.requireNonNull(admin);
        this.accounts = Objects.requireNonNull(accounts);
        this.examiners = Objects.requireNonNull(examiners);
    }

    public ExaminerView view(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) ->
                seen(accountId, context, session.serverTime().truncatedTo(ChronoUnit.MICROS)),
                code -> new Result(null, code)));
    }

    public ExaminerView change(char[] token, String client, char[] adminToken, UUID accountId, boolean on) {
        if (accountId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        ExaminerView after = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) -> {
            String actor = context.accountId().toString(), account = accountId.toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            // Nothing begins on this account while its situation is read.
            admin.jdbc().query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> 1, admin.gate(), account);
            Result before = seen(accountId, context, now);
            if (before.refusal() != null || before.value().examiner() == on) return before;
            if (on && before.value().blockedBy() != null) return new Result(null, AdminException.Code.EXAMINER_NOT_POSSIBLE);
            admin.jdbc().update("INSERT INTO examiner_account (gate_hash,account_id,active,changed_at,changed_by) VALUES (?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE active=?,changed_at=?,changed_by=?", admin.gate(), account, on, sql(now), actor, on, sql(now), actor);
            admin.auditEvent(now, on ? "EXAMINER_ACCOUNT_ON" : "EXAMINER_ACCOUNT_OFF", actor, context.scope(AdminFunction.DIRECTION),
                    "identity_account", account, "FOUNDER", context.adminSessionId().toString());
            return seen(accountId, context, now);
        }, code -> new Result(null, code)));
        examiners.changed();
        return after;
    }

    /** The team, the founder first, does not exist here for anybody but him. */
    private Result seen(UUID accountId, PersistentAdminService.AdminContext context, Instant now) {
        String actor = context.accountId().toString();
        var sheet = accounts.shown(accountId, actor, context.allows(AdminFunction.HABILITATIONS), now);
        if (sheet == null) return new Result(null, AdminException.Code.NOT_FOUND);
        String account = accountId.toString();
        var rows = admin.jdbc().query("SELECT active,changed_at FROM examiner_account WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { rs.getBoolean(1), rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC) }, admin.gate(), account);
        boolean on = !rows.isEmpty() && (boolean) rows.getFirst()[0];
        var under = sheet.engagements();
        String blocked = on ? null : account.equals(actor) ? "SELF" : sheet.team() ? "TEAM" : sheet.driver() ? "DRIVER"
                : !"active".equals(sheet.state()) ? "NOT_ACTIVE" : under.rides() + under.voyages() + under.payments() > 0 || goesOnByItself(account, now) ? "BUSY"
                : Ledger.balance(admin.jdbc(), admin.gate(), Ledger.account(account)) != 0
                        || Ledger.balance(admin.jdbc(), admin.gate(), Ledger.earnings(account)) != 0 ? "MONEY" : null;
        return new Result(new ExaminerView(accountId, on, blocked, rows.isEmpty() ? null : (Instant) rows.getFirst()[1]), null);
    }

    /** A driver being looked for, a voyage asked for or a refund awaited: the server goes on with them without the person. */
    private boolean goesOnByItself(String account, Instant now) {
        return found("SELECT COUNT(*) FROM ride_search WHERE gate_hash=? AND client_account_id=? AND state='searching' AND expires_at>?", account, sql(now))
                || found("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=? AND client_account_id=? AND state='open' AND travel_day>=?", account,
                        LocalDateTime.ofInstant(now, ZoneOffset.UTC).toLocalDate())
                || found("SELECT COUNT(*) FROM refund_request WHERE gate_hash=? AND client_account_id=? AND state='pending'", account);
    }
    private boolean found(String sql, String account, Object... more) {
        Object[] given = new Object[more.length + 2];
        given[0] = admin.gate(); given[1] = account;
        System.arraycopy(more, 0, given, 2, more.length);
        return admin.jdbc().queryForObject(sql, Integer.class, given) > 0;
    }

    private static ExaminerView unwrap(Result result) {
        if (result.refusal() != null) throw new AdminException(result.refusal());
        return result.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ExaminerSwitch[REDACTED]"; }
}
