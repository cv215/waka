package com.waka.finance;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderNotices;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
 * personnes », then « Alerte, blocage si fraude »). Every night at 03:30 in Douala the history of the money is read again
 * ({@link LedgerGuard}) and compared with the provider ({@link ProviderReconciliation}); between two nights the history is
 * read every hour. A history that was touched stops the withdrawals and is told every three hours; a difference with the
 * provider is told once and stops nothing. FINANCE reads the results and may ask for a control now; only the super
 * administrator (HABILITATIONS) reopens the withdrawals or closes a difference, with a reason, in the journal.
 */
public final class MoneyControls {
    static final LocalTime NIGHT = LocalTime.of(3, 30);
    private static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private static final Duration HISTORY_EVERY = Duration.ofHours(1), ALARM_EVERY = Duration.ofHours(3), RETRY = Duration.ofMinutes(15);
    /** Two nights without a comparison: the founder is told. */
    static final Duration LATE = Duration.ofHours(49);
    private static final String REASON = "[A-Z][A-Z0-9_]{2,47}";

    /**
     * {@code historyCheckedAt}: the last reading that found nothing. {@code alarms}: not answered yet, fifty at most.
     * {@code forgedXaf} and {@code forgedPockets}: what the lines added by hand bring, to how many accounts. {@code lastAlarm}:
     * the last one raised, given back with a decision (as text: a number written by hand may be very long). {@code comparable}
     * is false when the provider does not list its operations. {@code running}: a control somebody asked for is under way.
     */
    public record Controls(boolean withdrawalsPaused, Instant historyCheckedAt, Long historyLines, List<LedgerGuard.Alarm> alarms,
            long forgedXaf, int forgedPockets, String lastAlarm,
            boolean comparable, Instant comparedAt, Integer comparedOperations, boolean comparisonLate, List<Gap> gaps, int openGaps,
            boolean running, boolean mayDecide) { }
    public record Gap(UUID id, String kind, String itemKind, UUID itemId, String reference, Long oursXaf, Long theirsXaf, Instant occurredAt,
            Instant foundAt) { }
    /** What a round of the history did, for the server's journal; {@code check} is null when nothing was due. */
    public record History(LedgerGuard.Check check, boolean paused, boolean told) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final LedgerGuard guard;
    private final ProviderReconciliation reconciliation;
    private final FounderNotices notices;
    private final Clock clock;
    private volatile Instant historyDue = Instant.EPOCH, comparisonDue = Instant.EPOCH;
    private volatile boolean historyAsked, comparisonAsked, comparable = true;

    public MoneyControls(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, LedgerGuard guard,
            ProviderReconciliation reconciliation, FounderNotices notices, Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!Objects.requireNonNull(sessions).usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("CONTROLS_MISMATCH");
        this.gate = sessions.identityGateHash();
        this.guard = Objects.requireNonNull(guard);
        this.reconciliation = Objects.requireNonNull(reconciliation);
        this.notices = Objects.requireNonNull(notices);
        this.clock = Objects.requireNonNull(clock);
    }

    // ---- Called by the server, every 30 seconds ----

    /** Reads the history again when it is time, and tells the founder while the withdrawals are stopped. */
    public History watchHistory() {
        guard.note();
        Instant now = clock.instant(), written = guard.checkpointAt();
        boolean night = guard.watching() && (written == null || written.isBefore(lastNight(now))) && !guard.paused();
        LedgerGuard.Check check = null;
        if (historyAsked || night || guard.doubted() || !now.isBefore(historyDue)) {
            historyAsked = false;
            check = guard.check(night);
            historyDue = now.plus(HISTORY_EVERY);
        }
        boolean paused = guard.paused();
        boolean told = paused && notices.tell(FounderNotices.Kind.LEDGER_ALARM, ALARM_EVERY, "Alerte : l’historique de l’argent a été modifié",
                "Quelqu’un a modifié l’historique de l’argent d’Ouimoon sans passer par l’application.\n\n"
                + "Par sécurité, tous les retraits sont arrêtés. Les courses et les paiements continuent.\n\n"
                + "Ouvre l’administration, section « Argent », partie « Contrôles » : tu y verras ce qui a été trouvé. "
                + "Toi seul peux rouvrir les retraits.");
        return new History(check, paused, told);
    }

    /** Compares with the provider when it is time; null when nothing was due. Differences and delays are told to the founder. */
    public ProviderReconciliation.Result compareWithProvider() throws PaymentProvider.ProviderUnavailable {
        if (!comparable) return null;
        Instant now = clock.instant(), last = compared();
        ProviderReconciliation.Result result = null;
        try {
            if (comparisonAsked || (last == null || last.isBefore(lastNight(now))) && !now.isBefore(comparisonDue)) {
                comparisonDue = now.plus(RETRY);
                try { result = reconciliation.run(); }
                finally { comparisonAsked = false; }
                comparable = result != null;
            }
        } finally {
            if (comparable) tell(clock.instant());
        }
        return result;
    }

    private void tell(Instant now) {
        Instant told = notices.lastTold(FounderNotices.Kind.PROVIDER_GAPS);
        long fresh = openGaps().stream().filter(gap -> gap.foundAt.isAfter(told)).count();
        if (fresh > 0) {
            boolean one = fresh == 1;
            notices.tell(FounderNotices.Kind.PROVIDER_GAPS, Duration.ofHours(1), fresh + (one ? " écart" : " écarts") + " avec SasPay à regarder",
                    "Chaque nuit, Ouimoon compare ses comptes avec ceux de SasPay. "
                    + (one ? "1 opération ne correspond pas." : fresh + " opérations ne correspondent pas.")
                    + "\n\nRien n’a été bloqué ni changé. Ouvre l’administration, section « Argent », partie « Contrôles », pour voir "
                    + (one ? "cette opération" : "chaque opération") + " et la vérifier dans SasPay.");
        }
        if (late(now)) {
            notices.tell(FounderNotices.Kind.PROVIDER_CHECK_LATE, Duration.ofDays(1), "La comparaison avec SasPay ne se fait plus",
                    "Depuis plus de deux jours, Ouimoon n’arrive pas à comparer ses comptes avec ceux de SasPay.\n\n"
                    + "Les courses, les paiements et les retraits continuent. Il faut regarder pourquoi SasPay ne répond pas à cette demande.");
        }
    }
    private boolean late(Instant now) {
        Instant last = compared();
        if (last == null) {
            var failed = reconciliation.past("failed", true);
            last = failed == null ? null : failed.finishedAt();
        }
        return last != null && last.isBefore(now.minus(LATE));
    }
    private Instant compared() {
        var last = reconciliation.past("ok", false);
        return last == null ? null : last.finishedAt();
    }
    /** The last 03:30 in Douala, today's or yesterday's. */
    static Instant lastNight(Instant now) {
        var today = now.atZone(DOUALA).toLocalDate().atTime(NIGHT).atZone(DOUALA).toInstant();
        return now.isBefore(today) ? today.minus(Duration.ofDays(1)) : today;
    }

    // ---- For the administration ----

    public Controls controls(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE,
                (session, context) -> new Out<>(view(context.allows(AdminFunction.HABILITATIONS)), null), code -> new Out<Controls>(null, code)));
    }

    /** A control now: the server starts it within 30 seconds. Asking twice starts it once. */
    public Controls ask(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            historyAsked = true;
            if (comparable) comparisonAsked = true;
            return new Out<>(view(context.allows(AdminFunction.HABILITATIONS)), null);
        }, code -> new Out<Controls>(null, code)));
    }

    /**
     * HABILITATIONS: the withdrawals open again. {@code undo} cancels the doubtful lines by an opposite line, {@code keep}
     * leaves them as they are. Nothing is erased; the decision is written to the journal with it. {@code read} and
     * {@code alarm}: the amount of those lines and the last alarm as the person has read them (AMOUNT_CHANGED when something
     * came since: they read it again).
     */
    public Controls reopen(char[] token, String client, char[] adminToken, String lines, String read, String alarm, String reasonCode) {
        if (lines == null || !Set.of("undo", "keep").contains(lines) || whole(read) < 0 || whole(alarm) < 0
                || reasonCode == null || !reasonCode.matches(REASON)) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        var context = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS, (session, allowed) -> new Out<>(allowed, null),
                code -> new Out<PersistentAdminService.AdminContext>(null, code)));
        // Outside the transaction of the checks above: reading the whole history again takes a moment.
        switch (guard.reopen(context.accountId().toString(), "undo".equals(lines), whole(read), whole(alarm), doubtful -> audit(context,
                "WITHDRAWALS_REOPENED", "ledger", lines.toUpperCase(Locale.ROOT) + "_" + doubtful, reasonCode))) {
            case NOTHING_WAITS -> throw new AdminException(AdminException.Code.NOT_FOUND);
            case CHANGED -> throw new AdminException(AdminException.Code.AMOUNT_CHANGED);
            case DONE -> { }
        }
        notices.over(FounderNotices.Kind.LEDGER_ALARM);
        notices.tell(FounderNotices.Kind.WITHDRAWALS_REOPENED, Duration.ZERO, "Les retraits sont rouverts",
                "Les retraits d’Ouimoon viennent d’être rouverts depuis l’administration, après une alerte sur l’historique de l’argent.\n\n"
                + ("undo".equals(lines) ? "Les lignes sans sceau ont été annulées." : "Les lignes sans sceau ont été gardées telles quelles.")
                + "\n\nSi ce n’est pas toi, change tout de suite ton mot de passe et fais arrêter le serveur.");
        historyDue = Instant.EPOCH;
        return controls(token, client, adminToken);
    }

    /** The number, or -1. */
    private static long whole(String text) {
        if (text == null || !text.matches("0|[1-9][0-9]{0,18}")) return -1;
        try { return Long.parseLong(text); } catch (NumberFormatException tooLong) { return -1; }
    }

    /** HABILITATIONS: a difference was looked at; it leaves the list for good. The money itself is not touched. */
    public Controls closeGap(char[] token, String client, char[] adminToken, UUID gapId, String reasonCode) {
        if (gapId == null || reasonCode == null || !reasonCode.matches(REASON)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS, (session, context) -> {
            if (openGaps().stream().noneMatch(gap -> gap.id.equals(gapId))
                    || jdbc.update("UPDATE provider_gap SET closed_at=?,closed_by=?,close_reason=? WHERE gate_hash=? AND id=?",
                    sql(session.serverTime().truncatedTo(ChronoUnit.MICROS)), context.accountId().toString(), reasonCode, gate, gapId.toString()) != 1) {
                return new Out<Controls>(null, AdminException.Code.NOT_FOUND);
            }
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.GAP_CLOSED, gapId.toString());
            audit(context, "PROVIDER_GAP_CLOSED", "provider_gap", gapId.toString(), reasonCode);
            return new Out<>(view(true), null);
        }, code -> new Out<Controls>(null, code)));
    }

    private Controls view(boolean mayDecide) {
        var history = guard.state();
        var last = reconciliation.past("ok", false);
        var open = openGaps();
        return new Controls(history.paused(), history.lastCheckedAt(), history.linesChecked(), history.alarms(), history.forgedXaf(),
                history.forgedPockets(), String.valueOf(history.lastAlarm()), comparable, last == null ? null : last.finishedAt(), last == null ? null : last.operations(),
                comparable && late(clock.instant()), open.stream().limit(100).toList(), open.size(), historyAsked || comparisonAsked, mayDecide);
    }

    /** The differences nobody has looked at, newest first. One closed by hand in the database, not from here, is still open. */
    private List<Gap> openGaps() {
        var closed = new HashSet<UUID>();
        var gaps = jdbc.query("SELECT * FROM provider_gap WHERE gate_hash=? ORDER BY found_at DESC,occurred_at DESC", (rs, n) -> {
            String item = rs.getString("item_id");
            UUID id = UUID.fromString(rs.getString("id"));
            if (rs.getObject("closed_at") != null) closed.add(id);
            return new Gap(id, rs.getString("kind"), rs.getString("item_kind"), item == null ? null : UUID.fromString(item),
                    rs.getString("reference"), rs.getObject("ours_xaf", Long.class), rs.getObject("theirs_xaf", Long.class),
                    instant(rs.getObject("occurred_at", LocalDateTime.class)), instant(rs.getObject("found_at", LocalDateTime.class)));
        }, gate);
        var answered = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.GAP_CLOSED, closed.stream().map(UUID::toString).toList());
        return gaps.stream().filter(gap -> !closed.contains(gap.id) || !answered.contains(gap.id.toString())).toList();
    }

    private void audit(PersistentAdminService.AdminContext context, String event, String objectType, String object, String reason) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                + "VALUES (?,?,?,?,?,?,?,?,?)", sql(clock.instant().truncatedTo(ChronoUnit.MICROS)), event, context.accountId().toString(),
                AdminFunction.HABILITATIONS.name(), objectType, object, reason, "APPLIED", context.adminSessionId().toString());
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "MoneyControls[REDACTED]"; }
}
