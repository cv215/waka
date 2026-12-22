package com.waka.identity.privacy;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.AccountDeletions;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R12: requests about personal data, handled by a PRIVACY agent. Reading the free text of a request is
 * written to the audit journal; closing it records an outcome and a reason code. Closing a deletion request
 * « completed » closes the account at once and erases it after 30 days ({@link AccountDeletions}, simulation of
 * 5 December 2026, blocker B2); it is refused with ACCOUNT_BUSY while something is under way, money is left or
 * the account is suspended. An agent never handles a request of their own account. Uses the same keys as
 * {@link PersistentPrivacyService}.
 *
 * <p>K46 (founder's decision of 5 December 2026, « Code envoyé au compte »): a deletion asked by e-mail. The agent types
 * the address; a code goes to it (or, when no account uses it, a note to that address only). The person sends the code
 * back and the agent types it: the account is then closed with the rules of the app. Before the right code the agent
 * learns nothing about the address; only the agent who started a request can finish it.
 */
public final class PrivacyAdminService {
    public record RequestItem(UUID requestId, String kind, String state, Instant receivedAt, String details,
            String outcome, String outcomeReason) {
        @Override public String toString() { return "PrivacyRequestItem[REDACTED]"; }
    }
    /** The address to answer an open request; null when the account has none. */
    public record Contact(UUID requestId, String email) {
        @Override public String toString() { return "PrivacyContact[REDACTED]"; }
    }
    /** What {@link #close} did; {@code tell} is the account to inform, null when nothing changed. */
    private record Closed(RequestItem item, UUID tell) { }
    /** K46: the request by e-mail started; a code or a note went to the address typed. */
    public record EmailDeletionStarted(UUID requestId, Instant expiresAt) { }
    /**
     * K46: {@code CLOSED} (closed now), {@code ALREADY_CLOSING}, or {@code WAITING} with what comes first ({@code blocker}
     * as in the app) and, for RENOUNCE_REQUIRED and MONEY_TO_WITHDRAW, the balance left to tell the person.
     * RENOUNCE_REQUIRED: the balance is no longer the one written in the code e-mail; a new code states the new one.
     */
    public record EmailDeletionOutcome(String state, String blocker, Long leftXaf, Instant dueAt) { }
    private record Out<T>(T value, AdminException.Code refusal) { }
    private record Pending(UUID id, Instant expiresAt, String code, long offeredXaf) {
        @Override public String toString() { return "PendingEmailDeletion[REDACTED]"; }
    }

    static final Duration EMAIL_REQUEST_LIFETIME = Duration.ofDays(3);
    static final int EMAIL_REQUEST_ATTEMPTS = 5, EMAIL_ADDRESS_WRONG_CODES = 10, EMAIL_REQUESTS_PER_AGENT_DAY = 20,
            EMAIL_REQUESTS_PER_ADDRESS_DAY = 3;

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto crypto;
    private final String gate;
    private final AccountDeletions deletions;
    private final EmailAccounts emails;

    /** Without account closure: only for checks of the request flow itself; the server always gives the closure. */
    public PrivacyAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto crypto) {
        this(sessions, admin, jdbc, crypto, null, null);
    }

    /** With the closure of the app's requests, without the requests by e-mail. */
    public PrivacyAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto crypto,
            AccountDeletions deletions) {
        this(sessions, admin, jdbc, crypto, deletions, null);
    }

    /** What the server gives: the closure of the app's requests and the requests by e-mail (K46). */
    public PrivacyAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto crypto,
            EmailAccounts emails) {
        this(sessions, admin, jdbc, crypto, Objects.requireNonNull(emails).deletions(), emails);
    }

    private PrivacyAdminService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto crypto,
            AccountDeletions deletions, EmailAccounts emails) {
        this.deletions = deletions;
        this.emails = emails;
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        if (!Objects.requireNonNull(sessions).usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("PRIVACY_ADMIN_MISMATCH");
        gate = sessions.identityGateHash();
    }

    /** Open requests first, oldest first; the details are decrypted for the agent and the reading is audited. */
    public List<RequestItem> requests(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PRIVACY, (session, context) -> {
            String agent = context.accountId().toString();
            var rows = jdbc.query("SELECT id,account_id,kind,state,received_at,key_id,details_cipher,outcome,outcome_reason FROM privacy_request "
                    + "WHERE gate_hash=? AND account_id<>? ORDER BY state='closed',received_at,id LIMIT 100", (rs, n) -> {
                        byte[] cipher = rs.getBytes("details_cipher");
                        String text = null;
                        if (cipher != null) {
                            if (!crypto.keyId().equals(rs.getString("key_id"))) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
                            text = new String(crypto.decrypt(cipher, ProfileCrypto.aad("waka-privacy-details-v1", gate,
                                    rs.getString("account_id"), rs.getString("id"), rs.getString("key_id"))), StandardCharsets.UTF_8);
                        }
                        return new RequestItem(UUID.fromString(rs.getString("id")), rs.getString("kind"), rs.getString("state"),
                                rs.getObject("received_at", LocalDateTime.class).toInstant(ZoneOffset.UTC), text,
                                rs.getString("outcome"), rs.getString("outcome_reason"));
                    }, gate, agent);
            for (var row : rows) {
                if (row.details() != null) audit(session.serverTime(), "PRIVACY_REQUEST_READ", context, row.requestId(), "HANDLING", "GRANTED");
            }
            return new Out<>(rows, null);
        }, code -> new Out<List<RequestItem>>(null, code)));
    }

    /**
     * Founder, 22 December 2026: « Ouimoon te répondra après examen » was never possible, the agent knew neither the person
     * nor an address. The address is given for an open request only, one at a time, and each reading is in the journal.
     */
    public Contact contact(char[] token, String client, char[] adminToken, UUID requestId) {
        if (requestId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PRIVACY, (session, context) -> {
            var rows = jdbc.queryForList("SELECT account_id FROM privacy_request WHERE gate_hash=? AND id=? AND state='received' AND account_id<>?",
                    String.class, gate, requestId.toString(), context.accountId().toString());
            if (rows.isEmpty() || emails == null) return new Out<Contact>(null, AdminException.Code.NOT_FOUND);
            UUID account = UUID.fromString(rows.getFirst());
            String address = emails.addressesForReading(List.of(account)).get(account);
            audit(session.serverTime(), "PRIVACY_CONTACT_READ", context, requestId, "HANDLING", "GRANTED");
            return new Out<>(new Contact(requestId, address), null);
        }, code -> new Out<Contact>(null, code)));
    }

    /**
     * Closes an open request with {@code completed} or {@code refused} and a reason code; repeating it changes nothing.
     * The person is told once, at an address they have confirmed; an account closed on its own request has its own e-mail.
     */
    public RequestItem close(char[] token, String client, char[] adminToken, UUID requestId, String outcome, String reasonCode) {
        if (requestId == null || !("completed".equals(outcome) || "refused".equals(outcome))
                || reasonCode == null || !reasonCode.matches("[A-Z][A-Z0-9_]{2,47}")) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        Closed closed = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PRIVACY, (session, context) -> {
            UUID tell = null;
            String agent = context.accountId().toString();
            var rows = jdbc.query("SELECT account_id,state,kind FROM privacy_request WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) }, gate, requestId.toString());
            if (rows.isEmpty() || rows.getFirst()[0].equals(agent)) return new Out<Closed>(null, AdminException.Code.NOT_FOUND);
            if ("received".equals(rows.getFirst()[1])) {
                Instant now = session.serverTime();
                if (deletions != null && "deletion".equals(rows.getFirst()[2]) && "completed".equals(outcome)) {
                    var blocker = deletions.closeOnRequest(UUID.fromString(rows.getFirst()[0]), now);
                    if (blocker != null) {
                        audit(now, "PRIVACY_REQUEST_CLOSE_REFUSED", context, requestId, blocker.name(), "REFUSED");
                        return new Out<Closed>(null, AdminException.Code.ACCOUNT_BUSY);
                    }
                }
                jdbc.update("UPDATE privacy_request SET state='closed',open_marker=NULL,outcome=?,outcome_reason=?,closed_by=?,updated_at=? WHERE gate_hash=? AND id=?",
                        outcome, reasonCode, agent, LocalDateTime.ofInstant(now, ZoneOffset.UTC), gate, requestId.toString());
                audit(now, "PRIVACY_REQUEST_CLOSED", context, requestId, reasonCode, outcome.toUpperCase());
                if ("access".equals(rows.getFirst()[2]) || "refused".equals(outcome)) tell = UUID.fromString(rows.getFirst()[0]);
            }
            var item = jdbc.query("SELECT id,kind,state,received_at,outcome,outcome_reason FROM privacy_request WHERE gate_hash=? AND id=?",
                    (rs, n) -> new RequestItem(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3),
                            rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC), null, rs.getString(5), rs.getString(6)),
                    gate, requestId.toString()).getFirst();
            return new Out<>(new Closed(item, tell), null);
        }, code -> new Out<Closed>(null, code)));
        // After the transaction: a slow e-mail service holds no lock.
        if (closed.tell() != null && emails != null) {
            emails.sendReminder(closed.tell(), "Ta demande sur tes données", answer(closed.item()), java.util.Map.of());
        }
        return closed.item();
    }

    private static String answer(RequestItem item) {
        String asked = "access".equals(item.kind()) ? "Ta demande d'accès à tes données" : "Ta demande de suppression de compte";
        String said = "completed".equals(item.outcome()) ? asked + " a été traitée par l'équipe d'Ouimoon. Si tu n'as pas reçu ses éléments par e-mail, "
                + "écris à assistance@ouimoon.com." : asked + " n'a pas pu être acceptée. Pour savoir pourquoi, ou pour la compléter, "
                + "écris à assistance@ouimoon.com.";
        return "Bonjour,\n\n" + said + "\n\nTu retrouves ta demande dans l'application : Compte, puis Mes données.\n\nL'équipe Ouimoon\n";
    }

    /**
     * K46, first step. 202 whatever the address: when an account uses it, a code goes to it; else a note says so to that
     * address only. At most 3 a day for an address (its owner is not flooded) and 20 a day for an agent. The code e-mail
     * states the small balance left, if any: sending the code back gives up that exact amount (second review of
     * 5 December 2026: the person's own proof, never the agent's word).
     */
    public EmailDeletionStarted startEmailDeletion(char[] token, String client, char[] adminToken, String email) {
        // Inside the administration check: a caller without PRIVACY learns neither the sending set-up nor the address rules.
        record Typed(String address, String mac) { @Override public String toString() { return "TypedAddress[REDACTED]"; } }
        AtomicReference<Typed> typed = new AtomicReference<>();
        Pending pending = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PRIVACY, (session, context) -> {
            if (emails == null || deletions == null || !emails.sending()) return new Out<Pending>(null, AdminException.Code.SERVICE_UNAVAILABLE);
            String address = EmailAccounts.normalizedAddress(email);
            if (address == null) return new Out<Pending>(null, AdminException.Code.INVALID_REQUEST);
            String addressMac = emails.addressMac(address);
            typed.set(new Typed(address, addressMac));
            Instant now = session.serverTime().truncatedTo(java.time.temporal.ChronoUnit.MICROS);
            String agent = context.accountId().toString();
            jdbc.update("DELETE FROM privacy_email_deletion WHERE gate_hash=? AND closed_at IS NULL AND expires_at<? LIMIT 200",
                    gate, sql(now.minus(Duration.ofDays(1))));
            LocalDateTime dayAgo = sql(now.minus(Duration.ofDays(1)));
            if (count("SELECT COUNT(*) FROM privacy_email_deletion WHERE gate_hash=? AND agent_account_id=? AND created_at>?", agent, dayAgo)
                    >= EMAIL_REQUESTS_PER_AGENT_DAY
                    || count("SELECT COUNT(*) FROM privacy_email_deletion WHERE gate_hash=? AND email_mac=? AND created_at>?", addressMac, dayAgo)
                    >= EMAIL_REQUESTS_PER_ADDRESS_DAY) {
                return new Out<Pending>(null, AdminException.Code.TOO_MANY_REQUESTS);
            }
            var accounts = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=?", (rs, n) -> rs.getString(1),
                    gate, addressMac);
            String account = accounts.isEmpty() ? null : accounts.getFirst();
            UUID id = UUID.randomUUID();
            String code = account == null ? null : emails.newRequestCode();
            long offered = account == null ? 0 : deletions.renounceOffer(UUID.fromString(account));
            Instant expires = now.plus(EMAIL_REQUEST_LIFETIME);
            jdbc.update("INSERT INTO privacy_email_deletion (gate_hash,id,agent_account_id,email_mac,account_id,code_mac,attempts,created_at,expires_at,"
                    + "offered_xaf) VALUES (?,?,?,?,?,?,0,?,?,?)", gate, id.toString(), agent, addressMac, account,
                    code == null ? null : emails.requestCodeMac(id, code), sql(now), sql(expires), offered);
            // The same entry whether an account uses the address or not: the journal tells nothing more than the agent sees.
            audit(now, "PRIVACY_EMAIL_DELETION_STARTED", context, "privacy_email_deletion", id, "EMAIL_REQUEST", "REQUESTED");
            return new Out<>(new Pending(id, expires, code, offered), null);
        }, code -> new Out<Pending>(null, code)));
        String address = typed.get().address();
        boolean sent = pending.code() == null ? emails.sendRequestNoAccount(address)
                : emails.sendRequestCode(address, pending.code(), pending.offeredXaf());
        if (!sent) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        return new EmailDeletionStarted(pending.id(), pending.expiresAt());
    }

    /**
     * K46, second step: the code the person sent back. A wrong code counts one of 5 tries for the request, and of 10 for
     * all the live requests of the address. The right one closes the account as in the app, giving up the balance written
     * in the code e-mail, or says what comes first (the code stays valid for the next try). The code proves the address of
     * the account now: once the account uses another address, it no longer works.
     */
    public EmailDeletionOutcome confirmEmailDeletion(char[] token, String client, char[] adminToken, UUID requestId, char[] code) {
        if (requestId == null || !sixDigits(code)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        String supplied = new String(code);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PRIVACY, (session, context) -> {
            if (emails == null || deletions == null) return new Out<EmailDeletionOutcome>(null, AdminException.Code.SERVICE_UNAVAILABLE);
            Instant now = session.serverTime().truncatedTo(java.time.temporal.ChronoUnit.MICROS);
            String agent = context.accountId().toString();
            var rows = jdbc.query("SELECT agent_account_id,account_id,code_mac,attempts,expires_at,closed_at,created_at,email_mac,offered_xaf "
                    + "FROM privacy_email_deletion WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> new Object[] { rs.getString(1), rs.getString(2),
                            rs.getString(3), rs.getInt(4), rs.getObject(5, LocalDateTime.class), rs.getObject(6, LocalDateTime.class),
                            rs.getObject(7, LocalDateTime.class), rs.getString(8), rs.getLong(9) },
                    gate, requestId.toString());
            if (rows.isEmpty() || !agent.equals(rows.getFirst()[0])) return new Out<EmailDeletionOutcome>(null, AdminException.Code.NOT_FOUND);
            Object[] row = rows.getFirst();
            String target = (String) row[1], codeMac = (String) row[2], addressMac = (String) row[7];
            int attempts = (Integer) row[3];
            long offered = (Long) row[8];
            boolean expired = !now.isBefore(((LocalDateTime) row[4]).toInstant(ZoneOffset.UTC));
            if (expired || attempts >= EMAIL_REQUEST_ATTEMPTS
                    || count("SELECT COALESCE(SUM(attempts),0) FROM privacy_email_deletion WHERE gate_hash=? AND email_mac=? AND expires_at>?",
                            addressMac, sql(now)) >= EMAIL_ADDRESS_WRONG_CODES) {
                return new Out<EmailDeletionOutcome>(null, AdminException.Code.WRONG_CODE);
            }
            // No account uses the address: no code exists, and the try counts as for a wrong code.
            if (codeMac == null || !java.security.MessageDigest.isEqual(codeMac.getBytes(StandardCharsets.US_ASCII),
                    emails.requestCodeMac(requestId, supplied).getBytes(StandardCharsets.US_ASCII))) {
                jdbc.update("UPDATE privacy_email_deletion SET attempts=attempts+1 WHERE gate_hash=? AND id=?", gate, requestId.toString());
                audit(now, "PRIVACY_EMAIL_DELETION_CODE", context, "privacy_email_deletion", requestId, "WRONG_CODE", "REFUSED");
                return new Out<EmailDeletionOutcome>(null, AdminException.Code.WRONG_CODE);
            }
            // An agent never closes their own account this way.
            if (agent.equals(target)) return new Out<EmailDeletionOutcome>(null, AdminException.Code.NOT_FOUND);
            // The account no longer uses the address the code went to: the code proves nothing about its holder now.
            if (count("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND email_lookup_mac=?", target, addressMac) == 0) {
                audit(now, "PRIVACY_EMAIL_DELETION_CODE", context, "privacy_email_deletion", requestId, "ADDRESS_CHANGED", "REFUSED");
                return new Out<EmailDeletionOutcome>(null, AdminException.Code.WRONG_CODE);
            }
            jdbc.update("UPDATE privacy_email_deletion SET verified_at=COALESCE(verified_at,?) WHERE gate_hash=? AND id=?", sql(now), gate, requestId.toString());
            if (row[5] != null) {
                // Already used to close the account: the same answer again, never a second closure (the person may have
                // signed in again since, which cancelled it).
                var due = jdbc.query("SELECT deletion_due_at FROM identity_account WHERE gate_hash=? AND id=? AND status='CLOSING'",
                        (rs, n) -> rs.getObject(1, LocalDateTime.class), gate, target);
                if (due.isEmpty()) return new Out<EmailDeletionOutcome>(null, AdminException.Code.WRONG_CODE);
                return new Out<>(new EmailDeletionOutcome("ALREADY_CLOSING", null, null, due.getFirst().toInstant(ZoneOffset.UTC)), null);
            }
            // The person gave up, by sending the code back, the balance written in its e-mail; never anything else.
            AccountDeletions.Decision decision = deletions.closeOnEmailRequest(UUID.fromString(target), now, offered);
            if (decision.closing() != null) {
                UUID request = UUID.randomUUID();
                LocalDateTime asked = (LocalDateTime) row[6];
                // The proof of handling, as for a request from the app; an open deletion request of the person closes with it.
                jdbc.update("UPDATE privacy_request SET state='closed',open_marker=NULL,outcome='completed',outcome_reason='EMAIL_CODE',closed_by=?,"
                        + "updated_at=? WHERE gate_hash=? AND account_id=? AND kind='deletion' AND state='received'", agent, sql(now), gate, target);
                jdbc.update("INSERT INTO privacy_request (gate_hash,id,account_id,kind,state,open_marker,key_id,details_cipher,received_at,updated_at,"
                        + "outcome,outcome_reason,closed_by) VALUES (?,?,?,'deletion','closed',NULL,?,NULL,?,?,'completed','EMAIL_CODE',?)",
                        gate, request.toString(), target, crypto.keyId(), asked, sql(now), agent);
                jdbc.update("UPDATE privacy_email_deletion SET closed_at=?,privacy_request_id=? WHERE gate_hash=? AND id=?",
                        sql(now), request.toString(), gate, requestId.toString());
                audit(now, "PRIVACY_REQUEST_CLOSED", context, "privacy_request", request, "EMAIL_CODE", "COMPLETED");
                return new Out<>(new EmailDeletionOutcome("CLOSED", null, null, decision.closing().dueAt()), null);
            }
            if (decision.alreadyDueAt() != null) return new Out<>(new EmailDeletionOutcome("ALREADY_CLOSING", null, null, decision.alreadyDueAt()), null);
            if (decision.blocker() != null) {
                var blocker = decision.blocker();
                audit(now, "PRIVACY_EMAIL_DELETION_WAITING", context, "privacy_email_deletion", requestId, blocker.name(), "REFUSED");
                boolean amount = blocker == AccountDeletions.Blocker.RENOUNCE_REQUIRED || blocker == AccountDeletions.Blocker.MONEY_TO_WITHDRAW;
                return new Out<>(new EmailDeletionOutcome("WAITING", blocker.name(), amount ? decision.leftXaf() : null, null), null);
            }
            return new Out<EmailDeletionOutcome>(null, AdminException.Code.NOT_FOUND);
        }, refusal -> new Out<EmailDeletionOutcome>(null, refusal)));
    }

    private static boolean sixDigits(char[] code) {
        if (code == null || code.length != 6) return false;
        for (char c : code) if (c < '0' || c > '9') return false;
        return true;
    }

    private long count(String sql, Object... args) {
        Object[] all = new Object[args.length + 1];
        all[0] = gate;
        System.arraycopy(args, 0, all, 1, args.length);
        Long value = jdbc.queryForObject(sql, Long.class, all);
        return value == null ? 0 : value;
    }

    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }

    private void audit(Instant now, String event, PersistentAdminService.AdminContext context, UUID requestId, String reason, String outcome) {
        audit(now, event, context, "privacy_request", requestId, reason, outcome);
    }

    private void audit(Instant now, String event, PersistentAdminService.AdminContext context, String objectType, UUID objectId, String reason,
            String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                LocalDateTime.ofInstant(now, ZoneOffset.UTC), event, context.accountId().toString(), "PRIVACY", objectType,
                objectId.toString(), reason, outcome, context.adminSessionId().toString());
    }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "PrivacyAdminService[REDACTED]"; }
}
