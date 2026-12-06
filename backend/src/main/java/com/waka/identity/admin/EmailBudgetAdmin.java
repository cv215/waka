package com.waka.identity.admin;

import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
import com.waka.identity.session.RateWindows;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executor;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K48 (founder, 6 December 2026): « Garder 1 000 par jour, permettre depuis l'admin de le passer au-dessus en cas de
 * besoin », « 10 000 par jour au plus, et une alerte remonte à moi pour me dire qui l'a fait monter et à combien »,
 * « Durée choisie à chaque fois ».
 * <ul>
 *   <li>EMAIL_BUDGET reads the budget, raises it from 1 001 to 10 000 a day for 24 hours, 7 days or 30 days (the hour is
 *   the day divided by 5, rounded down), and ends a raise early. A new raise replaces the current one. Each raise is kept
 *   in the database, so it survives a restart ({@link #restore()}), and audited.</li>
 *   <li>The founder (every holder of HABILITATIONS) is told by e-mail of each raise, early end and end at its time, with
 *   the member's post and address, and when 80 % of the hourly or daily limit is used, then when the ordinary e-mails are
 *   refused (review 5, M3: 90 %, the rest being the deletion codes' reserve): at most one alert of each kind per hour for
 *   the hourly limit and per day for the daily limit.</li>
 *   <li>Review 5 (L1): those e-mails are never counted in the budget nor stopped by it, and have two reserves of their own,
 *   {@value #NOTICES_PER_DAY} a day for the notices of a raise, an early end or an end at its time, and
 *   {@value #ALERTS_PER_DAY} a day for the threshold alerts, so that a busy day never silences a raise. A member makes at
 *   most {@value #RAISES_PER_MEMBER_DAY} raises in 24 hours, and a raise whose notice cannot be reserved is refused
 *   (429 with the wait): a raise never passes without the founder being told. Ending a raise is never refused.</li>
 *   <li>Review 5 (M2): a raise past its end is closed within the minute ({@link #closeExpired()}, also at start-up and
 *   when a request finds it) and the founder told; the budget then starts afresh from its default.</li>
 *   <li>A raise stays when the function is later withdrawn from the member who made it: it ends at its time, or when the
 *   founder (or another holder) ends it. Withdrawing the function stops new raises, not the one in force.</li>
 * </ul>
 * The e-mails leave after the transaction, on {@code alerts} (a background thread in production): a slow e-mail service
 * never holds the administration's lock, and an alert never delays or stops an ordinary e-mail.
 */
public final class EmailBudgetAdmin {
    /** Review 7 (M3): {@code MAX_PER_DAY} is also the budget's ceiling of ordinary e-mails in any 24 hours. */
    public static final int MIN_RAISED_PER_DAY = 1_001, MAX_PER_DAY = EmailBudget.MAX_PER_DAY, HOURS_IN_DAY_SHARE = 5;
    /** The founder's threshold alerts of a day, apart from the budget. */
    public static final int ALERTS_PER_DAY = 20;
    /** Review 5 (L1): the notices of a raise, an early end or an end at its time, a day, apart from the alerts. */
    public static final int NOTICES_PER_DAY = 20;
    /** Review 5 (L1): the raises one member makes in 24 hours. */
    public static final int RAISES_PER_MEMBER_DAY = 5;
    private static final Duration DAY = Duration.ofDays(1);
    private static final String FOUNDER = "founder";
    private static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private static final DateTimeFormatter UNTIL = DateTimeFormatter.ofPattern("dd/MM/yyyy 'à' HH:mm");
    private static final String WHERE = "\n\nPour le changer : administration Ouimoon, section « Budget d'e-mails ».";

    /** The three durations the founder allows, by their code in the API. */
    public enum Length {
        H24("24h", Duration.ofHours(24), "24 heures"), D7("7d", Duration.ofDays(7), "7 jours"), D30("30d", Duration.ofDays(30), "30 jours");
        private final String code, words;
        private final Duration length;
        Length(String code, Duration length, String words) { this.code = code; this.length = length; this.words = words; }
        public String code() { return code; }
        public static Length parse(String code) {
            for (Length value : values()) if (value.code.equals(code)) return value;
            return null;
        }
    }

    /** {@code by} is a post label (« Fondateur », « Suppléant », « Marketing (responsable) »...), never an address. */
    public record RaiseView(int perHour, int perDay, String duration, Instant until, String by, Instant at) { }
    /**
     * Review 8 (L-3): {@code ordinaryLeft24h} is what the hard 24-hour count still allows of ordinary e-mails under
     * {@code maxPerDay}, never below 0. At 0 a raise changes nothing: the screen says so instead of « raise the budget ».
     */
    public record BudgetView(int defaultPerHour, int defaultPerDay, int perHour, int perDay, int maxPerDay, int usedHour,
            int usedDay, String alert, RaiseView raise, int ordinaryLeft24h) { }
    public record RaiseOutcome(BudgetView budget, boolean idempotentReplay) { }

    private record RaiseRow(String id, int perDay, int perHour, Length length, Instant at, Instant until, String by) { }
    private record Outcome<T>(T value, AdminException.Code refusal, long retryAfter) {
        Outcome(T value, AdminException.Code refusal) { this(value, refusal, 0); }
    }
    private enum Kind { RAISED, ENDED_EARLY, EXPIRED }
    /**
     * What the founder is told after the transaction: the raise concerned, the member who made it (who ended it, for an
     * early end), and the notices' slots already reserved for it (a raise only).
     */
    private record Notice(Kind kind, String member, String label, RaiseRow raise, List<RateWindows.Taken> reserved) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final EmailBudget budget;
    private final EmailAccounts emails;
    private final Executor alerts;
    private final Clock clock;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final RateWindows alertReserve, noticeReserve;
    /** When each kind of threshold alert may next be tried, so that a busy hour does not ask the database each time. */
    private final Map<String, Long> nextTry = new ConcurrentHashMap<>();

    /** @param alerts runs the founder's e-mails after the request; never the caller's transaction */
    public EmailBudgetAdmin(PersistentAdminService admin, AdminTeam team, EmailBudget budget, EmailAccounts emails, Executor alerts,
            Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.budget = Objects.requireNonNull(budget);
        this.emails = Objects.requireNonNull(emails);
        this.alerts = Objects.requireNonNull(alerts);
        this.clock = Objects.requireNonNull(clock);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.alertReserve = new RateWindows(clock::millis, new RateWindows.Window(ALERTS_PER_DAY, DAY));
        this.noticeReserve = new RateWindows(clock::millis, new RateWindows.Window(NOTICES_PER_DAY, DAY));
        budget.watch(this::observe);
    }

    /** Puts the raise kept in the database back in force when the server starts, or closes it if its time is over. */
    public void restore() { closeExpired(); }

    public BudgetView view(char[] token, String client, char[] adminToken) {
        RaiseRow row = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.EMAIL_BUDGET,
                (session, context) -> new Outcome<>(current(), null), code -> new Outcome<RaiseRow>(null, code)));
        Instant now = clock.instant();
        if (row != null && !now.isBefore(row.until())) closeExpired();
        else sync();
        return view(row, now);
    }

    /**
     * Raises the budget to {@code perDay} for {@code duration}; the same key with the same request gives the budget again
     * ({@code idempotentReplay}), with another request IDEMPOTENCY_KEY_REUSED. {@code perDay} null: not a whole number.
     */
    public RaiseOutcome raise(char[] token, String client, char[] adminToken, UUID key, Long perDay, String duration) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        Length length = Length.parse(duration);
        if (length == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        Notice[] notices = new Notice[2];
        boolean[] replay = new boolean[1];
        List<RateWindows.Taken> reserved = new ArrayList<>();
        RaiseRow made;
        boolean committed = false;
        try {
            made = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.EMAIL_BUDGET, (session, context) -> {
                // Review 5: the range is checked after the rights, so that a caller without the function always gets 403.
                if (perDay == null || perDay < MIN_RAISED_PER_DAY || perDay > MAX_PER_DAY) {
                    return new Outcome<RaiseRow>(null, AdminException.Code.BUDGET_OUT_OF_RANGE);
                }
                int day = perDay.intValue(), hour = day / HOURS_IN_DAY_SHARE;
                String actor = context.accountId().toString();
                String request = admin.crypto().requestHash("waka-email-budget-raise-v1", gate, actor, key.toString());
                String payload = admin.crypto().requestHash("waka-email-budget-payload-v1", gate, actor, Integer.toString(day), length.code());
                List<String> previous = jdbc.query("SELECT payload_mac FROM email_budget_raise WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                        (rs, n) -> rs.getString(1), gate, request);
                Instant now = session.serverTime();
                if (!previous.isEmpty()) {
                    if (!AdminCrypto.equal(previous.getFirst(), payload)) return new Outcome<RaiseRow>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                    replay[0] = true;
                    return new Outcome<RaiseRow>(null, null);
                }
                // Review 5 (L1): five raises by one member in 24 hours, counted in the database (a restart forgets none).
                List<Instant> recent = jdbc.query("SELECT raised_at FROM email_budget_raise WHERE gate_hash=? AND raised_by=? AND raised_at>? "
                        + "ORDER BY raised_at DESC LIMIT " + RAISES_PER_MEMBER_DAY,
                        (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(DAY)));
                if (recent.size() >= RAISES_PER_MEMBER_DAY) {
                    return new Outcome<RaiseRow>(null, AdminException.Code.RATE_LIMITED, seconds(Duration.between(now, recent.getLast().plus(DAY))));
                }
                // Review 5 (L1): the founder's notice is reserved before anything is written: no raise passes untold.
                long wait = reserveNotice(reserved);
                if (wait > 0) return new Outcome<RaiseRow>(null, AdminException.Code.RATE_LIMITED, wait);
                RaiseRow current = current();
                if (current != null && !now.isBefore(current.until())) {
                    notices[0] = expired(current, now);
                } else {
                    jdbc.update("UPDATE email_budget_raise SET current_marker=NULL,ended_at=?,ended_by=?,end_reason='REPLACED' "
                            + "WHERE gate_hash=? AND current_marker=1", sql(now), actor, gate);
                }
                Instant until = now.plus(length.length);
                String id = UUID.randomUUID().toString();
                jdbc.update("INSERT INTO email_budget_raise (gate_hash,id,per_day,per_hour,duration_code,raised_at,until_at,raised_by,request_mac,payload_mac,current_marker) "
                        + "VALUES (?,?,?,?,?,?,?,?,?,?,1)", gate, id, day, hour, length.code(), sql(now), sql(until), actor, request, payload);
                admin.auditEvent(now, "EMAIL_BUDGET_RAISED", actor, AdminFunction.EMAIL_BUDGET.name(), "email_budget_raise", id,
                        "PER_DAY_" + day + "_" + length.code().toUpperCase(java.util.Locale.ROOT), context.adminSessionId().toString());
                RaiseRow row = new RaiseRow(id, day, hour, length, now, until, actor);
                notices[1] = new Notice(Kind.RAISED, actor, label(actor), row, List.copyOf(reserved));
                return new Outcome<>(row, null);
            }, code -> new Outcome<RaiseRow>(null, code)));
            committed = true;
        } finally {
            if (!committed) release(reserved);
        }
        sync();
        tell(notices[0]);
        tell(notices[1]);
        return new RaiseOutcome(view(replay[0] ? current() : made, clock.instant()), replay[0]);
    }

    /** Back to the default budget now; nothing happens (and nothing is written) when no raise is in force. Never refused. */
    public void end(char[] token, String client, char[] adminToken) {
        Notice[] notice = new Notice[1];
        unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.EMAIL_BUDGET, (session, context) -> {
            Instant now = session.serverTime();
            RaiseRow current = current();
            if (current == null) return new Outcome<>(Boolean.FALSE, null);
            // Already past its end: closed as such, and the founder told it reached its time.
            if (!now.isBefore(current.until())) {
                notice[0] = expired(current, now);
                return new Outcome<>(Boolean.FALSE, null);
            }
            String actor = context.accountId().toString();
            jdbc.update("UPDATE email_budget_raise SET current_marker=NULL,ended_at=?,ended_by=?,end_reason='ENDED_EARLY' WHERE gate_hash=? AND id=? AND current_marker=1",
                    sql(now), actor, gate, current.id());
            admin.auditEvent(now, "EMAIL_BUDGET_ENDED", actor, AdminFunction.EMAIL_BUDGET.name(), "email_budget_raise", current.id(),
                    "ENDED_EARLY", context.adminSessionId().toString());
            notice[0] = new Notice(Kind.ENDED_EARLY, actor, label(actor), current, List.of());
            return new Outcome<>(Boolean.TRUE, null);
        }, code -> new Outcome<Boolean>(null, code)));
        sync();
        tell(notice[0]);
    }

    /**
     * Review 5 (M2): closes the raise in force once its time is over (EXPIRED, ended at its time, by nobody), tells the
     * founder, and puts the default budget back, its windows afresh. Called every minute, at start-up, and when a request
     * finds a raise past its end; doing it twice closes nothing more.
     */
    public void closeExpired() {
        Notice[] notice = new Notice[1];
        admin.inNewTransaction(() -> {
            RaiseRow row = current();
            Instant now = clock.instant();
            if (row != null && !now.isBefore(row.until())) notice[0] = expired(row, now);
            return null;
        });
        sync();
        tell(notice[0]);
    }

    // ---- Internals ----

    /** The current raise, even past its end (then read as none), inside the caller's transaction or alone. */
    private RaiseRow current() {
        var rows = jdbc.query("SELECT id,per_day,per_hour,duration_code,raised_at,until_at,raised_by FROM email_budget_raise WHERE gate_hash=? AND current_marker=1",
                (rs, n) -> new RaiseRow(rs.getString(1), rs.getInt(2), rs.getInt(3), Length.parse(rs.getString(4)),
                        instant(rs.getObject(5, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class)), rs.getString(7)), gate);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Inside a transaction under the gate's lock: a raise past its end closed once, with the founder's notice (null if already closed). */
    private Notice expired(RaiseRow row, Instant now) {
        int closed = jdbc.update("UPDATE email_budget_raise SET current_marker=NULL,ended_at=until_at,ended_by=NULL,end_reason='EXPIRED' "
                + "WHERE gate_hash=? AND id=? AND current_marker=1", gate, row.id());
        if (closed != 1) return null;
        admin.auditEvent(now, "EMAIL_BUDGET_EXPIRED", null, AdminFunction.EMAIL_BUDGET.name(), "email_budget_raise", row.id(), "EXPIRED", null);
        return new Notice(Kind.EXPIRED, row.by(), label(row.by()), row, List.of());
    }

    private BudgetView view(RaiseRow row, Instant now) {
        boolean active = row != null && now.isBefore(row.until());
        int perHour = active ? row.perHour() : budget.defaultPerHour(), perDay = active ? row.perDay() : budget.defaultPerDay();
        EmailBudget.Usage usage = budget.usage();
        // Review 5 (M3): "reached" as soon as the ordinary e-mails are refused (90 %), "near" from 80 % of the whole limit.
        String alert = usage.reached() ? "reached" : usage.near() ? "near" : null;
        RaiseView raise = active ? new RaiseView(row.perHour(), row.perDay(), row.length().code(), row.until(), label(row.by()), row.at()) : null;
        return new BudgetView(budget.defaultPerHour(), budget.defaultPerDay(), perHour, perDay, MAX_PER_DAY, usage.usedHour(),
                usage.usedDay(), alert, raise, Math.max(0, usage.ordinaryLeft24h()));
    }

    private String label(String account) { return team.postLabels(List.of(account)).getOrDefault(account, "Ancien membre"); }

    /**
     * The memory follows the database after every change: read after the commit, under this object's lock, so that the
     * last change committed is the one in force, whatever the order in which the requests end.
     */
    private synchronized void sync() {
        RaiseRow row = current();
        Instant now = clock.instant();
        if (row != null && now.isBefore(row.until())) budget.raise(row.perHour(), row.perDay(), row.until().toEpochMilli());
        else budget.reset();
    }

    /** After the commit; a full queue never loses a notice: it leaves on the caller's thread instead. */
    private void tell(Notice notice) {
        if (notice == null) return;
        try { alerts.execute(() -> tellNow(notice)); }
        catch (RuntimeException refused) {
            try { tellNow(notice); } catch (RuntimeException lost) { /* the change stands; its slots stay counted */ }
        }
    }

    private void tellNow(Notice notice) {
        RaiseRow raise = notice.raise();
        String address = emails.addressOf(UUID.fromString(notice.member()));
        String who = notice.label() + " (" + (address == null ? "adresse inconnue" : address) + ")";
        String asked = francs(raise.perDay()) + " par jour (" + francs(raise.perHour()) + " par heure) pour " + raise.length().words
                + ", jusqu'au " + UNTIL.format(raise.until().atZone(DOUALA)) + " (heure de Douala)";
        String subject, text;
        if (notice.kind() == Kind.EXPIRED) {
            subject = "Budget d'e-mails revenu à la normale";
            text = "Le budget d'e-mails est revenu à la normale : la hausse à " + francs(raise.perDay()) + " par jour faite par " + who
                    + " est arrivée à son terme.";
        } else if (notice.kind() == Kind.ENDED_EARLY) {
            subject = "Budget d'e-mails remis à la normale";
            text = who + " a remis le budget d'e-mails à la normale : " + francs(budget.defaultPerDay()) + " par jour ("
                    + francs(budget.defaultPerHour()) + " par heure). La hausse arrêtée était de " + asked + ".";
        } else {
            subject = "Budget d'e-mails monté à " + francs(raise.perDay()) + " par jour";
            text = who + " a monté le budget d'e-mails à " + asked + ".";
        }
        boolean sent = send(subject, text + WHERE, noticeReserve, notice.reserved());
        admin.auditEvent(clock.instant(), sent ? "EMAIL_BUDGET_FOUNDER_TOLD" : "EMAIL_BUDGET_FOUNDER_NOT_TOLD",
                notice.kind() == Kind.EXPIRED ? null : notice.member(), AdminFunction.EMAIL_BUDGET.name(), "email_budget_raise", raise.id(),
                notice.kind().name(), null);
    }

    /** Called by the budget for each e-mail counted from 80 % of a limit, or once the ordinary ones are refused: hands the work over at once. */
    private void observe(EmailBudget.Usage usage) {
        threshold("HOUR", usage.reachedHour(), usage.nearHour(), Duration.ofHours(1), usage);
        threshold("DAY", usage.reachedDay(), usage.nearDay(), DAY, usage);
    }

    private void threshold(String scope, boolean reached, boolean near, Duration window, EmailBudget.Usage usage) {
        String level = reached ? "REACHED" : near ? "NEAR" : null;
        if (level == null) return;
        String kind = scope + "_" + level;
        long now = clock.millis();
        Long next = nextTry.get(kind);
        if (next != null && now < next) return;
        nextTry.put(kind, now + window.toMillis());
        try { alerts.execute(() -> alertNow(scope, level, window, usage)); }
        catch (RuntimeException refused) { nextTry.remove(kind); }
    }

    /** At most one alert of a kind per window, also across a restart: the last one sent is kept in the database. */
    private void alertNow(String scope, String level, Duration window, EmailBudget.Usage usage) {
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS);
        jdbc.update("INSERT IGNORE INTO email_budget_alert (gate_hash,scope,threshold,last_sent_at) VALUES (?,?,?,'2000-01-01 00:00:00')",
                gate, scope, level);
        int claimed = jdbc.update("UPDATE email_budget_alert SET last_sent_at=? WHERE gate_hash=? AND scope=? AND threshold=? AND last_sent_at<=?",
                sql(now), gate, scope, level, sql(now.minus(window)));
        if (claimed != 1) {
            var last = jdbc.query("SELECT last_sent_at FROM email_budget_alert WHERE gate_hash=? AND scope=? AND threshold=?",
                    (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, scope, level);
            if (!last.isEmpty()) nextTry.put(scope + "_" + level, last.getFirst().plus(window).toEpochMilli());
            return;
        }
        boolean hour = "HOUR".equals(scope), reached = "REACHED".equals(level);
        int used = hour ? usage.usedHour() : usage.usedDay(), limit = hour ? usage.perHour() : usage.perDay();
        int ordinary = hour ? usage.ordinaryPerHour() : usage.ordinaryPerDay();
        String sentence = (hour ? "Dans la dernière heure" : "Dans les dernières 24 heures") + ", Ouimoon a envoyé " + francs(used)
                + " e-mails sur " + francs(limit) + " permis.";
        // Review 5 (M3): "reached" tells that the sign-in and sign-up codes are refused now, and for which window.
        String subject = "Budget d'e-mails : " + (reached ? "limite atteinte" : "80 % atteint");
        // Review 7 (M3): the ceiling of the ordinary e-mails in any 24 hours, which no end of a raise empties.
        String ceiling = !hour && reached && usage.ceilingReached() ? " Le plafond de " + francs(MAX_PER_DAY)
                + " e-mails ordinaires sur 24 heures est atteint : il reste en place même après la fin d'une hausse." : "";
        String text = (reached ? "Limite atteinte : les codes de connexion et d'inscription sont refusés.\n\n" + sentence + " Les "
                + francs(limit - ordinary) + " derniers sont gardés pour les codes de suppression de compte." + ceiling : sentence)
                + "\n\nEn ce moment : " + francs(usage.usedHour()) + " sur " + francs(usage.perHour()) + " dans l'heure, "
                + francs(usage.usedDay()) + " sur " + francs(usage.perDay()) + " dans la journée."
                + "\n\nPour monter le budget : administration Ouimoon, section « Budget d'e-mails » (jusqu'à "
                + francs(MAX_PER_DAY) + " par jour, pour 24 heures, 7 jours ou 30 jours).";
        boolean sent = send(subject, text, alertReserve, List.of());
        admin.auditEvent(now, sent ? "EMAIL_BUDGET_ALERT_SENT" : "EMAIL_BUDGET_ALERT_NOT_SENT", null, AdminFunction.EMAIL_BUDGET.name(),
                "email_budget", scope, level, null);
    }

    /** The accounts that hold HABILITATIONS: the founder's addresses. */
    private List<String> founders() {
        return jdbc.query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' AND revoked_at IS NULL ORDER BY account_id",
                (rs, n) -> rs.getString(1), gate);
    }

    /** Review 5 (L1): one slot of the notices' reserve per super administrator; when one is missing, none and the wait. */
    private long reserveNotice(List<RateWindows.Taken> reserved) {
        for (int i = founders().size(); i > 0; i--) {
            RateWindows.Taken slot = noticeReserve.take(FOUNDER);
            if (!slot.counted()) {
                release(reserved);
                reserved.clear();
                return slot.waitSeconds();
            }
            reserved.add(slot);
        }
        return 0;
    }

    private void release(List<RateWindows.Taken> reserved) {
        for (RateWindows.Taken slot : reserved) noticeReserve.release(slot);
    }

    /**
     * To each super administrator's verified address, one slot of {@code reserve} each (those {@code reserved} first);
     * never through the budget. A slot whose e-mail did not leave is given back.
     */
    private boolean send(String subject, String text, RateWindows reserve, List<RateWindows.Taken> reserved) {
        Iterator<RateWindows.Taken> held = reserved.iterator();
        boolean sent = false;
        try {
            for (String account : founders()) {
                RateWindows.Taken slot = held.hasNext() ? held.next() : reserve.take(FOUNDER);
                if (!slot.counted()) break;
                if (emails.sendReminder(UUID.fromString(account), subject, text, Map.of())) sent = true;
                else reserve.release(slot);
            }
        } finally {
            while (held.hasNext()) reserve.release(held.next());
        }
        return sent;
    }

    static String francs(long amount) {
        String digits = Long.toString(amount);
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (digits.length() - i) % 3 == 0) out.append(' ');
            out.append(digits.charAt(i));
        }
        return out.toString();
    }

    private static long seconds(Duration wait) { return Math.max(1, (wait.toMillis() + 999) / 1000); }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal(), outcome.retryAfter());
        return outcome.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "EmailBudgetAdmin[REDACTED]"; }
}
