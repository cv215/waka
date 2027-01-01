package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.application.CameroonMobilePhoneFormat;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.profile.ProfileException;
import com.waka.identity.session.PersistentSessionService;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K100 (founder, 26 December 2026): « demande le numero actuel de préférence le numero whatsapp actif pour une eventuel
 * relance ». By form: everyone, when the account is created; required for the new ones; read by « toi et les dossiers ».
 * <ul>
 *   <li>The person gives and changes their own number only. Encrypted, never in a log, never an identifier: it opens no
 *   account, receives no money and proves nothing.</li>
 *   <li>A driver's file sent for the first time needs it; whoever sent one before is never stopped.</li>
 *   <li>The team (ADMISSION) reads one number at a time, on a press, each reading in the journal: an examiner those of the
 *   files he may open, {@value #DAILY_NUMBERS} people a day; the founder, his deputy and the chief examiner everybody's.
 *   Nobody but the founder reads the number of a member of the team.</li>
 *   <li>K118 (1 January 2027): the assistance reads the number of a client who does not say whether they arrived, as long as
 *   the ride waits for them, with the same daily limit and the same journal; the server may write to it itself.</li>
 * </ul>
 */
public final class ContactNumbers {
    public static final int DAILY_NUMBERS = 60, DAILY_CHANGES = 10;
    /** E.164; a Cameroonian one is a mobile. */
    private static final Pattern NUMBER = Pattern.compile("\\+[1-9][0-9]{7,14}");

    /** {@code required}: a new account that gave none. {@code whatsapp}: null without a number. */
    public record View(String number, Boolean whatsapp, boolean required) {
        @Override public String toString() { return "View[REDACTED]"; }
    }
    /** {@code number}: null when the person gave none, or when it cannot be read. */
    public record Shown(String number, Boolean whatsapp, Instant givenAt) {
        @Override public String toString() { return "Shown[REDACTED]"; }
    }
    private record Kept(String number, boolean whatsapp, Instant givenAt) { }
    private record Out<T>(T value, AdmissionException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto vault;
    private final String gate;

    public ContactNumbers(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, ProfileCrypto vault) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.vault = Objects.requireNonNull(vault);
        this.gate = sessions.identityGateHash();
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("CONTACT_NUMBERS_MISMATCH");
        if (vault.reusesSessionKey(sessions)) throw new IllegalArgumentException("CONTACT_NUMBERS_KEY_REUSE");
    }

    // ---- The person ----

    public View mine(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> view(session.accountId().toString()));
    }

    /** The number as typed or already whole; kept in the one form E.164. {@value #DAILY_CHANGES} changes a day. */
    public View give(char[] token, String client, String number, boolean whatsapp) {
        String whole = normalized(number);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            LocalDate today = LocalDate.ofInstant(now, PersistentDriverApplicationService.CAMEROON);
            var counted = jdbc.query("SELECT changed_on,changes FROM contact_number WHERE gate_hash=? AND account_id=? FOR UPDATE",
                    (rs, n) -> today.equals(rs.getObject(1, LocalDate.class)) ? rs.getInt(2) : 0, gate, actor);
            int changes = counted.isEmpty() ? 0 : counted.getFirst();
            if (changes >= DAILY_CHANGES) return new Out<View>(null, AdmissionException.Code.TOO_MANY_REQUESTS);
            byte[] cipher = vault.encrypt(whole.getBytes(StandardCharsets.US_ASCII), aad(actor));
            jdbc.update("INSERT INTO contact_number (gate_hash,account_id,key_id,number_cipher,whatsapp,given_at,changed_on,changes) VALUES (?,?,?,?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE key_id=VALUES(key_id),number_cipher=VALUES(number_cipher),whatsapp=VALUES(whatsapp),given_at=VALUES(given_at),"
                    + "changed_on=VALUES(changed_on),changes=VALUES(changes)", gate, actor, vault.keyId(), cipher, whatsapp ? 1 : 0, sql(now), today, changes + 1);
            return new Out<>(new View(whole, whatsapp, false), null);
        }));
    }

    /** « +237 6 50 00 00 00 », « 650000000 », « 0033 6 12 34 56 78 »: one form, or refused. */
    static String normalized(String input) {
        if (input == null || input.length() > CameroonMobilePhoneFormat.MAX_INPUT_LENGTH) throw invalid();
        String compact = input.replaceAll("[ \\u00a0\\u202f().-]", "");
        if (compact.startsWith("00")) compact = "+" + compact.substring(2);
        if (compact.startsWith("+") && !compact.startsWith("+237")) {
            if (!NUMBER.matcher(compact).matches()) throw invalid();
            return compact;
        }
        try { return CameroonMobilePhoneFormat.normalize(compact); }
        catch (IllegalArgumentException wrong) { throw invalid(); }
    }

    /** In the sending of a file, in its transaction: a first sending waits for the number. */
    boolean missingForFirstSending(UUID account) {
        String id = account.toString();
        Integer given = jdbc.queryForObject("SELECT COUNT(*) FROM contact_number WHERE gate_hash=? AND account_id=?", Integer.class, gate, id);
        if (given != null && given > 0) return false;
        Integer sent = jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND submitted_at IS NOT NULL",
                Integer.class, gate, id);
        return sent == null || sent == 0;
    }

    private View view(String account) {
        Kept kept = kept(account);
        if (kept != null) return new View(kept.number, kept.whatsapp, false);
        Integer fresh = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account a JOIN contact_number_rule r ON r.id=1 AND a.created_at>=r.since "
                + "LEFT JOIN contact_number c ON c.gate_hash=a.gate_hash AND c.account_id=a.id WHERE a.gate_hash=? AND a.id=? AND c.account_id IS NULL",
                Integer.class, gate, account);
        return new View(null, null, fresh != null && fresh > 0);
    }

    // ---- The team ----

    /** The number of the person whose file is examined: exactly the files this agent may open. */
    public Shown ofApplication(char[] token, String client, char[] adminToken, UUID applicationId) {
        if (applicationId == null) throw invalid();
        return shown(token, client, adminToken, context -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            var rows = jdbc.queryForList("SELECT d.account_id FROM driver_application d JOIN identity_account a ON a.gate_hash=d.gate_hash AND a.id=d.account_id "
                    + "AND a.status IN ('ACTIVE','DISABLED') WHERE d.gate_hash=? AND d.id=?" + (founder ? "" : " AND d.state<>'draft'"), String.class,
                    gate, applicationId.toString());
            return rows.isEmpty() ? null : rows.getFirst();
        });
    }

    /** From a person's sheet: a driver's for every examiner, anybody's for the founder, his deputy and the chief examiner. */
    public Shown ofPerson(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw invalid();
        return shown(token, client, adminToken, context -> {
            boolean everybody = ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.EXAMINER;
            var rows = jdbc.queryForList("SELECT a.id FROM identity_account a WHERE a.gate_hash=? AND a.id=? AND a.status IN ('ACTIVE','DISABLED')"
                    + (everybody ? "" : " AND EXISTS (SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id AND d.state<>'draft')"),
                    String.class, gate, accountId.toString());
            return rows.isEmpty() ? null : rows.getFirst();
        });
    }

    private Shown shown(char[] token, String client, char[] adminToken, java.util.function.Function<PersistentAdminService.AdminContext, String> whose) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            return readLocked(context, whose.apply(context), "ADMISSION", "FOLLOW_UP", session.serverTime());
        }, code -> new Out<Shown>(null, switch (code) {
            case NOT_AUTHORIZED -> AdmissionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> AdmissionException.Code.INVALID_ADMIN_SESSION;
            default -> AdmissionException.Code.SERVICE_UNAVAILABLE;
        })));
    }

    private Out<Shown> readLocked(PersistentAdminService.AdminContext context, String account, String scope, String reason, Instant at) {
        Instant now = at.truncatedTo(ChronoUnit.MICROS);
        boolean founder = context.allows(AdminFunction.HABILITATIONS);
        String agent = context.accountId().toString();
        // The number of a colleague is for the founder alone, like his sheet.
        if (account == null || (!founder && ofTheTeam(account))) return new Out<>(null, AdmissionException.Code.NOT_FOUND);
        if (!founder && !DailyReadings.counted(jdbc, gate, agent, "number", account, DAILY_NUMBERS, now)) {
            return new Out<>(null, AdmissionException.Code.TOO_MANY_REQUESTS);
        }
        Kept kept = kept(account);
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), "CONTACT_NUMBER_READ", agent, scope, "identity_account", account, kept == null ? "NONE_GIVEN" : reason, "GRANTED",
                context.adminSessionId().toString());
        return new Out<>(kept == null ? new Shown(null, null, null) : new Shown(kept.number, kept.whatsapp, kept.givenAt), null);
    }

    /**
     * K118, inside the transaction of the assistance's own request, which has already checked that this client's ride waits for
     * them: refused as NOT_FOUND (a colleague) or TOO_MANY_REQUESTS, otherwise read and written to the journal.
     */
    public Shown ofSilentClientLocked(PersistentAdminService.AdminContext context, UUID clientAccount, Instant now) {
        Out<Shown> read = readLocked(context, clientAccount.toString(), "ASSISTANCE", "SILENT_ARRIVAL", now);
        if (read.refusal != null) throw new AdminException(read.refusal == AdmissionException.Code.TOO_MANY_REQUESTS
                ? AdminException.Code.TOO_MANY_REQUESTS : AdminException.Code.NOT_FOUND);
        return read.value;
    }

    /** K118, for the server itself, never an answer to anybody: the WhatsApp number of an active account; null without one. */
    public String whatsappOf(UUID account) {
        Integer active = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", Integer.class,
                gate, account.toString());
        Kept kept = active == null || active == 0 ? null : kept(account.toString());
        return kept == null || !kept.whatsapp ? null : kept.number;
    }

    /** The client of a ride {@code r} works for Ouimoon: their number is for the founder alone. */
    public static final String CLIENT_OF_THE_TEAM = "(EXISTS (SELECT 1 FROM admin_grant g WHERE g.gate_hash=r.gate_hash AND g.account_id=r.client_account_id "
            + "AND g.revoked_at IS NULL) OR EXISTS (SELECT 1 FROM admin_staff_post p WHERE p.gate_hash=r.gate_hash AND p.account_id=r.client_account_id))";

    private boolean ofTheTeam(String account) {
        Integer found = jdbc.queryForObject("SELECT (SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL)"
                + "+(SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND account_id=?)", Integer.class, gate, account, gate, account);
        return found == null || found > 0;
    }

    /** Null without a number; one that no longer decrypts is asked for again rather than guessed. */
    private Kept kept(String account) {
        var rows = jdbc.query("SELECT number_cipher,whatsapp,given_at,key_id FROM contact_number WHERE gate_hash=? AND account_id=?", (rs, n) -> {
            try {
                if (!vault.keyId().equals(rs.getString(4))) return new Kept(null, false, null);
                return new Kept(new String(vault.decrypt(rs.getBytes(1), aad(account)), StandardCharsets.US_ASCII), rs.getBoolean(2),
                        rs.getObject(3, LocalDateTime.class).toInstant(ZoneOffset.UTC));
            } catch (ProfileException altered) { return new Kept(null, false, null); }
        }, gate, account);
        return rows.isEmpty() || rows.getFirst().number == null ? null : rows.getFirst();
    }

    private byte[] aad(String account) { return ProfileCrypto.aad("contact-number-v1", gate, account); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdmissionException(out.refusal);
        return out.value;
    }
    private static AdmissionException invalid() { return new AdmissionException(AdmissionException.Code.INVALID_REQUEST); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ContactNumbers[REDACTED]"; }
}
