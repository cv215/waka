package com.waka.identity.admin;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.identity.email.EmailAddress;
import com.waka.identity.email.EmailSender;
import com.waka.identity.files.SupportMailFiles;
import com.waka.identity.profile.ProfileCrypto;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Pattern;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Founder, 13 December 2026: the e-mails of assistance@ouimoon.com, read and answered from the administration.
 * <ul>
 *   <li><b>Who</b>: the holders of SUPPORT_MAIL. The super administrator gives it to anyone in the team; a chief of the
 *   customer service who holds it gives it to the members of that service only, and takes back only what he gave.
 *   Nobody else hands it on, and withdrawing it takes effect on the very next request (the functions are read again
 *   each time).</li>
 *   <li><b>Sending</b>: by the server, through Cloudflare, from assistance@ouimoon.com; no key is given to anyone. Each
 *   e-mail is written to the journal with the member who sent it. 40 per member and 200 in all per 24 hours; a repeated
 *   request (same key) sends once.</li>
 *   <li><b>Receiving</b>: the mail Worker keeps a copy in the founder's mailbox, then posts the parsed message here, signed
 *   (HMAC-SHA256 over the time and the body, 5 minutes at most, each signature accepted once). 20 messages per sender and
 *   300 in all per hour. Addresses, subjects and texts are kept encrypted; the HTML of a message is never kept or shown,
 *   only its text. Attachments: JPEG, PNG, WebP and PDF only, recognised by their first bytes (not by their name), 5 MB
 *   each and 5 per message, encrypted in a private folder.</li>
 * </ul>
 */
public final class SupportMailbox {
    /** The reason of a grant given by a chief of the customer service (AdminTeam ends it when the member leaves the service). */
    public static final String CHIEF_REASON = "SUPPORT_MAIL_CHEF";
    static final String FOUNDER_REASON = "SUPPORT_MAIL_FONDATEUR";
    public static final String MAILBOX = "assistance@ouimoon.com";
    public static final int MEMBER_DAILY = 40, ALL_DAILY = 200, SENDER_HOURLY = 20, ALL_HOURLY = 300;
    public static final int MAX_TEXT = 10_000, MAX_SUBJECT = 150, MAX_ATTACHMENTS = 5, MAX_ATTACHMENT_BYTES = 5 * 1024 * 1024;
    /** Under the 12 MB the web server lets through: the Worker leaves out the attachments that would not fit. */
    public static final int MAX_INBOUND_BYTES = 11_000_000;
    static final Duration SKEW = Duration.ofMinutes(5);
    private static final int MAX_STORED_TEXT = 100_000, PAGE = 50, THREAD_MESSAGES = 200;
    private static final String ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    /** Characters that reorder or hide text on screen (a received subject must read as it is). */
    private static final String INVISIBLE = "[\\u00ad\\u061c\\u180e\\u200b-\\u200f\\u202a-\\u202e\\u2060-\\u2064\\u2066-\\u2069\\ufeff]";
    private static final Pattern REFERENCE_TAG = Pattern.compile("\\[#([A-HJ-NP-Z2-9]{8})]");
    private static final Pattern MESSAGE_IDS = Pattern.compile(EmailSender.Message.MESSAGE_ID);
    private static final JsonMapper JSON = JsonMapper.builder().build();

    public record Thread(UUID id, String reference, String correspondent, String subject, Instant lastMessageAt,
            String lastDirection, int messageCount, boolean verified) { }
    public record Inbox(List<Thread> threads, String next, boolean canManageAccess) { }
    public record Attachment(UUID id, String name, String type, int size) { }
    public record Message(UUID id, String direction, String subject, String text, Instant at, String sentBy, String state,
            List<Attachment> attachments, int refusedAttachments, Boolean verified) { }
    public record Conversation(Thread thread, List<Message> messages) { }
    public record Sent(UUID threadId, UUID messageId, String state, boolean replay) { }
    public record File(byte[] content, String type, String fileName) {
        @Override public String toString() { return "SupportMailFile[REDACTED]"; }
    }
    /** {@code pausedAt}: on a break (K119), and sent only then; nothing is given to this member meanwhile. */
    public record AccessMember(UUID accountId, String email, String post, String level, UUID grantId, boolean grantedByYou,
            boolean mayChange, @JsonInclude(JsonInclude.Include.NON_NULL) Instant pausedAt) { }
    public record Access(boolean superAdmin, List<AccessMember> members) { }
    /** What the Worker is told: stored, already stored, or ignored (a message from the mailbox itself). */
    public record Received(String outcome) { }

    private record Row(String account, String post, String level, LocalDateTime pausedAt) { }
    private record Outcome<T>(T value, AdminException.Code refusal, long retryAfter) {
        Outcome(T value) { this(value, null, 0); }
        static <T> Outcome<T> refused(AdminException.Code code) { return new Outcome<>(null, code, 0); }
    }
    private record Pending(UUID threadId, UUID messageId, String actor, String to, String subject, String text,
            Map<String, String> headers, String correlation) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final TransactionTemplate tx;
    private final ProfileCrypto crypto;
    private final SupportMailFiles files;
    private final EmailSender sender;
    private final byte[] inboundSecret;
    private final Clock clock;
    private final SecureRandom random;

    /**
     * {@code sender} null: nothing can be sent (no Cloudflare key on this computer), the mailbox can still be read.
     * {@code inboundSecret} null: the Worker's deliveries are refused (the shared secret is not installed yet).
     */
    public SupportMailbox(PersistentAdminService admin, AdminTeam team, TransactionTemplate tx, ProfileCrypto crypto,
            SupportMailFiles files, EmailSender sender, byte[] inboundSecret, Clock clock, SecureRandom random) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.tx = Objects.requireNonNull(tx);
        this.crypto = Objects.requireNonNull(crypto);
        this.files = Objects.requireNonNull(files);
        this.sender = sender;
        if (inboundSecret != null && inboundSecret.length < 32) throw new IllegalArgumentException("SUPPORT_MAIL_SECRET");
        this.inboundSecret = inboundSecret == null ? null : inboundSecret.clone();
        this.clock = Objects.requireNonNull(clock);
        this.random = Objects.requireNonNull(random);
    }

    // ---- Reading ----

    /** The conversations, the latest first, 50 at a time ({@code before}: the {@code next} of the previous page). */
    public Inbox threads(char[] token, String client, char[] adminToken, String before) {
        Instant beforeAt;
        String beforeId;
        if (before == null) { beforeAt = null; beforeId = null; }
        else {
            var parts = before.split("_", -1);
            if (parts.length != 2 || !parts[0].matches("[0-9]{1,16}") || !parts[1].matches("[0-9a-f-]{36}")) throw invalid();
            beforeAt = Instant.ofEpochMilli(Long.parseLong(parts[0]));
            beforeId = parts[1];
        }
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SUPPORT_MAIL, (session, context) -> {
            var sql = new StringBuilder("SELECT * FROM support_mail_thread WHERE gate_hash=?");
            var args = new ArrayList<Object>(List.of(gate));
            if (beforeAt != null) {
                sql.append(" AND (last_message_at<? OR (last_message_at=? AND id<?))");
                args.add(sql(beforeAt)); args.add(sql(beforeAt)); args.add(beforeId);
            }
            sql.append(" ORDER BY last_message_at DESC, id DESC LIMIT ").append(PAGE + 1);
            List<Thread> rows = jdbc.query(sql.toString(), (rs, n) -> thread(rs), args.toArray());
            String next = null;
            if (rows.size() > PAGE) {
                rows = new ArrayList<>(rows.subList(0, PAGE));
                Thread last = rows.getLast();
                next = last.lastMessageAt().toEpochMilli() + "_" + last.id();
            }
            auditOnce(session.serverTime(), "SUPPORT_MAIL_LIST", context, "support_mail", "inbox", Duration.ofMinutes(10));
            return new Outcome<>(new Inbox(rows, next, managesAccess(context)));
        }, Outcome::refused));
    }

    /** One conversation with its latest 200 messages; reading it is written to the journal (once per 10 minutes). */
    public Conversation conversation(char[] token, String client, char[] adminToken, UUID threadId) {
        if (threadId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SUPPORT_MAIL, (session, context) -> {
            var threads = jdbc.query("SELECT * FROM support_mail_thread WHERE gate_hash=? AND id=?", (rs, n) -> thread(rs), gate, threadId.toString());
            if (threads.isEmpty()) return Outcome.<Conversation>refused(AdminException.Code.NOT_FOUND);
            var rows = jdbc.query("SELECT id,direction,subject_cipher,body_cipher,key_id,occurred_at,sender_account_id,send_state,refused_attachments,"
                    + "sender_verified FROM support_mail_message WHERE gate_hash=? AND thread_id=? ORDER BY occurred_at DESC, id DESC LIMIT " + THREAD_MESSAGES,
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4), rs.getString(5),
                            instant(rs.getObject(6, LocalDateTime.class)), rs.getString(7), rs.getString(8), rs.getInt(9),
                            rs.getObject(10) == null ? null : rs.getBoolean(10) },
                    gate, threadId.toString());
            Map<String, List<Attachment>> attachments = new HashMap<>();
            jdbc.query("SELECT a.id,a.message_id,a.file_name_cipher,a.content_type,a.byte_size FROM support_mail_attachment a "
                    + "JOIN support_mail_message m ON m.gate_hash=a.gate_hash AND m.id=a.message_id WHERE a.gate_hash=? AND m.thread_id=? ORDER BY a.message_id,a.position",
                    rs -> {
                        String id = rs.getString(1);
                        attachments.computeIfAbsent(rs.getString(2), k -> new ArrayList<>()).add(new Attachment(UUID.fromString(id),
                                text(rs.getBytes(3), "attachment", id, "name"), rs.getString(4), rs.getInt(5)));
                    }, gate, threadId.toString());
            Map<String, String> labels = new HashMap<>();
            List<Message> messages = new ArrayList<>();
            for (Object[] row : rows.reversed()) {
                String id = (String) row[0], account = (String) row[6];
                String by = account == null ? null : labels.computeIfAbsent(account, this::label);
                messages.add(new Message(UUID.fromString(id), (String) row[1], text((byte[]) row[2], "message", id, "subject"),
                        text((byte[]) row[3], "message", id, "body"), (Instant) row[5], by, (String) row[7],
                        attachments.getOrDefault(id, List.of()), (Integer) row[8], (Boolean) row[9]));
            }
            auditOnce(session.serverTime(), "SUPPORT_MAIL_READ", context, "support_mail_thread", threadId.toString(), Duration.ofMinutes(10));
            return new Outcome<>(new Conversation(threads.getFirst(), messages));
        }, Outcome::refused));
    }

    /** An attachment's content, its type (from its first bytes) and a safe file name; written to the journal. */
    public File attachment(char[] token, String client, char[] adminToken, UUID attachmentId) {
        if (attachmentId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SUPPORT_MAIL, (session, context) -> {
            var rows = jdbc.query("SELECT content_type FROM support_mail_attachment WHERE gate_hash=? AND id=?",
                    (rs, n) -> rs.getString(1), gate, attachmentId.toString());
            if (rows.isEmpty()) return Outcome.<File>refused(AdminException.Code.NOT_FOUND);
            String type = rows.getFirst();
            byte[] content;
            try { content = files.read(attachmentId); }
            catch (RuntimeException unreadable) { return Outcome.<File>refused(AdminException.Code.SERVICE_UNAVAILABLE); }
            if (!type.equals(sniff(content))) { java.util.Arrays.fill(content, (byte) 0); return Outcome.<File>refused(AdminException.Code.SERVICE_UNAVAILABLE); }
            admin.auditEvent(session.serverTime(), "SUPPORT_MAIL_ATTACHMENT_READ", context.accountId().toString(), "SUPPORT_MAIL",
                    "support_mail_attachment", attachmentId.toString(), "READ", context.adminSessionId().toString());
            return new Outcome<>(new File(content, type, "piece-" + attachmentId.toString().substring(0, 8) + extension(type)));
        }, Outcome::refused));
    }

    // ---- Sending ----

    /** Answers a conversation, to the address it was opened with (never to an address typed in a received message). */
    public Sent reply(char[] token, String client, char[] adminToken, UUID threadId, UUID key, String text) {
        if (threadId == null || key == null) throw invalid();
        String body = body(text);
        return send(token, client, adminToken, key, context -> {
            var threads = jdbc.query("SELECT id,reference,correspondent_cipher,subject_cipher,sender_verified FROM support_mail_thread "
                    + "WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2), text(rs.getBytes(3), "thread", rs.getString(1), "correspondent"),
                            text(rs.getBytes(4), "thread", rs.getString(1), "subject"), rs.getBoolean(5) ? "1" : "0" }, gate, threadId.toString());
            if (threads.isEmpty()) return null;
            String[] t = threads.getFirst();
            // An address Cloudflare could not authenticate may be someone else's: the answer then carries no word chosen by
            // the unknown sender, only the reference (review of 13 December 2026).
            if (!"1".equals(t[4])) t[3] = "Assistance Ouimoon";
            String subject = t[3].regionMatches(true, 0, "Re:", 0, 3) || "Assistance Ouimoon".equals(t[3]) ? t[3] : "Re: " + t[3];
            if (!subject.contains("[#" + t[1] + "]")) subject = subject + " [#" + t[1] + "]";
            if (subject.length() > 200) subject = subject.substring(0, 200 - 12 - t[1].length()) + "… [#" + t[1] + "]";
            // The two threading headers name the messages received in this conversation, the latest first.
            List<String> ids = new ArrayList<>();
            jdbc.query("SELECT id,message_id_cipher FROM support_mail_message WHERE gate_hash=? AND thread_id=? AND direction='in' "
                    + "AND message_id_cipher IS NOT NULL ORDER BY occurred_at DESC, id DESC LIMIT 10", rs -> {
                        String id = text(rs.getBytes(2), "message", rs.getString(1), "message-id");
                        if (id.matches(EmailSender.Message.MESSAGE_ID)) ids.add(id);
                    }, gate, threadId.toString());
            Map<String, String> headers = new LinkedHashMap<>();
            if (!ids.isEmpty()) {
                headers.put("In-Reply-To", ids.getFirst());
                headers.put("References", String.join(" ", ids.reversed()));
            }
            return new String[] { t[0], t[1], t[2], subject, body, mac("send", threadId.toString(), body),
                    headers.isEmpty() ? null : headers.get("In-Reply-To"), headers.isEmpty() ? null : headers.get("References") };
        });
    }

    /** Writes first to an address: a new conversation, with its reference in the subject. */
    public Sent compose(char[] token, String client, char[] adminToken, UUID key, String to, String subject, String text) {
        if (key == null) throw invalid();
        String address;
        try { address = EmailAddress.normalize(to); } catch (RuntimeException invalid) { throw invalid(); }
        if (address.endsWith("@ouimoon.com")) throw invalid();
        String title = subject(subject);
        if (title.isEmpty() || title.length() > MAX_SUBJECT || title.contains("[#")) throw invalid();
        String body = body(text);
        return send(token, client, adminToken, key, context -> {
            String requestMac = mac("compose", address, title, body);
            var existing = jdbc.query("SELECT thread_id FROM support_mail_message WHERE gate_hash=? AND sender_account_id=? AND request_key=?",
                    (rs, n) -> rs.getString(1), gate, context.accountId().toString(), key.toString());
            if (!existing.isEmpty()) return new String[] { existing.getFirst(), null, address, title, body, requestMac, null, null };
            // The conversation is written by send(), only once the limits allow the e-mail (a refusal leaves nothing behind).
            UUID threadId = UUID.randomUUID();
            String reference = newReference();
            return new String[] { threadId.toString(), reference, address, title + " [#" + reference + "]", body, requestMac, null, null,
                    "new", title };
        });
    }

    private interface Draft { String[] prepare(PersistentAdminService.AdminContext context); }

    /**
     * The three steps of a sending: in one transaction, the checks, the limits and the message written as « sending »; then
     * the e-mail leaves, outside any transaction; then its state is written. A request repeated with the same key answers
     * what was done; after a failure, it tries once more.
     */
    private Sent send(char[] token, String client, char[] adminToken, UUID key, Draft draft) {
        Outcome<Object> first = admin.withAdmin(token, client, adminToken, AdminFunction.SUPPORT_MAIL, (session, context) -> {
            String actor = context.accountId().toString();
            String[] d = draft.prepare(context);
            if (d == null) return Outcome.refused(AdminException.Code.NOT_FOUND);
            String threadId = d[0], requestMac = d[5];
            // Never an e-mail from the mailbox to Ouimoon's own domain (no loop, no internal relay), a retry included.
            if (ownDomain(d[2])) return Outcome.refused(AdminException.Code.INVALID_REQUEST);
            var existing = jdbc.query("SELECT id,thread_id,request_mac,send_state,subject_cipher,body_cipher FROM support_mail_message "
                    + "WHERE gate_hash=? AND sender_account_id=? AND request_key=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getBytes(5), rs.getBytes(6) },
                    gate, actor, key.toString());
            if (!existing.isEmpty()) {
                Object[] row = existing.getFirst();
                if (!MessageDigest.isEqual(((String) row[2]).getBytes(StandardCharsets.US_ASCII), requestMac.getBytes(StandardCharsets.US_ASCII))
                        || !row[1].equals(threadId)) {
                    return Outcome.refused(AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                }
                if (!"failed".equals(row[3])) return new Outcome<>(new Sent(UUID.fromString(threadId), UUID.fromString((String) row[0]), (String) row[3], true));
                if (sender == null) return Outcome.refused(AdminException.Code.SERVICE_UNAVAILABLE);
                jdbc.update("UPDATE support_mail_message SET send_state='sending' WHERE gate_hash=? AND id=?", gate, row[0]);
                String id = (String) row[0];
                return new Outcome<>(pending(threadId, id, actor, d, text((byte[]) row[4], "message", id, "subject"),
                        text((byte[]) row[5], "message", id, "body"), context));
            }
            if (sender == null) return Outcome.refused(AdminException.Code.SERVICE_UNAVAILABLE);
            Instant now = session.serverTime();
            long retry = limit(actor, now);
            if (retry > 0) return new Outcome<>(null, AdminException.Code.RATE_LIMITED, retry);
            if (d.length > 9 && "new".equals(d[8])) {
                jdbc.update("INSERT INTO support_mail_thread (gate_hash,id,reference,correspondent_mac,correspondent_cipher,subject_cipher,key_id,created_at,"
                        + "last_message_at,last_direction,message_count,sender_verified) VALUES (?,?,?,?,?,?,?,?,?,'out',0,TRUE)", gate, threadId, d[1],
                        mac("correspondent", d[2]), seal(d[2], "thread", threadId, "correspondent"), seal(d[9], "thread", threadId, "subject"),
                        crypto.keyId(), sql(now), sql(now));
            }
            UUID messageId = UUID.randomUUID();
            jdbc.update("INSERT INTO support_mail_message (gate_hash,id,thread_id,direction,sender_account_id,request_key,request_mac,send_state,"
                    + "subject_cipher,body_cipher,key_id,occurred_at) VALUES (?,?,?,'out',?,?,?,'sending',?,?,?,?)", gate, messageId.toString(),
                    threadId, actor, key.toString(), requestMac, seal(d[3], "message", messageId.toString(), "subject"),
                    seal(d[4], "message", messageId.toString(), "body"), crypto.keyId(), sql(now));
            jdbc.update("UPDATE support_mail_thread SET last_message_at=?,last_direction='out',message_count=message_count+1 WHERE gate_hash=? AND id=?",
                    sql(now), gate, threadId);
            return new Outcome<>(pending(threadId, messageId.toString(), actor, d, d[3], d[4], context));
        }, code -> Outcome.refused(code));
        if (first.refusal() != null) throw new AdminException(first.refusal(), first.retryAfter());
        if (first.value() instanceof Sent replay) return replay;
        Pending pending = (Pending) first.value();
        String state, sentId = null;
        try {
            sentId = sender.sendForId(new EmailSender.Message(pending.to(), pending.subject(), pending.text(), pending.headers()));
            state = "sent";
        } catch (Exception notSent) { state = "failed"; }
        String finalState = state, finalId = sentId;
        tx.executeWithoutResult(status -> {
            jdbc.update("UPDATE support_mail_message SET send_state=?,sent_id_mac=? WHERE gate_hash=? AND id=?", finalState,
                    finalId == null ? null : mac("message-id", finalId), gate, pending.messageId().toString());
            admin.auditEvent(Instant.now(clock), "sent".equals(finalState) ? "SUPPORT_MAIL_SENT" : "SUPPORT_MAIL_NOT_SENT", pending.actor(),
                    "SUPPORT_MAIL", "support_mail_message", pending.messageId().toString(), "sent".equals(finalState) ? "SENT" : "PROVIDER_FAILED",
                    pending.correlation());
        });
        if (!"sent".equals(state)) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        return new Sent(pending.threadId(), pending.messageId(), state, false);
    }

    private Pending pending(String threadId, String messageId, String actor, String[] d, String subject, String body,
            PersistentAdminService.AdminContext context) {
        String reference = d[1] != null ? d[1] : jdbc.queryForObject("SELECT reference FROM support_mail_thread WHERE gate_hash=? AND id=?",
                String.class, gate, threadId);
        String text = body + "\n\nAssistance Ouimoon · " + MAILBOX + "\nRéférence de la conversation : #" + reference;
        Map<String, String> headers = new LinkedHashMap<>();
        if (d[6] != null) headers.put("In-Reply-To", d[6]);
        if (d[7] != null) headers.put("References", d[7]);
        return new Pending(UUID.fromString(threadId), UUID.fromString(messageId), actor, d[2], subject, text, headers,
                context.adminSessionId().toString());
    }

    /** Seconds before the next e-mail may leave, or 0: 40 per member, 200 in all, over the last 24 hours. */
    private long limit(String actor, Instant now) {
        Instant since = now.minus(Duration.ofHours(24));
        List<Instant> mine = jdbc.query("SELECT occurred_at FROM support_mail_message WHERE gate_hash=? AND direction='out' AND sender_account_id=? "
                + "AND occurred_at>? ORDER BY occurred_at", (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(since));
        if (mine.size() >= MEMBER_DAILY) return wait(mine.get(mine.size() - MEMBER_DAILY), now);
        List<Instant> all = jdbc.query("SELECT occurred_at FROM support_mail_message WHERE gate_hash=? AND direction='out' AND occurred_at>? "
                + "ORDER BY occurred_at", (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, sql(since));
        if (all.size() >= ALL_DAILY) return wait(all.get(all.size() - ALL_DAILY), now);
        return 0;
    }
    private static long wait(Instant oldestCounted, Instant now) {
        return Math.max(1, Duration.between(now, oldestCounted.plus(Duration.ofHours(24))).toSeconds() + 1);
    }

    // ---- Access ----

    /** Who may read the mailbox, as the reader may change it: everyone in the team for the super administrator, the members
     *  of the customer service for its chief. */
    public Access access(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            boolean superAdmin = context.allows(AdminFunction.HABILITATIONS);
            if (!managesAccess(context)) return denied(session.serverTime(), context, null, "NOT_A_GRANTOR");
            String actor = context.accountId().toString();
            var rows = jdbc.query("SELECT account_id,post,post_level,paused_at FROM admin_staff_post WHERE gate_hash=? AND account_id<>? ORDER BY assigned_at,account_id",
                    (rs, n) -> new Row(rs.getString(1), rs.getString(2), rs.getString(3), rs.getObject(4, LocalDateTime.class)), gate, actor);
            List<AccessMember> members = new ArrayList<>();
            for (Row one : rows) {
                String[] row = { one.account, one.post, one.level };
                boolean teamMember = StaffPost.SERVICE_CLIENT.name().equals(row[1]) && StaffPost.Level.MEMBRE.name().equals(row[2]);
                if (!superAdmin && !teamMember) continue;
                var grants = jdbc.query("SELECT id,granted_by,reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='SUPPORT_MAIL' "
                        + "AND revoked_at IS NULL ORDER BY granted_at,id LIMIT 1", (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) },
                        gate, row[0]);
                String[] grant = grants.isEmpty() ? null : grants.getFirst();
                boolean mine = grant != null && actor.equals(grant[1]);
                // On a break, an access can be taken back, never given.
                boolean mayChange = (one.pausedAt == null || grant != null) && (superAdmin || grant == null || (mine && CHIEF_REASON.equals(grant[2])));
                members.add(new AccessMember(UUID.fromString(row[0]), team.memberEmail(row[0]), row[1], row[2],
                        grant == null ? null : UUID.fromString(grant[0]), mine, mayChange, one.pausedAt == null ? null : instant(one.pausedAt)));
            }
            return new Outcome<>(new Access(superAdmin, members));
        }, Outcome::refused));
    }

    /** Gives the mailbox to a team member: by the super administrator, or by a chief of the customer service to its members. */
    public AccessMember grant(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            admin.lockGateShared();
            Instant now = session.serverTime();
            String actor = context.accountId().toString(), target = accountId.toString();
            boolean superAdmin = context.allows(AdminFunction.HABILITATIONS);
            if (!managesAccess(context)) return denied(now, context, target, "NOT_A_GRANTOR");
            if (actor.equals(target)) return denied(now, context, target, "SELF");
            var post = jdbc.query("SELECT post,post_level,paused_at FROM admin_staff_post WHERE gate_hash=? AND account_id=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) }, gate, target);
            if (post.isEmpty()) return Outcome.<AccessMember>refused(AdminException.Code.NOT_FOUND);
            boolean teamMember = StaffPost.SERVICE_CLIENT.name().equals(post.getFirst()[0]) && StaffPost.Level.MEMBRE.name().equals(post.getFirst()[1]);
            if (!superAdmin && !teamMember) return denied(now, context, target, "OUTSIDE_TEAM");
            // K119: a break ends when somebody who may resumes the member, never by lending the mailbox.
            if (post.getFirst()[2] != null) return Outcome.<AccessMember>refused(AdminException.Code.MEMBER_PAUSED);
            var existing = jdbc.query("SELECT id,granted_by,reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='SUPPORT_MAIL' "
                    + "AND revoked_at IS NULL FOR UPDATE", (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) }, gate, target);
            String grantId;
            boolean mine;
            if (!existing.isEmpty()) { grantId = existing.getFirst()[0]; mine = actor.equals(existing.getFirst()[1]); }
            else {
                grantId = UUID.randomUUID().toString();
                mine = true;
                admin.insertGrant(grantId, target, AdminFunction.SUPPORT_MAIL, actor, superAdmin ? FOUNDER_REASON : CHIEF_REASON, now);
                admin.auditEvent(now, "SUPPORT_MAIL_ACCESS_GIVEN", actor, superAdmin ? "HABILITATIONS" : "SERVICE_CLIENT_CHEF", "admin_grant",
                        grantId, superAdmin ? FOUNDER_REASON : CHIEF_REASON, context.adminSessionId().toString());
            }
            boolean mayChange = superAdmin || (mine && (existing.isEmpty() || CHIEF_REASON.equals(existing.getFirst()[2])));
            return new Outcome<>(new AccessMember(accountId, team.memberEmail(target), post.getFirst()[0], post.getFirst()[1],
                    UUID.fromString(grantId), mine, mayChange, null));
        }, Outcome::refused));
    }

    /** Takes the mailbox back, at once: the super administrator any grant, a chief only what he gave. */
    public void revoke(char[] token, String client, char[] adminToken, UUID grantId) {
        if (grantId == null) throw invalid();
        unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            admin.lockGateShared();
            Instant now = session.serverTime();
            String actor = context.accountId().toString();
            boolean superAdmin = context.allows(AdminFunction.HABILITATIONS);
            if (!managesAccess(context)) return denied(now, context, grantId.toString(), "NOT_A_GRANTOR");
            var rows = jdbc.query("SELECT account_id,granted_by,reason_code,revoked_at FROM admin_grant WHERE gate_hash=? AND id=? AND admin_function='SUPPORT_MAIL' FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), rs.getObject(4) }, gate, grantId.toString());
            if (rows.isEmpty()) return Outcome.<Boolean>refused(AdminException.Code.NOT_FOUND);
            Object[] row = rows.getFirst();
            if (actor.equals(row[0])) return denied(now, context, grantId.toString(), "SELF");
            // The super administrator's own grants come from his role, not from this mailbox.
            if (PersistentAdminService.SUPER_ADMIN_ALL.equals(row[2])) return denied(now, context, grantId.toString(), "SUPER_ADMIN");
            if (!superAdmin && !(CHIEF_REASON.equals(row[2]) && actor.equals(row[1]))) return denied(now, context, grantId.toString(), "NOT_GIVEN_BY_YOU");
            if (row[3] != null) return new Outcome<>(Boolean.TRUE);
            admin.endGrant(grantId.toString(), actor, "FIN_DE_MISSION", now);
            admin.auditEvent(now, "SUPPORT_MAIL_ACCESS_WITHDRAWN", actor, superAdmin ? "HABILITATIONS" : "SERVICE_CLIENT_CHEF", "admin_grant",
                    grantId.toString(), "FIN_DE_MISSION", context.adminSessionId().toString());
            // A chief who loses the mailbox no longer stands behind those he gave it to.
            admin.revokeSupportMailGivenBy((String) row[0], actor, "GRANTOR_LOST_ACCESS", now, context.adminSessionId().toString());
            return new Outcome<>(Boolean.TRUE);
        }, Outcome::refused));
    }

    /** The super administrator, or a chief of the customer service who holds the mailbox himself. */
    private boolean managesAccess(PersistentAdminService.AdminContext context) {
        if (context.allows(AdminFunction.HABILITATIONS)) return true;
        if (!context.allows(AdminFunction.SUPPORT_MAIL)) return false;
        var post = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, context.accountId().toString());
        return !post.isEmpty() && com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.POST, context.accountId().toString())
                && StaffPost.SERVICE_CLIENT.name().equals(post.getFirst()[0]) && StaffPost.Level.CHEF.name().equals(post.getFirst()[1]);
    }

    /** A refusal kept in the journal (once a minute for the same person and reason), then « not allowed ». */
    private <T> Outcome<T> denied(Instant now, PersistentAdminService.AdminContext context, String object, String reason) {
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='SUPPORT_MAIL_ACCESS_DENIED' AND actor_ref=? "
                + "AND reason_code=? AND occurred_at>?", Integer.class, context.accountId().toString(), reason, sql(now.minusSeconds(60)));
        if (recent == null || recent == 0) {
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                    + "VALUES (?,?,?,?,?,?,?,?,?)", sql(now), "SUPPORT_MAIL_ACCESS_DENIED", context.accountId().toString(), "SUPPORT_MAIL",
                    "admin_grant", object, reason, "DENIED", context.adminSessionId().toString());
        }
        return Outcome.refused(AdminException.Code.POST_NOT_ALLOWED);
    }

    // ---- Receiving ----

    /**
     * A message from the mail Worker. {@code timestamp}: Unix seconds; {@code signature}: hex HMAC-SHA256 of
     * "{timestamp}.{body}" with the shared secret. Refused without a valid, fresh, never-seen signature.
     */
    public Received receive(byte[] body, String timestamp, String signature) {
        if (inboundSecret == null) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        if (body == null || body.length == 0 || body.length > MAX_INBOUND_BYTES || timestamp == null || signature == null
                || !timestamp.matches("[0-9]{10}") || !signature.matches("[0-9a-f]{64}")) {
            throw new AdminException(AdminException.Code.NOT_AUTHORIZED);
        }
        Instant now = Instant.now(clock), sent = Instant.ofEpochSecond(Long.parseLong(timestamp));
        if (sent.isBefore(now.minus(SKEW)) || sent.isAfter(now.plus(SKEW))) throw new AdminException(AdminException.Code.NOT_AUTHORIZED);
        if (!MessageDigest.isEqual(HexFormat.of().parseHex(signature), sign(timestamp, body))) {
            throw new AdminException(AdminException.Code.NOT_AUTHORIZED);
        }
        Inbound message = Inbound.parse(body);
        String correspondent = message.correspondent();
        if (correspondent == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        String correspondentMac = mac("correspondent", correspondent);
        // Kept out of the transaction: decoding and checking the attachments.
        List<Object[]> kept = new ArrayList<>();
        int refused = message.dropped();
        for (var part : message.attachments()) {
            String type = sniff(part.content());
            if (type == null || part.content().length > MAX_ATTACHMENT_BYTES || kept.size() >= MAX_ATTACHMENTS) { refused++; continue; }
            kept.add(new Object[] { UUID.randomUUID(), part.name(), type, part.content() });
        }
        List<UUID> written = new ArrayList<>();
        int refusedParts = refused;
        try {
            return tx.execute(status -> {
                String deliveryMac = mac("signature", signature);
                try {
                    jdbc.update("INSERT INTO support_mail_delivery (gate_hash,signature_mac,correspondent_mac,received_at) VALUES (?,?,?,?)",
                            gate, deliveryMac, correspondentMac, sql(now));
                } catch (DuplicateKeyException replay) { throw new AdminException(AdminException.Code.NOT_AUTHORIZED); }
                // A signature only needs remembering beyond its 5 minutes of validity: older rows are cleared little by little.
                jdbc.update("DELETE FROM support_mail_delivery WHERE gate_hash=? AND received_at<? LIMIT 200", gate, sql(now.minus(Duration.ofDays(2))));
                if (ownDomain(correspondent)) return new Received("ignored");
                // The same message delivered twice by the Worker (same sender, same Message-ID) is kept once; without a
                // Message-ID, every delivery is a message of its own (a reminder sent again is never hidden).
                String headerMac = message.messageId() != null ? mac("header", correspondentMac, message.messageId()) : mac("header", deliveryMac);
                Integer seen = jdbc.queryForObject("SELECT COUNT(*) FROM support_mail_message WHERE gate_hash=? AND header_mac=?", Integer.class, gate, headerMac);
                if (seen != null && seen > 0) return new Received("duplicate");
                Integer fromSender = jdbc.queryForObject("SELECT COUNT(*) FROM support_mail_delivery WHERE gate_hash=? AND correspondent_mac=? AND received_at>?",
                        Integer.class, gate, correspondentMac, sql(now.minus(Duration.ofHours(1))));
                Integer fromAll = jdbc.queryForObject("SELECT COUNT(*) FROM support_mail_delivery WHERE gate_hash=? AND received_at>?",
                        Integer.class, gate, sql(now.minus(Duration.ofHours(1))));
                if ((fromSender != null && fromSender > SENDER_HOURLY) || (fromAll != null && fromAll > ALL_HOURLY)) {
                    // The delivery stays counted (so a flood stays limited); the founder's mailbox already holds the copy.
                    admin.auditEvent(now, "SUPPORT_MAIL_LIMITED", null, "SUPPORT_MAIL_WORKER", "support_mail_delivery", deliveryMac, "TOO_MANY", null);
                    return new Received("limited");
                }
                String threadId = findThread(message, correspondentMac);
                String subject = message.subject().isEmpty() ? "(sans objet)" : message.subject();
                if (threadId == null) {
                    threadId = UUID.randomUUID().toString();
                    jdbc.update("INSERT INTO support_mail_thread (gate_hash,id,reference,correspondent_mac,correspondent_cipher,subject_cipher,key_id,created_at,"
                            + "last_message_at,last_direction,message_count,sender_verified) VALUES (?,?,?,?,?,?,?,?,?,'in',0,FALSE)", gate, threadId,
                            newReference(), correspondentMac,
                            seal(correspondent, "thread", threadId, "correspondent"),
                            seal(REFERENCE_TAG.matcher(subject).replaceAll("").strip().isEmpty() ? subject : REFERENCE_TAG.matcher(subject).replaceAll("").strip(),
                                    "thread", threadId, "subject"), crypto.keyId(), sql(now), sql(now));
                }
                String messageId = UUID.randomUUID().toString();
                jdbc.update("INSERT INTO support_mail_message (gate_hash,id,thread_id,direction,header_mac,message_id_cipher,subject_cipher,body_cipher,key_id,"
                        + "refused_attachments,sender_verified,occurred_at) VALUES (?,?,?,'in',?,?,?,?,?,?,?,?)", gate, messageId, threadId, headerMac,
                        message.messageId() == null ? null : seal(message.messageId(), "message", messageId, "message-id"),
                        seal(subject, "message", messageId, "subject"), seal(message.shownText(), "message", messageId, "body"), crypto.keyId(),
                        Math.min(refusedParts, 100), message.authenticated(), sql(now));
                for (int position = 0; position < kept.size(); position++) {
                    Object[] part = kept.get(position);
                    UUID id = (UUID) part[0];
                    files.write(id, (byte[]) part[3]);
                    written.add(id);
                    jdbc.update("INSERT INTO support_mail_attachment (gate_hash,id,message_id,file_name_cipher,content_type,byte_size,position,created_at) "
                            + "VALUES (?,?,?,?,?,?,?,?)", gate, id.toString(), messageId, seal((String) part[1], "attachment", id.toString(), "name"), part[2],
                            ((byte[]) part[3]).length, position, sql(now));
                }
                jdbc.update("UPDATE support_mail_thread SET last_message_at=?,last_direction='in',message_count=message_count+1,"
                        + "sender_verified=(sender_verified OR ?) WHERE gate_hash=? AND id=?", sql(now), message.authenticated(), gate, threadId);
                admin.auditEvent(now, "SUPPORT_MAIL_RECEIVED", null, "SUPPORT_MAIL_WORKER", "support_mail_message", messageId,
                        refusedParts > 0 ? "ATTACHMENTS_REFUSED" : "RECEIVED", null);
                return new Received("stored");
            });
        } catch (RuntimeException failure) {
            for (UUID id : written) files.deleteQuietly(id);
            throw failure;
        } finally {
            for (Object[] part : kept) java.util.Arrays.fill((byte[]) part[3], (byte) 0);
        }
    }

    /** The conversation this message answers: same correspondent, and our Message-ID quoted or our reference in the subject. */
    private String findThread(Inbound message, String correspondentMac) {
        for (String quoted : message.quotedIds()) {
            var rows = jdbc.query("SELECT t.id FROM support_mail_message m JOIN support_mail_thread t ON t.gate_hash=m.gate_hash AND t.id=m.thread_id "
                    + "WHERE m.gate_hash=? AND m.sent_id_mac=? AND t.correspondent_mac=? LIMIT 1", (rs, n) -> rs.getString(1), gate, mac("message-id", quoted), correspondentMac);
            if (!rows.isEmpty()) return rows.getFirst();
        }
        var tag = REFERENCE_TAG.matcher(message.subject());
        while (tag.find()) {
            var rows = jdbc.query("SELECT id FROM support_mail_thread WHERE gate_hash=? AND reference=? AND correspondent_mac=?",
                    (rs, n) -> rs.getString(1), gate, tag.group(1), correspondentMac);
            if (!rows.isEmpty()) return rows.getFirst();
        }
        return null;
    }

    byte[] sign(String timestamp, byte[] body) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(inboundSecret, "HmacSHA256"));
            mac.update((timestamp + ".").getBytes(StandardCharsets.US_ASCII));
            return mac.doFinal(body);
        } catch (java.security.GeneralSecurityException impossible) { throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE); }
    }

    /** What the Worker posts, read strictly; the HTML only serves to make a text when the message has none. */
    record Inbound(String envelopeFrom, String headerFrom, String replyTo, String subject, String messageId, List<String> quotedIds,
            String text, List<Part> attachments, int dropped, boolean authenticated) {
        record Part(String name, byte[] content) { }

        static Inbound parse(byte[] body) {
            JsonNode root;
            try { root = JSON.readTree(body); } catch (RuntimeException invalid) { throw new AdminException(AdminException.Code.INVALID_REQUEST); }
            if (root == null || !root.isObject()) throw new AdminException(AdminException.Code.INVALID_REQUEST);
            for (var name : root.propertyNames()) {
                if (!List.of("from", "headerFrom", "replyTo", "subject", "messageId", "inReplyTo", "references", "text", "html",
                        "attachments", "dropped", "authenticated").contains(name)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
            }
            String text = string(root, "text", 2_000_000);
            if (text == null || text.isBlank()) text = htmlToText(string(root, "html", 4_000_000));
            List<String> quoted = new ArrayList<>();
            for (String field : List.of("inReplyTo", "references")) {
                String value = string(root, field, 20_000);
                if (value == null) continue;
                var ids = MESSAGE_IDS.matcher(value);
                while (ids.find() && quoted.size() < 20) quoted.add(ids.group());
            }
            String messageId = string(root, "messageId", 1000);
            if (messageId != null && !messageId.strip().matches(EmailSender.Message.MESSAGE_ID)) messageId = null;
            List<Part> parts = new ArrayList<>();
            JsonNode list = root.get("attachments");
            int dropped = root.has("dropped") && root.get("dropped").canConvertToInt() ? Math.max(0, Math.min(100, root.get("dropped").asInt())) : 0;
            if (list != null && !list.isNull()) {
                if (!list.isArray() || list.size() > 50) throw new AdminException(AdminException.Code.INVALID_REQUEST);
                for (JsonNode item : list) {
                    String data = item.isObject() ? string(item, "content", MAX_INBOUND_BYTES) : null;
                    if (data == null) { dropped++; continue; }
                    byte[] content;
                    try { content = Base64.getDecoder().decode(data); } catch (IllegalArgumentException invalid) { dropped++; continue; }
                    parts.add(new Part(fileName(string(item, "filename", 1000)), content));
                }
            }
            return new Inbound(address(string(root, "from", 400)), address(string(root, "headerFrom", 400)), address(string(root, "replyTo", 400)),
                    SupportMailbox.subject(string(root, "subject", 2000)), messageId == null ? null : messageId.strip(), quoted, clean(text), parts, dropped,
                    root.has("authenticated") && root.get("authenticated").isBoolean() && root.get("authenticated").asBoolean());
        }

        /**
         * Where an answer goes: the From of the message, else the envelope's sender; never the Reply-To, which anyone may
         * set to a third person's address so that Ouimoon writes to them (review of 13 December 2026).
         */
        String correspondent() { return headerFrom != null ? headerFrom : envelopeFrom; }

        /** The text kept, with a note when the sender asked for answers at another address (which is not used). */
        String shownText() {
            String to = correspondent();
            if (replyTo == null || replyTo.equals(to)) return text;
            return "[L’expéditeur demande une réponse à " + replyTo + ". La réponse de Ouimoon part vers " + to + ".]\n\n" + text;
        }

        private static String string(JsonNode node, String name, int max) {
            JsonNode value = node.get(name);
            if (value == null || value.isNull()) return null;
            if (!value.isString() || value.asString().length() > max) throw new AdminException(AdminException.Code.INVALID_REQUEST);
            return value.asString();
        }
        private static String address(String value) {
            if (value == null) return null;
            try { return EmailAddress.normalize(value); } catch (RuntimeException unusable) { return null; }
        }
    }

    // ---- Text ----

    /** An address of Ouimoon's own domain: the mailbox never writes to it, and a message from it is not kept. */
    static boolean ownDomain(String address) {
        if (address == null) return false;
        String a = address.toLowerCase(java.util.Locale.ROOT);
        return a.endsWith("@ouimoon.com") || a.endsWith(".ouimoon.com");
    }

    /** A subject on one line: control characters become spaces, spaces are collapsed, 200 characters at most. */
    static String subject(String value) {
        if (value == null) return "";
        String line = value.replaceAll("[\\p{Cntrl}\\u0080-\\u009f\\u2028\\u2029]", " ").replaceAll(INVISIBLE, "").replaceAll("\\s+", " ").strip();
        return line.length() > 200 ? line.substring(0, 200) : line;
    }

    /** A message body as plain text: line ends unified, control characters removed (tab and line end kept), 100 000 at most. */
    static String clean(String value) {
        if (value == null) return "";
        String text = value.replace("\r\n", "\n").replace('\r', '\n').replaceAll("[\\p{Cntrl}\\u0080-\\u009f&&[^\\n\\t]]", "")
                .replaceAll(INVISIBLE, "");
        return text.length() > MAX_STORED_TEXT ? text.substring(0, MAX_STORED_TEXT) + "\n[…message raccourci]" : text;
    }

    /** What a member types: 1 to 10 000 characters, plain text. */
    private static String body(String value) {
        if (value == null) throw invalid();
        String text = clean(value).strip();
        if (text.isEmpty() || text.length() > MAX_TEXT) throw invalid();
        return text;
    }

    /** The text of an HTML-only message: scripts, styles and tags removed, the common entities decoded. Never shown as HTML. */
    static String htmlToText(String html) {
        if (html == null) return "";
        String text = html.replaceAll("(?is)<(script|style|head|title)\\b.*?</\\1\\s*>", " ")
                .replaceAll("(?is)<!--.*?-->", " ")
                .replaceAll("(?i)<br\\s*/?>", "\n")
                .replaceAll("(?i)</(p|div|tr|li|h[1-6]|table|blockquote)\\s*>", "\n")
                .replaceAll("<[^>]*>", "");
        StringBuilder out = new StringBuilder();
        var entity = Pattern.compile("&(#[0-9]{1,7}|#x[0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});").matcher(text);
        while (entity.find()) {
            String name = entity.group(1), replacement;
            if (name.startsWith("#x") || name.startsWith("#X")) replacement = codePoint(Integer.parseInt(name.substring(2), 16));
            else if (name.startsWith("#")) replacement = codePoint(Integer.parseInt(name.substring(1)));
            else replacement = switch (name) {
                case "amp" -> "&"; case "lt" -> "<"; case "gt" -> ">"; case "quot" -> "\""; case "apos" -> "'"; case "nbsp" -> " ";
                case "eacute" -> "é"; case "egrave" -> "è"; case "agrave" -> "à"; case "ccedil" -> "ç"; case "ecirc" -> "ê";
                default -> entity.group();
            };
            entity.appendReplacement(out, java.util.regex.Matcher.quoteReplacement(replacement));
        }
        entity.appendTail(out);
        return out.toString().replaceAll("[ \\t]+\\n", "\n").replaceAll("\\n{3,}", "\n\n").strip();
    }
    private static String codePoint(int value) {
        return value > 0 && value <= 0x10FFFF && !(value >= 0xD800 && value <= 0xDFFF) ? new String(Character.toChars(value)) : "";
    }

    /** A file name to show: letters, digits, dot, dash, underscore and space only, 80 characters at most. */
    static String fileName(String value) {
        if (value == null) return "piece";
        String name = value.replaceAll("[^A-Za-z0-9._ -]", "_").replaceAll("_+", "_").strip();
        if (name.isEmpty() || name.chars().allMatch(c -> c == '.' || c == '_')) return "piece";
        return name.length() > 80 ? name.substring(name.length() - 80) : name;
    }

    /** The type of a file from its first bytes (JPEG, PNG, WebP, PDF), whatever its name says; null for anything else. */
    static String sniff(byte[] b) {
        if (b == null) return null;
        if (b.length >= 3 && (b[0] & 0xff) == 0xFF && (b[1] & 0xff) == 0xD8 && (b[2] & 0xff) == 0xFF) return "image/jpeg";
        if (b.length >= 8 && (b[0] & 0xff) == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G' && b[4] == 0x0D && b[5] == 0x0A
                && b[6] == 0x1A && b[7] == 0x0A) return "image/png";
        if (b.length >= 12 && b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' && b[8] == 'W' && b[9] == 'E' && b[10] == 'B'
                && b[11] == 'P') return "image/webp";
        if (b.length >= 5 && b[0] == '%' && b[1] == 'P' && b[2] == 'D' && b[3] == 'F' && b[4] == '-') return "application/pdf";
        return null;
    }
    static String extension(String type) {
        return switch (type) { case "image/jpeg" -> ".jpg"; case "image/png" -> ".png"; case "image/webp" -> ".webp"; default -> ".pdf"; };
    }

    // ---- Helpers ----

    private String newReference() {
        for (int attempt = 0; attempt < 10; attempt++) {
            StringBuilder reference = new StringBuilder();
            for (int i = 0; i < 8; i++) reference.append(ALPHABET.charAt(random.nextInt(ALPHABET.length())));
            Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM support_mail_thread WHERE gate_hash=? AND reference=?", Integer.class, gate,
                    reference.toString());
            if (taken == null || taken == 0) return reference.toString();
        }
        throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
    }

    /** Who sent an answer, as the team sees them: the address they were invited with, or their role. */
    private String label(String account) {
        String email = team.memberEmail(account);
        if (email != null) return email;
        return admin.functionsOf(account).contains(AdminFunction.HABILITATIONS) ? "Super administrateur" : "Ancien membre de l’équipe";
    }

    private void auditOnce(Instant now, String event, PersistentAdminService.AdminContext context, String type, String ref, Duration window) {
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? AND object_ref=? AND occurred_at>?",
                Integer.class, event, context.accountId().toString(), ref, sql(now.minus(window)));
        if (recent == null || recent == 0) {
            admin.auditEvent(now, event, context.accountId().toString(), "SUPPORT_MAIL", type, ref, "READ", context.adminSessionId().toString());
        }
    }

    private String mac(String purpose, String... values) {
        try { return crypto.requestMac("support-mail", purpose, String.join("\u0000", values)); }
        catch (RuntimeException unavailable) { throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE); }
    }
    private byte[] seal(String value, String table, String id, String field) {
        byte[] plain = value.getBytes(StandardCharsets.UTF_8);
        try { return crypto.encrypt(plain, ProfileCrypto.aad("support-mail-v1", gate, table, id, field, crypto.keyId())); }
        catch (RuntimeException unavailable) { throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE); }
        finally { java.util.Arrays.fill(plain, (byte) 0); }
    }
    private String text(byte[] sealed, String table, String id, String field) {
        if (sealed == null) return "";
        try {
            byte[] plain = crypto.decrypt(sealed, ProfileCrypto.aad("support-mail-v1", gate, table, id, field, crypto.keyId()));
            try { return new String(plain, StandardCharsets.UTF_8); } finally { java.util.Arrays.fill(plain, (byte) 0); }
        } catch (RuntimeException unreadable) { return "[illisible]"; }
    }
    private Thread thread(java.sql.ResultSet rs) throws java.sql.SQLException {
        String id = rs.getString("id");
        return new Thread(UUID.fromString(id), rs.getString("reference"), text(rs.getBytes("correspondent_cipher"), "thread", id, "correspondent"),
                text(rs.getBytes("subject_cipher"), "thread", id, "subject"), instant(rs.getObject("last_message_at", LocalDateTime.class)),
                rs.getString("last_direction"), rs.getInt("message_count"), rs.getBoolean("sender_verified"));
    }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal(), outcome.retryAfter());
        return outcome.value();
    }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }

    @Override public String toString() { return "SupportMailbox[REDACTED]"; }
}
