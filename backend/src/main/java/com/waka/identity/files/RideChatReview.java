package com.waka.identity.files;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 9 December 2026 (« Écran de lecture »): the support team reads the messages of a city ride, only to settle a
 * report about that ride. ASSISTANCE only, never on an incident where the agent is the client or the driver (as the
 * incident queue), never for a voyage report or one closed by a final decision, and every reading (list or photo) is
 * written to the audit journal before anything is returned; a refused attempt is written too. Roles only, never an identity.
 */
public final class RideChatReview {
    public static final String READ = "RIDE_CHAT_READ", PHOTO_READ = "RIDE_CHAT_PHOTO_READ", CALLS_READ = "RIDE_CALLS_READ";

    public record ReviewMessage(UUID messageId, String by, String kind, String text, Instant at) {
        @Override public String toString() { return "ReviewMessage[REDACTED]"; }
    }
    private record Outcome<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final RideChatService chat;
    private final RideCallService calls;

    public RideChatReview(PersistentAdminService admin, JdbcTemplate jdbc, RideChatService chat, RideCallService calls) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.chat = Objects.requireNonNull(chat);
        this.calls = Objects.requireNonNull(calls);
    }

    /** The messages of the ride a report is about, oldest first. NOT_FOUND for any other incident. */
    public List<ReviewMessage> messages(char[] token, String client, char[] adminToken, UUID incidentId) {
        if (incidentId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            String ride = ride(incidentId.toString(), agent);
            if (ride == null) {
                audit(session.serverTime(), READ, agent, incidentId.toString(), context.adminSessionId().toString(), "DENIED");
                return new Outcome<List<ReviewMessage>>(null, AdminException.Code.NOT_FOUND);
            }
            audit(session.serverTime(), READ, agent, incidentId.toString(), context.adminSessionId().toString(), "READ");
            return new Outcome<>(chat.reviewMessages(ride).stream()
                    .map(m -> new ReviewMessage(m.messageId(), m.by(), m.kind(), m.text(), m.at())).toList(), null);
        }, code -> new Outcome<List<ReviewMessage>>(null, code)));
    }

    /** The voice calls of that ride, oldest first: who called, when, how it ended, how long. What was said is kept nowhere. */
    public List<RideCallService.PastCall> calls(char[] token, String client, char[] adminToken, UUID incidentId) {
        if (incidentId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString(), ride = ride(incidentId.toString(), agent);
            audit(session.serverTime(), CALLS_READ, agent, incidentId.toString(), context.adminSessionId().toString(), ride == null ? "DENIED" : "READ");
            return ride == null ? new Outcome<List<RideCallService.PastCall>>(null, AdminException.Code.NOT_FOUND)
                    : new Outcome<>(calls.reviewCalls(ride), null);
        }, code -> new Outcome<List<RideCallService.PastCall>>(null, code)));
    }

    /** One photo of that ride, written to the audit journal like the list. */
    public RideChatService.Photo photo(char[] token, String client, char[] adminToken, UUID incidentId, UUID messageId) {
        if (incidentId == null || messageId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        String file = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            String ride = ride(incidentId.toString(), agent);
            String found = ride == null ? null : chat.reviewPhotoFile(ride, messageId.toString());
            if (found == null) {
                audit(session.serverTime(), PHOTO_READ, agent, incidentId.toString(), context.adminSessionId().toString(), "DENIED");
                return new Outcome<String>(null, AdminException.Code.NOT_FOUND);
            }
            audit(session.serverTime(), PHOTO_READ, agent, incidentId.toString(), context.adminSessionId().toString(), "READ");
            return new Outcome<>(found, null);
        }, code -> new Outcome<String>(null, code)));
        return chat.readPhoto(file);
    }

    /**
     * The ride of a city-ride report the agent is not a party to and that is not closed by a final decision, or null
     * (review of 10 December 2026: once the report is settled for good, nothing justifies reading the messages).
     */
    private String ride(String incident, String agent) {
        var rows = jdbc.queryForList("SELECT ride_reservation_id FROM incident WHERE gate_hash=? AND id=? AND reservation_kind='ride' "
                + "AND ride_reservation_id IS NOT NULL AND decision_final=0 AND client_account_id<>? AND driver_account_id<>?",
                String.class, chat.gate(), incident, agent, agent);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** A refused attempt is written too (outcome DENIED), so that trying incident numbers one by one shows in the journal. */
    private void audit(Instant now, String event, String agent, String incident, String adminSession, String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                LocalDateTime.ofInstant(now, ZoneOffset.UTC), event, agent, "ASSISTANCE", "incident", incident, "INCIDENT_REVIEW", outcome, adminSession);
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal());
        return outcome.value();
    }

    @Override public String toString() { return "RideChatReview[REDACTED]"; }
}
