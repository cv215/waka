package com.waka.identity.admission;

import com.waka.identity.admin.PersistentAdminService;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeParseException;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026 (« L'agent saisit la date lue ») : the last day an examiner read on an identity document or
 * a licence, or null when none is printed on it (an old licence). Asked each time one of them is accepted, whatever the
 * driver had typed: without it an accepted piece never expired and could never be replaced.
 */
public record EndDate(LocalDate day) {
    /** Further away it is a mistake of typing, never a piece. */
    static final int YEARS = 50;
    public static final EndDate NONE = new EndDate(null);

    /** « 2031-05-12 », or « none » when the piece carries no end date; anything else is refused. */
    public static EndDate parse(String value) {
        if ("none".equals(value)) return NONE;
        if (value == null || !value.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}")) throw new IllegalArgumentException("END_DATE");
        try { return new EndDate(LocalDate.parse(value)); }
        catch (DateTimeParseException hidden) { throw new IllegalArgumentException("END_DATE"); }
    }

    static boolean asked(DocumentCatalog.Requirement requirement) {
        return requirement != null && requirement.scope() == DocumentCatalog.Scope.PERSON;
    }

    /** Null when this judgement may be recorded. A date never comes with a photo, a vehicle paper or a correction. */
    static AdmissionException.Code refusal(DocumentCatalog.Requirement requirement, boolean accepted, EndDate read, LocalDate today) {
        if (!(accepted && asked(requirement))) return read == null ? null : AdmissionException.Code.INVALID_REQUEST;
        if (read == null) return AdmissionException.Code.END_DATE_REQUIRED;
        if (read.day == null) return null;
        if (read.day.isBefore(today)) return AdmissionException.Code.PIECE_EXPIRED;
        return read.day.isAfter(today.plusYears(YEARS)) ? AdmissionException.Code.INVALID_REQUEST : null;
    }

    /** The date read replaces the one the driver typed; the journal says who read it and what it changed, never the date itself. */
    void record(JdbcTemplate jdbc, String gate, UUID documentId, PersistentAdminService.AdminContext context, Instant now) {
        LocalDate before = jdbc.queryForObject("SELECT valid_until FROM driver_document WHERE gate_hash=? AND id=?", LocalDate.class, gate, documentId.toString());
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", day, gate, documentId.toString());
        String reason = Objects.equals(day, before) ? day == null ? "NO_DATE_CONFIRMED" : "DATE_CONFIRMED"
                : day == null ? "DATE_REMOVED" : before == null ? "DATE_ADDED" : "DATE_CHANGED";
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                LocalDateTime.ofInstant(now, ZoneOffset.UTC), "DRIVER_DOCUMENT_END_DATE", context.accountId().toString(), "ADMISSION", "driver_document",
                documentId.toString(), reason, "APPLIED", context.adminSessionId().toString());
    }
    /** As sent, for the comparison of two sendings with the same key. */
    String wire() { return day == null ? "none" : day.toString(); }
}
