package com.waka.identity.admin;

import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.RateWindows;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.dao.EmptyResultDataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026 (« Alerte, blocage si fraude »): an e-mail to each super administrator (HABILITATIONS), at
 * most one of each kind per period, whatever the servers and restarts (claimed in the database, as
 * {@link PaymentDisputeWatch} does). One that could not leave gives its turn back. Counts and plain words only: no name,
 * number or reference. Its own reserve of {@value #PER_DAY} e-mails a day, outside the service's budget.
 */
public final class FounderNotices {
    public enum Kind { LEDGER_ALARM, PROVIDER_GAPS, PROVIDER_CHECK_LATE }
    static final int PER_DAY = 40;
    private static final String FOUNDER = "founder";
    private static final LocalDateTime NEVER = LocalDateTime.of(2000, 1, 1, 0, 0);

    private final PersistentAdminService admin;
    private final EmailAccounts emails;
    private final Clock clock;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final RateWindows reserve;

    public FounderNotices(PersistentAdminService admin, EmailAccounts emails, Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.emails = Objects.requireNonNull(emails);
        this.clock = Objects.requireNonNull(clock);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.reserve = new RateWindows(clock::millis, new RateWindows.Window(PER_DAY, Duration.ofDays(1)));
    }

    /** True when the message left now; false when the last one is too recent or nothing could leave. */
    public boolean tell(Kind kind, Duration every, String subject, String text) {
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS);
        jdbc.update("INSERT IGNORE INTO founder_notice (gate_hash,kind,last_sent_at) VALUES (?,?,?)", gate, kind.name(), NEVER);
        LocalDateTime previous = last(kind);
        if (previous.isAfter(sql(now.minus(every)))) return false;
        if (jdbc.update("UPDATE founder_notice SET last_sent_at=? WHERE gate_hash=? AND kind=? AND last_sent_at=?",
                sql(now), gate, kind.name(), previous) != 1) return false;
        boolean sent = false;
        for (String account : jdbc.query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' "
                + "AND revoked_at IS NULL ORDER BY account_id", (rs, n) -> rs.getString(1), gate)) {
            RateWindows.Taken slot = reserve.take(FOUNDER);
            if (!slot.counted()) break;
            if (emails.sendReminder(UUID.fromString(account), subject, text, Map.of())) sent = true;
            else reserve.release(slot);
        }
        if (!sent) {
            jdbc.update("UPDATE founder_notice SET last_sent_at=? WHERE gate_hash=? AND kind=? AND last_sent_at=?", previous, gate, kind.name(), sql(now));
        }
        admin.auditEvent(now, kind.name() + (sent ? "_TOLD" : "_NOT_TOLD"), null, AdminFunction.HABILITATIONS.name(), "founder_notice", kind.name(),
                sent ? "SENT" : "NOT_SENT", null);
        return sent;
    }

    /** When the last one of this kind left; long ago when none ever did. */
    public Instant lastTold(Kind kind) { return last(kind).toInstant(ZoneOffset.UTC); }

    /** The next message of this kind leaves at once: the previous matter is over. */
    public void over(Kind kind) { jdbc.update("UPDATE founder_notice SET last_sent_at=? WHERE gate_hash=? AND kind=?", NEVER, gate, kind.name()); }

    private LocalDateTime last(Kind kind) {
        try {
            LocalDateTime at = jdbc.queryForObject("SELECT last_sent_at FROM founder_notice WHERE gate_hash=? AND kind=?", LocalDateTime.class, gate, kind.name());
            return at == null ? NEVER : at;
        } catch (EmptyResultDataAccessException none) { return NEVER; }
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "FounderNotices[REDACTED]"; }
}
