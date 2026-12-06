package com.waka.identity.admin;

import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.RateWindows;
import com.waka.mobility.incident.DisputeWindow;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 6 December 2026 (« Alertes, puis toi »): a payment dispute is decided within 24 hours of its creation. While
 * some wait longer, each super administrator (HABILITATIONS) receives at most one summary an hour, also across a restart
 * and with several servers: « N contestations de paiement attendent une décision depuis plus de 24 h ». A count only:
 * no name, amount, place or reference. A dispute waits for a decision while it is open or contested, or while the refund
 * it asked waits for FINANCE. Its own reserve of {@value #PER_DAY} e-mails a day, outside the service's e-mail budget;
 * each summary is audited, sent or not. Review 7, L4: the hour is spent only when a summary left; one that could not be
 * sent gives the hour back, so the next check (every 5 minutes) tries again.
 */
public final class PaymentDisputeWatch {
    /** One an hour for two super administrators. */
    public static final int PER_DAY = 48;
    static final Duration EVERY = Duration.ofHours(1);
    static final String KIND = "PAYMENT_DISPUTES_OVERDUE";
    private static final String FOUNDER = "founder";

    /** What a check found and whether the summary left. */
    public record Check(int overdue, boolean sent) { }

    private final PersistentAdminService admin;
    private final EmailAccounts emails;
    private final Clock clock;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final RateWindows reserve;

    public PaymentDisputeWatch(PersistentAdminService admin, EmailAccounts emails, Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.emails = Objects.requireNonNull(emails);
        this.clock = Objects.requireNonNull(clock);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.reserve = new RateWindows(clock::millis, new RateWindows.Window(PER_DAY, Duration.ofDays(1)));
    }

    /** The payment disputes created at least 24 hours ago that still wait for a decision. */
    public int overdue() { return overdue(clock.instant()); }

    private int overdue(Instant now) {
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM incident i WHERE i.gate_hash=? AND i.category='payment' AND i.created_at<=? "
                + "AND (i.state IN ('open','contested') OR EXISTS (SELECT 1 FROM refund_request r WHERE r.gate_hash=i.gate_hash "
                + "AND r.incident_id=i.id AND r.state='pending'))", Integer.class, gate, sql(now.minus(DisputeWindow.DECISION)));
        return count == null ? 0 : count;
    }

    /** Sends the summary when some disputes are overdue and the last one left an hour ago or more. */
    public Check check() {
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS);
        int overdue = overdue(now);
        if (overdue == 0) return new Check(0, false);
        // The last summary is claimed in the database: one an hour, whatever the servers and restarts.
        jdbc.update("INSERT IGNORE INTO founder_notice (gate_hash,kind,last_sent_at) VALUES (?,?,'2000-01-01 00:00:00')", gate, KIND);
        LocalDateTime previous = jdbc.queryForObject("SELECT last_sent_at FROM founder_notice WHERE gate_hash=? AND kind=?",
                LocalDateTime.class, gate, KIND);
        if (previous == null || previous.isAfter(sql(now.minus(EVERY)))) return new Check(overdue, false);
        int claimed = jdbc.update("UPDATE founder_notice SET last_sent_at=? WHERE gate_hash=? AND kind=? AND last_sent_at=?",
                sql(now), gate, KIND, previous);
        if (claimed != 1) return new Check(overdue, false);
        String text = (overdue == 1 ? "1 contestation de paiement attend une décision depuis plus de 24 h."
                : overdue + " contestations de paiement attendent une décision depuis plus de 24 h.")
                + "\n\nPour les traiter : administration Ouimoon, sections « Assistance » et « Finance ».";
        boolean sent = send("Contestations de paiement en attente", text);
        // Review 7, L4: nothing left, so the claim is given back (only if it is still this one).
        if (!sent) {
            jdbc.update("UPDATE founder_notice SET last_sent_at=? WHERE gate_hash=? AND kind=? AND last_sent_at=?", previous, gate, KIND, sql(now));
        }
        admin.auditEvent(now, sent ? "PAYMENT_DISPUTES_OVERDUE_TOLD" : "PAYMENT_DISPUTES_OVERDUE_NOT_TOLD", null,
                AdminFunction.HABILITATIONS.name(), "payment_dispute", KIND, "OVERDUE_" + overdue, null);
        return new Check(overdue, sent);
    }

    /** To each super administrator's verified address, one slot of the reserve each; never through the budget. */
    private boolean send(String subject, String text) {
        boolean sent = false;
        for (String account : jdbc.query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' "
                + "AND revoked_at IS NULL ORDER BY account_id", (rs, n) -> rs.getString(1), gate)) {
            RateWindows.Taken slot = reserve.take(FOUNDER);
            if (!slot.counted()) break;
            if (emails.sendReminder(UUID.fromString(account), subject, text, Map.of())) sent = true;
            else reserve.release(slot);
        }
        return sent;
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "PaymentDisputeWatch[REDACTED]"; }
}
