package com.waka.identity.session;

import com.waka.finance.MoneySeals;
import com.waka.identity.application.CameroonMobilePhoneFormat;
import com.waka.identity.email.EmailAddress;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.profile.ProfileCrypto;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * K41 (founder, 4 December 2026): an account opens with an e-mail address and a password, or with Google. Since the
 * founder's decision of 4 December 2026 (« plus de code, vérification plus tard ») the account opens at once, its
 * address not yet verified; a code sent by e-mail lets a forgotten password be replaced and sets the withdrawal number,
 * and either of them verifies the address. An unverified address never opens the administration, and a Google sign-in
 * on an account whose address was never verified takes that account over (its password and other sessions end), so
 * that nobody can hold an account under someone else's address.
 * <ul>
 *   <li>Answers never say whether an address has an account: a sign-up for a used address sends a "you already have an
 *   account" e-mail, a reset for an unknown address sends nothing, and both answer like a normal request.</li>
 *   <li>Codes: 6 digits, 15 minutes, 5 tries, 5 codes per address per hour; only a keyed hash is kept.</li>
 *   <li>Passwords: a slow salted hash only; 10 failed sign-ins in 15 minutes lock that address for the rest of the
 *   window; a new password ends every open session of the account.</li>
 *   <li>Google: a verified Google address opens the account of the same address, and is kept for a new account.</li>
 * </ul>
 * Each change runs under the same gate as the sessions; e-mails leave after the commit.
 */
public final class EmailAccounts {
    public record Policy(Duration codeLifetime, int maxAttempts, int codesPerHour, int failuresPerWindow, Duration failureWindow) {
        public Policy {
            if (codeLifetime.isNegative() || codeLifetime.isZero() || maxAttempts < 1 || maxAttempts > 10 || codesPerHour < 1
                    || failuresPerWindow < 1 || failureWindow.isNegative() || failureWindow.isZero()) throw new IllegalArgumentException("EMAIL_POLICY");
        }
        public static Policy standard() { return new Policy(Duration.ofMinutes(15), 5, 5, 10, Duration.ofMinutes(15)); }
    }

    /**
     * Simulation of 5 December 2026 (E8): the code and request e-mails the whole service sends, at most this many per
     * hour and per day, whatever the devices and network addresses (Cloudflare bills past 3 000 a month). Reminders
     * keep their own daily ceiling; the notices that follow a code already sent are not counted.
     */
    // Kept low until the founder approves a higher sending cost (5 Dec 2026): at most ~30 000 e-mails a month under attack.
    // Security review M1 (6 Dec 2026): 10 % of it kept for deletion codes, 10 % of the hour at most per address (EmailBudget).
    public static final int EMAILS_PER_HOUR = 200, EMAILS_PER_DAY = 1_000;

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final SessionCrypto crypto;
    private final ProfileCrypto vault;
    private final PasswordHasher passwords;
    private final EmailSender sender;
    private final Policy policy;
    private final SecureRandom random;
    private final String gate;
    private final AccountDeletions deletions;
    private final EmailBudget sending;
    /** The wrong tries of each code, counted here too: erasing them in the database does not allow more of them. */
    private final RateWindows tries;
    /** The founder's own address (its keyed hash), which opens the administration; null when it is not set. */
    private final String founderMac;

    /** @param sender null when no e-mail service is configured: every operation that sends a code answers 503 */
    public EmailAccounts(PersistentSessionService sessions, ProfileCrypto vault, PasswordHasher passwords, EmailSender sender,
            Policy policy, SecureRandom random) {
        this(sessions, vault, passwords, sender, policy, random,
                EmailBudget.standard(() -> Objects.requireNonNull(sessions).currentTime().toEpochMilli()));
    }

    /** @param sending the service's e-mail budget, on the same clock as the sessions */
    public EmailAccounts(PersistentSessionService sessions, ProfileCrypto vault, PasswordHasher passwords, EmailSender sender,
            Policy policy, SecureRandom random, EmailBudget sending) {
        this(sessions, vault, passwords, sender, policy, random, sending, null);
    }

    /** @param founderEmail the address that opens the administration (K81: no account takes it or leaves it), or null */
    public EmailAccounts(PersistentSessionService sessions, ProfileCrypto vault, PasswordHasher passwords, EmailSender sender,
            Policy policy, SecureRandom random, EmailBudget sending, String founderEmail) {
        this.sending = Objects.requireNonNull(sending);
        this.sessions = Objects.requireNonNull(sessions);
        this.vault = Objects.requireNonNull(vault);
        if (vault.reusesSessionKey(sessions)) throw new IllegalArgumentException("EMAIL_KEYS_REUSED");
        this.passwords = Objects.requireNonNull(passwords);
        this.sender = sender;
        this.policy = Objects.requireNonNull(policy);
        this.tries = new RateWindows(() -> sessions.currentTime().toEpochMilli(), new RateWindows.Window(policy.maxAttempts(), Duration.ofDays(1)));
        this.random = Objects.requireNonNull(random);
        this.jdbc = sessions.jdbcTemplate();
        this.crypto = sessions.sessionCrypto();
        this.gate = sessions.identityGateHash();
        this.deletions = new AccountDeletions(sessions, this::tellClosing);
        this.founderMac = founderEmail == null || founderEmail.isBlank() ? null : crypto.emailHash(EmailAddress.normalize(founderEmail));
    }

    public boolean sending() { return sender != null; }

    /** The deletions of the same accounts, for the erasure rounds and the privacy agents. */
    public AccountDeletions deletions() { return deletions; }

    /**
     * K45: a reminder to the account's address, only when that address is verified (an unverified address may belong
     * to someone else) and the account is active. False when nothing left: no service, no verified address, or the
     * service refused. Nothing about the address reaches a log or an exception.
     */
    public boolean sendReminder(UUID accountId, String subject, String text, java.util.Map<String, String> headers) {
        if (sender == null || accountId == null) return false;
        var rows = jdbc.query("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' AND email_verified_at IS NOT NULL",
                (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, accountId.toString());
        if (rows.isEmpty() || rows.getFirst()[1] == null) return false;
        String address;
        try { address = decrypt((byte[]) rows.getFirst()[1], (String) rows.getFirst()[0]); }
        catch (RuntimeException unreadable) { return false; }
        try {
            sender.send(new EmailSender.Message(address, subject, text, headers));
            return true;
        } catch (Exception notSent) {
            return false;
        }
    }

    /** K90: whether the ordinary e-mails of the hour and of the day still have room (nothing is counted). */
    public boolean reminderRoom() { return !sending.usage().reached(); }

    /** K90: as {@link #sendReminder}, counted in the service-wide budget among the ordinary e-mails; over it, nothing leaves. */
    public boolean sendCountedReminder(UUID accountId, String subject, String text, java.util.Map<String, String> headers) {
        EmailBudget.Ticket ticket = sending.take(null, EmailBudget.Use.ORDINARY);
        if (!ticket.counted()) return false;
        boolean sent = false;
        try { return sent = sendReminder(accountId, subject, text, headers); }
        finally { if (!sent) sending.release(ticket); }
    }

    /** To an address of the server's own settings, never one given by a request. */
    public boolean sendTo(String address, String subject, String text) {
        if (sender == null || address == null) return false;
        try {
            sender.send(new EmailSender.Message(address, subject, text));
            return true;
        } catch (Exception notSent) { return false; }
    }

    /**
     * The address of an active account, verified or not, for the founder's own alerts only (decision of 6 December 2026:
     * the e-mail telling him who raised the e-mail budget names that member by address). Null when there is none or it
     * cannot be read. No route returns it and it never reaches a log or an exception.
     */
    public String addressOf(UUID accountId) {
        if (accountId == null) return null;
        var rows = jdbc.query("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'",
                (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, accountId.toString());
        if (rows.isEmpty() || rows.getFirst()[1] == null) return null;
        try { return decrypt((byte[]) rows.getFirst()[1], (String) rows.getFirst()[0]); }
        catch (RuntimeException unreadable) { return null; }
    }

    /**
     * Founder, 21 December 2026 (« Personnes » of the administration): the addresses of these accounts, open or suspended,
     * read together inside the caller's transaction. An account without an address, closed, erased, or whose address cannot
     * be read is absent. Who may read them is decided by PeopleDirectory; they never reach a log or an exception.
     */
    public Map<UUID, String> addressesForReading(Collection<UUID> accounts) {
        Map<UUID, String> addresses = new HashMap<>();
        if (accounts.isEmpty()) return addresses;
        List<Object> arguments = new ArrayList<>(List.of(gate));
        accounts.forEach(account -> arguments.add(account.toString()));
        jdbc.query("SELECT id,email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND status IN ('ACTIVE','DISABLED') "
                + "AND email_cipher IS NOT NULL AND id IN (" + String.join(",", Collections.nCopies(accounts.size(), "?")) + ")", rs -> {
            try { addresses.put(UUID.fromString(rs.getString(1)), decrypt(rs.getBytes(3), rs.getString(2))); }
            catch (RuntimeException unreadable) { /* one address altered never hides the others */ }
        }, arguments.toArray());
        return addresses;
    }

    // ---- Sign-up ----

    /**
     * Opens the account at once with its address (not yet verified) and password, and its first session. A used
     * address is refused (409): the person signs in or asks for a new password. Five openings per address per hour.
     * Works without any e-mail service: nothing is sent.
     */
    public SessionGrant register(String email, char[] password, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = address(email);
            if (!PasswordHasher.acceptable(password, address)) throw failure(EmailException.Code.WEAK_PASSWORD);
            sessions.asking().accept(com.waka.controls.AppService.SIGN_UPS);
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client);
            Instant checked = sessions.currentTime();
            if (recentCodes(emailMac, "SIGNUP", checked) >= policy.codesPerHour()) throw tooManyCodes(emailMac, "SIGNUP", checked);
            String hash = passwords.hash(password);
            byte[] cipher = vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(emailMac));
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    limitCodes(emailMac, "SIGNUP", now);
                    // Counted like a sign-up code (none is kept): the same hourly limit per address.
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,attempts,created_at,expires_at,used_at) VALUES (?,?,'SIGNUP',?,NULL,?,NULL,0,?,?,?)",
                            UUID.randomUUID().toString(), gate, emailMac, context, sql(now), sql(now.plus(policy.codeLifetime())), sql(now));
                    if (!jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? FOR UPDATE",
                            (rs, n) -> rs.getString(1), gate, emailMac).isEmpty()) return Outcome.refused(EmailException.Code.EMAIL_ALREADY_USED);
                    UUID accountId = UUID.randomUUID();
                    jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,google_lookup_mac,email_lookup_mac,email_cipher,email_key_id,email_verified_at,password_hash,password_changed_at,status,created_at,phone_verified_at,google_linked_at) VALUES (?,?,NULL,NULL,?,?,?,NULL,?,?,'ACTIVE',?,NULL,NULL)",
                            accountId.toString(), gate, emailMac, cipher, vault.keyId(), hash, sql(now), sql(now));
                    seal(MoneySeals.Kind.EMAIL, accountId, emailMac);
                    seal(MoneySeals.Kind.PASSWORD, accountId, hash);
                    return Outcome.opened(accountId, sessions.insertSession(accountId, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    /** Sends a code to confirm the address (or a "you already have an account" e-mail); the answer is the same. */
    public UUID startSignup(String email, char[] password, String client) { return startSignup(email, password, client, null); }

    /** {@code network}: the visitor's network address, whose share of the e-mail budget this e-mail uses (null: none). */
    public UUID startSignup(String email, char[] password, String client, String network) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = address(email);
            if (!PasswordHasher.acceptable(password, address)) throw failure(EmailException.Code.WEAK_PASSWORD);
            requireSender();
            // Whatever the address, so the answer says nothing about it. A code already sent still opens its account.
            sessions.asking().accept(com.waka.controls.AppService.SIGN_UPS);
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client);
            // A cheap look first: no slow hash for an address that has already had its codes this hour.
            Instant checked = sessions.currentTime();
            if (recentCodes(emailMac, "SIGNUP", checked) >= policy.codesPerHour()) throw tooManyCodes(emailMac, "SIGNUP", checked);
            // Nor for a request the service's e-mail budget refuses anyway.
            return sending(network, EmailBudget.Use.ORDINARY, () -> {
                String hash = passwords.hash(password);
                byte[] cipher = vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(emailMac));
                String code = newCode();
                UUID id = UUID.randomUUID();
                boolean taken = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    limitCodes(emailMac, "SIGNUP", now);
                    boolean used =!jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=?",
                            (rs, n) -> rs.getString(1), gate, emailMac).isEmpty();
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_password,pending_email_cipher,pending_email_key_id,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'SIGNUP',?,NULL,?,?,?,?,?,NULL,0,?,?)",
                            id.toString(), gate, emailMac, context, used ? null : crypto.emailCodeHash("SIGNUP", id.toString(), null, emailMac, hash, code),
                            used ? null : hash, used ? null : cipher, used ? null : vault.keyId(), sql(now), sql(now.plus(policy.codeLifetime())));
                    return used;
                });
                send(address, taken ? Mails.alreadyRegistered() : Mails.signupCode(code));
                return id;
            });
        });
    }

    /** The code of {@link #startSignup}: opens the new account and its first session. */
    public SessionGrant confirmSignup(UUID codeId, char[] code, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String supplied = code(code), context = crypto.contextHash(client);
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    CodeRow row = codeRow(codeId, "SIGNUP");
                    EmailException.Code refusal = check(row, context, supplied, now);
                    if (refusal != null) return Outcome.refused(refusal);
                    markUsed(row.id, now);
                    if (!jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? FOR UPDATE",
                            (rs, n) -> rs.getString(1), gate, row.emailMac).isEmpty()) return Outcome.refused(EmailException.Code.EMAIL_ALREADY_USED);
                    UUID accountId = UUID.randomUUID();
                    jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,google_lookup_mac,email_lookup_mac,email_cipher,email_key_id,email_verified_at,password_hash,password_changed_at,status,created_at,phone_verified_at,google_linked_at) VALUES (?,?,NULL,NULL,?,?,?,?,?,?,'ACTIVE',?,NULL,NULL)",
                            accountId.toString(), gate, row.emailMac, row.pendingCipher, row.pendingKeyId, sql(now), row.pendingPassword, sql(now), sql(now));
                    seal(MoneySeals.Kind.EMAIL, accountId, row.emailMac);
                    seal(MoneySeals.Kind.EMAIL_PROVEN, accountId, row.emailMac);
                    seal(MoneySeals.Kind.PASSWORD, accountId, row.pendingPassword);
                    return Outcome.opened(accountId, sessions.insertSession(accountId, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Sign-in ----

    public SessionGrant signIn(String email, char[] password, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address;
            try { address = EmailAddress.normalize(email); }
            catch (IllegalArgumentException invalid) { throw failure(EmailException.Code.INVALID_CREDENTIALS); }
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client);
            // Each try is counted as a failure before the slow check (and erased on success): tries sent at the same
            // moment cannot pass the limit together.
            Snapshot snapshot = sessions.inTurn(status -> {
                sessions.lockGate();
                Instant now = sessions.currentTime();
                // Old failures of any address are forgotten, a few at a time.
                jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND failed_at<=? LIMIT 200",
                        gate, sql(now.minus(policy.failureWindow())));
                Integer failures = jdbc.queryForObject("SELECT COUNT(*) FROM identity_password_failure WHERE gate_hash=? AND email_mac=? AND failed_at>?",
                        Integer.class, gate, emailMac, sql(now.minus(policy.failureWindow())));
                if (failures != null && failures >= policy.failuresPerWindow()) return new Snapshot(null, null, null, true);
                jdbc.update("INSERT INTO identity_password_failure (gate_hash,email_mac,failed_at) VALUES (?,?,?)", gate, emailMac, sql(now));
                var rows = jdbc.query("SELECT id,status,password_hash FROM identity_account WHERE gate_hash=? AND email_lookup_mac=?",
                        (rs, n) -> new Snapshot(UUID.fromString(rs.getString("id")), rs.getString("status"), rs.getString("password_hash"), false),
                        gate, emailMac);
                return rows.isEmpty() ? new Snapshot(null, null, null, false) : rows.getFirst();
            });
            if (snapshot.locked) throw failure(EmailException.Code.RATE_LIMITED);
            // Always one slow check, even for an unknown address or an account without a password.
            // Founder, 19 December 2026: a suspended account is told so, but only once the password is right.
            boolean right = passwords.matches(password, snapshot.hash) && (usable(snapshot.status) || SUSPENDED.equals(snapshot.status));
            if (!right) throw failure(EmailException.Code.INVALID_CREDENTIALS);
            String upgraded = passwords.outdated(snapshot.hash) ? passwords.hash(password) : null;
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    var current = jdbc.query("SELECT status,password_hash FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                            (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, snapshot.id.toString());
                    // The password changed, or the account was closed, between the check and now.
                    // Or somebody who holds the database put there a password of their own, or the address of another account.
                    if (current.isEmpty() || !snapshot.hash.equals(current.getFirst()[1])
                            || !genuine(MoneySeals.Kind.PASSWORD, snapshot.id) || !genuine(MoneySeals.Kind.EMAIL, snapshot.id)) {
                        return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                    }
                    // Suspended (by the assistance or the founder): no session at all, and the app says why.
                    if (SUSPENDED.equals(current.getFirst()[0])) return Outcome.refused(EmailException.Code.ACCOUNT_SUSPENDED);
                    if (!usable(current.getFirst()[0])) return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                    AccountDeletions.reopen(jdbc, gate, snapshot.id, now);
                    jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, emailMac);
                    if (upgraded != null) {
                        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", upgraded, gate, snapshot.id.toString());
                        seal(MoneySeals.Kind.PASSWORD, snapshot.id, upgraded);
                    }
                    return Outcome.opened(snapshot.id, sessions.insertSession(snapshot.id, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Forgotten password ----

    /** Sends a code when the address has an account; answers the same way when it has none. */
    public UUID startReset(String email, String client) { return startReset(email, client, null); }

    /** {@code network}: the visitor's network address, whose share of the e-mail budget this e-mail uses (null: none). */
    public UUID startReset(String email, String client, String network) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = address(email);
            requireSender();
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            return sending(network, EmailBudget.Use.ORDINARY, () -> {
                boolean known = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    limitCodes(emailMac, "RESET", now);
                    // A closed account waiting for its deletion may get a new password too: signing in cancels the deletion.
                    // Not one whose address was put there by hand: the code would reach somebody else.
                    var accounts = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? AND status IN ('ACTIVE','CLOSING')",
                            (rs, n) -> rs.getString(1), gate, emailMac).stream().filter(one -> genuine(MoneySeals.Kind.EMAIL, UUID.fromString(one))).toList();
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,attempts,created_at,expires_at) VALUES (?,?,'RESET',?,?,?,?,0,?,?)",
                            id.toString(), gate, emailMac, accounts.isEmpty() ? null : accounts.getFirst(), context,
                            accounts.isEmpty() ? null : crypto.emailCodeHash("RESET", id.toString(), accounts.getFirst(), emailMac, null, code), sql(now), sql(now.plus(policy.codeLifetime())));
                    return !accounts.isEmpty();
                });
                // An unknown address also gets an e-mail (with no code): the answer takes as long, and fails the same way.
                send(address, known ? Mails.resetCode(code) : Mails.noAccount());
                return id;
            });
        });
    }

    /** The code of {@link #startReset} and the new password: every other session ends, a new one opens. */
    public SessionGrant confirmReset(UUID codeId, char[] code, char[] newPassword, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String supplied = code(code), context = crypto.contextHash(client);
            if (!PasswordHasher.acceptable(newPassword, null)) throw failure(EmailException.Code.WEAK_PASSWORD);
            String hash = passwords.hash(newPassword);
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    CodeRow row = codeRow(codeId, "RESET");
                    EmailException.Code refusal = check(row, context, supplied, now);
                    if (refusal != null) return Outcome.refused(refusal);
                    var accounts = jdbc.query("SELECT status,email_cipher FROM identity_account WHERE gate_hash=? AND id=? AND email_lookup_mac=? FOR UPDATE",
                            (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, row.accountId.toString(), row.emailMac);
                    if (accounts.isEmpty() || !usable((String) accounts.getFirst()[0]) || !genuine(MoneySeals.Kind.EMAIL, row.accountId)) {
                        markUsed(row.id, now);
                        return Outcome.refused(EmailException.Code.INVALID_CODE);
                    }
                    String address = decrypt((byte[]) accounts.getFirst()[1], row.emailMac);
                    // The code stays valid: the person can choose another password.
                    if (!PasswordHasher.acceptable(newPassword, address)) return Outcome.refused(EmailException.Code.WEAK_PASSWORD);
                    markUsed(row.id, now);
                    // The code reached the address: it is verified from now on.
                    jdbc.update("UPDATE identity_account SET password_hash=?,password_changed_at=?,email_verified_at=COALESCE(email_verified_at,?) WHERE gate_hash=? AND id=?",
                            hash, sql(now), sql(now), gate, row.accountId.toString());
                    seal(MoneySeals.Kind.EMAIL_PROVEN, row.accountId, row.emailMac);
                    seal(MoneySeals.Kind.PASSWORD, row.accountId, hash);
                    jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, row.emailMac);
                    // Other codes still waiting for this address stop working too.
                    jdbc.update("UPDATE identity_email_code SET used_at=?,code_mac=NULL,pending_password=NULL,pending_email_cipher=NULL,pending_email_key_id=NULL WHERE gate_hash=? AND email_mac=? AND purpose IN ('SIGNUP','RESET') AND used_at IS NULL",
                            sql(now), gate, row.emailMac);
                    // K81: nor does a change of address asked for with the former password.
                    forgetCodes(row.accountId, now);
                    sessions.endAllSessions(row.accountId, now);
                    AccountDeletions.reopen(jdbc, gate, row.accountId, now);
                    return Outcome.opened(row.accountId, sessions.insertSession(row.accountId, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Withdrawal number (founder, 4 December 2026: no SMS; a code by e-mail instead) ----

    /** Sends to the account's address a code that sets (or replaces) its withdrawal number. */
    public UUID startPayoutNumber(char[] token, String client, String phoneNumber) { return startPayoutNumber(token, client, phoneNumber, null); }

    /** {@code network}: the visitor's network address, whose share of the e-mail budget this e-mail uses (null: none). */
    public UUID startPayoutNumber(char[] token, String client, String phoneNumber, String network) {
        return guarded(() -> {
            String phone;
            try { phone = CameroonMobilePhoneFormat.normalize(phoneNumber); }
            catch (IllegalArgumentException invalid) { throw failure(EmailException.Code.INVALID_REQUEST); }
            requireSender();
            String phoneMac = crypto.phoneHash(phone), context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            return sending(network, EmailBudget.Use.ORDINARY, () -> {
                Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                    Instant now = sessions.currentTime();
                    var accounts = jdbc.query("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                            (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, session.accountId().toString());
                    if (accounts.isEmpty() || accounts.getFirst()[0] == null) return new Object[] { EmailException.Code.NO_EMAIL, null };
                    // An address put there by hand receives nothing.
                    if (!genuine(MoneySeals.Kind.EMAIL, session.accountId())) return new Object[] { EmailException.Code.SERVICE_UNAVAILABLE, null };
                    // K81: an address changed a moment ago does not decide yet where the money goes.
                    EmailException wait = payoutNumberWait(session.accountId(), now);
                    if (wait != null) return new Object[] { wait, null };
                    String emailMac = (String) accounts.getFirst()[0];
                    // The limit comes first: an account cannot try number after number to learn which ones are taken.
                    if (recentCodes(emailMac, "PAYOUT", now) >= policy.codesPerHour()) return new Object[] { tooManyCodes(emailMac, "PAYOUT", now), null };
                    var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=?",
                            (rs, n) -> rs.getString(1), gate, phoneMac);
                    if (!owners.isEmpty() && !owners.getFirst().equals(session.accountId().toString())) {
                        jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'PAYOUT',?,?,?,NULL,?,0,?,?)",
                                id.toString(), gate, emailMac, session.accountId().toString(), context, phoneMac, sql(now), sql(now.plus(policy.codeLifetime())));
                        return new Object[] { EmailException.Code.PHONE_ALREADY_USED, null };
                    }
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'PAYOUT',?,?,?,?,?,0,?,?)",
                            id.toString(), gate, emailMac, session.accountId().toString(), context,
                            crypto.emailCodeHash("PAYOUT", id.toString(), session.accountId().toString(), emailMac, phoneMac, code), phoneMac, sql(now), sql(now.plus(policy.codeLifetime())));
                    return new Object[] { null, decrypt((byte[]) accounts.getFirst()[1], emailMac) };
                });
                refuse(outcome[0]);
                send((String) outcome[1], Mails.payoutCode(code, phone));
                return id;
            });
        });
    }

    /** The code of {@link #startPayoutNumber}: withdrawals now go to that number only. */
    public void confirmPayoutNumber(char[] token, String client, UUID codeId, char[] code) {
        guarded(() -> {
            String supplied = code(code), context = crypto.contextHash(client);
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                CodeRow row = codeRow(codeId, "PAYOUT");
                if (row != null && !session.accountId().equals(row.accountId)) return new Object[] { EmailException.Code.INVALID_CODE, null };
                EmailException.Code refusal = check(row, context, supplied, now);
                if (refusal != null) return new Object[] { refusal, null };
                markUsed(row.id, now);
                // The code must have reached the address the person gave: the account's own, held from here to the end, the very
                // one the code was made for. An address changed by hand for the sending, then put back, does not pass.
                var account = jdbc.query("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                        (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, row.accountId.toString());
                if (account.isEmpty() || !SessionCrypto.equal((String) account.getFirst()[0], row.emailMac) || !genuine(MoneySeals.Kind.EMAIL, row.accountId)) {
                    return new Object[] { EmailException.Code.INVALID_CODE, null };
                }
                EmailException wait = payoutNumberWait(row.accountId, now);
                if (wait != null) return new Object[] { wait, null };
                var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=? FOR UPDATE",
                        (rs, n) -> rs.getString(1), gate, row.pendingPhoneMac);
                if (!owners.isEmpty() && !owners.getFirst().equals(row.accountId.toString())) {
                    return new Object[] { EmailException.Code.PHONE_ALREADY_USED, null };
                }
                // The code reached the account's address: the address is verified too.
                jdbc.update("UPDATE identity_account SET phone_lookup_mac=?,phone_verified_at=?,email_verified_at=COALESCE(email_verified_at,?) WHERE gate_hash=? AND id=?",
                        row.pendingPhoneMac, sql(now), sql(now), gate, row.accountId.toString());
                seal(MoneySeals.Kind.PHONE, row.accountId, row.pendingPhoneMac);
                seal(MoneySeals.Kind.EMAIL_PROVEN, row.accountId, row.emailMac);
                return new Object[] { null, decrypt((byte[]) account.getFirst()[1], row.emailMac) };
            });
            refuse(outcome[0]);
            // A warning to the address: if this was not the account's owner, they know at once.
            try { sender.send(new EmailSender.Message((String) outcome[1], Mails.SUBJECT_PAYOUT_DONE, Mails.payoutChanged())); }
            catch (Exception notSent) { /* the change is done; the warning is a courtesy */ }
            return Boolean.TRUE;
        });
    }

    /**
     * Security review M2 (6 December 2026): whether the bearer's session works, checked before a route counts its limits,
     * so a caller with a made-up bearer uses no device or address budget. INVALID_CREDENTIALS when it does not.
     */
    public void authenticate(char[] token, String client) {
        guarded(() -> sessions.withAuthenticatedSession(token, client, session -> Boolean.TRUE));
    }

    // ---- The address of the account: seen, confirmed and changed by the person (K81, 22 December 2026) ----

    /**
     * How long the withdrawal number cannot be added or changed after a change of address. Somebody who took the account
     * over cannot send its money to themselves at once: the former address, when it was confirmed, has been told, and the
     * team has the time to suspend the account. The withdrawals to the number already there go on.
     */
    public static final Duration PAYOUT_NUMBER_DELAY = Duration.ofHours(48);

    /** What the person gives before their address changes: the password when the account has one, else its Google account. */
    public enum Proof { PASSWORD, GOOGLE }

    /**
     * The person's own address. {@code email} is null without one; {@code changeable} is false for the team; {@code proof}
     * is null when the account has neither; {@code payoutNumberFrom} is null when the withdrawal number may change now.
     */
    public record OwnAddress(String email, boolean confirmed, boolean changeable, Proof proof, Instant payoutNumberFrom) {
        @Override public String toString() { return "OwnAddress[REDACTED]"; }
    }

    public OwnAddress ownAddress(char[] token, String client) {
        return guarded(() -> sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = sessions.currentTime();
            AddressRow account = addressRow(session.accountId());
            if (account == null || account.emailMac == null) return new OwnAddress(null, false, false, null, null);
            // An address put there by hand is not shown as the person's own.
            if (!genuine(MoneySeals.Kind.EMAIL, account.id)) throw failure(EmailException.Code.SERVICE_UNAVAILABLE);
            Instant from = account.changedAt == null ? null : account.changedAt.plus(PAYOUT_NUMBER_DELAY);
            return new OwnAddress(decrypt(account.cipher, account.emailMac), account.confirmed, !inTeam(account, now),
                    account.passwordHash != null ? Proof.PASSWORD : account.googleMac != null ? Proof.GOOGLE : null,
                    from != null && now.isBefore(from) ? from : null);
        }));
    }

    /** Sends to the account's own address a code that confirms it. {@code network}: as {@link #startReset}. */
    public UUID startAddressConfirmation(char[] token, String client, String network) {
        return guarded(() -> {
            requireSender();
            String context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            return sending(network, EmailBudget.Use.ORDINARY, () -> {
                Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                    Instant now = sessions.currentTime();
                    AddressRow account = addressRow(session.accountId());
                    if (account == null || account.emailMac == null) return new Object[] { EmailException.Code.NO_EMAIL, null };
                    if (!genuine(MoneySeals.Kind.EMAIL, account.id)) return new Object[] { EmailException.Code.SERVICE_UNAVAILABLE, null };
                    if (account.confirmed) return new Object[] { EmailException.Code.EMAIL_ALREADY_CONFIRMED, null };
                    if (recentCodes(account.emailMac, "CONFIRM", now) >= policy.codesPerHour()) return new Object[] { tooManyCodes(account.emailMac, "CONFIRM", now), null };
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,attempts,created_at,expires_at) VALUES (?,?,'CONFIRM',?,?,?,?,0,?,?)",
                            id.toString(), gate, account.emailMac, account.id.toString(), context,
                            crypto.emailCodeHash("CONFIRM", id.toString(), account.id.toString(), account.emailMac, null, code), sql(now), sql(now.plus(policy.codeLifetime())));
                    return new Object[] { null, decrypt(account.cipher, account.emailMac) };
                });
                refuse(outcome[0]);
                send((String) outcome[1], Mails.confirmationCode(code));
                return id;
            });
        });
    }

    /** The code of {@link #startAddressConfirmation}: the address of the account is confirmed. */
    public void confirmAddress(char[] token, String client, UUID codeId, char[] code) {
        guarded(() -> {
            String supplied = code(code), context = crypto.contextHash(client);
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                CodeRow row = codeRow(codeId, "CONFIRM");
                if (row != null && !session.accountId().equals(row.accountId)) return new Object[] { EmailException.Code.INVALID_CODE };
                EmailException.Code refusal = check(row, context, supplied, now);
                if (refusal != null) return new Object[] { refusal };
                markUsed(row.id, now);
                AddressRow account = addressRow(row.accountId);
                // The very address the code was sent to, still the one of the account.
                if (account == null || account.emailMac == null || !SessionCrypto.equal(account.emailMac, row.emailMac) || !genuine(MoneySeals.Kind.EMAIL, account.id)) {
                    return new Object[] { EmailException.Code.INVALID_CODE };
                }
                jdbc.update("UPDATE identity_account SET email_verified_at=COALESCE(email_verified_at,?) WHERE gate_hash=? AND id=?",
                        sql(now), gate, account.id.toString());
                seal(MoneySeals.Kind.EMAIL_PROVEN, account.id, row.emailMac);
                return new Object[] { null };
            });
            refuse(outcome[0]);
            return Boolean.TRUE;
        });
    }

    /**
     * Sends to {@code newEmail} a code that gives it to the account, once the current password is right. A session left open
     * is not enough. The answer is the same when the address already has an account: that address is told, and no code works.
     */
    public UUID startAddressChange(char[] token, String client, String newEmail, char[] password, String network) {
        return guarded(() -> {
            String address = address(newEmail);
            if (password == null || password.length == 0) throw failure(EmailException.Code.INVALID_REQUEST);
            requireSender();
            String target = crypto.emailHash(address);
            // Counted before the slow check, with the failed sign-ins of the same address (see signIn).
            Object[] first = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                AddressRow account = addressRow(session.accountId());
                Object refusal = changeRefusal(account, target, now);
                if (refusal != null) return new Object[] { refusal, null };
                if (account.passwordHash == null) return new Object[] { EmailException.Code.PROOF_NEEDED, null };
                EmailException locked = passwordTry(account.emailMac, now);
                return locked != null ? new Object[] { locked, null } : new Object[] { null, account };
            });
            refuse(first[0]);
            AddressRow seen = (AddressRow) first[1];
            if (!passwords.matches(password, seen.passwordHash)) throw failure(EmailException.Code.WRONG_PROOF);
            return sendChangeCode(token, client, address, target, network, (account, now) -> {
                return provenBy(seen, account);
            });
        });
    }

    /**
     * The same for an account without a password: a Google sign-in just checked by GoogleIdTokenVerifier, never used before,
     * of the very Google account that opens this one. An account that has a password gives it: before 22 December 2026 a
     * session left open was enough to link a Google account, which therefore proves nothing there.
     */
    public UUID startAddressChange(char[] token, String client, String newEmail, String googleSubject, String idToken, Instant tokenExpiresAt, String network) {
        return guarded(() -> {
            String address = address(newEmail);
            requireSender();
            return sendChangeCode(token, client, address, crypto.emailHash(address), network, (account, now) -> {
                if (account.passwordHash != null || account.googleMac == null) return EmailException.Code.PROOF_NEEDED;
                try { sessions.useGoogle(googleSubject, idToken, tokenExpiresAt, now); }
                catch (SessionException used) { return EmailException.Code.WRONG_PROOF; }
                return SessionCrypto.equal(account.googleMac, crypto.googleHash(googleSubject)) && genuine(MoneySeals.Kind.GOOGLE, account.id)
                        ? null : EmailException.Code.WRONG_PROOF;
            });
        });
    }

    /**
     * Links to the signed-in account a Google account just checked by GoogleIdTokenVerifier. An account that has a password
     * gives it, with the same tries as {@link #startAddressChange}: otherwise whoever holds an open session links their own
     * Google account and still opens this one after a new password. {@code password} is null when none was given
     * (PROOF_NEEDED if the account has one). A SessionException says what the Google account or this one already has.
     */
    public void linkGoogle(char[] token, String client, char[] password, String googleSubject, String idToken, Instant tokenExpiresAt) {
        AddressRow seen = password == null ? null : guarded(() -> {
            if (password.length == 0) throw failure(EmailException.Code.INVALID_REQUEST);
            // Counted before the slow check, with the failed sign-ins of the same address (see signIn).
            Object[] first = sessions.withAuthenticatedSession(token, client, session -> {
                AddressRow account = addressRow(session.accountId());
                if (account == null || account.passwordHash == null) return new Object[] { null, null };
                return new Object[] { passwordTry(account.emailMac, sessions.currentTime()), account };
            });
            refuse(first[0]);
            AddressRow account = (AddressRow) first[1];
            if (account != null && !passwords.matches(password, account.passwordHash)) throw failure(EmailException.Code.WRONG_PROOF);
            return account;
        });
        refuse(sessions.linkGoogle(token, client, googleSubject, idToken, tokenExpiresAt, id -> {
            AddressRow account = addressRow(id);
            if (account == null || account.passwordHash == null) return null;
            return seen == null ? EmailException.Code.PROOF_NEEDED : provenBy(seen, account);
        }));
    }

    /** Null when the password found right on {@code seen} is still the one of the account; its tries are then forgotten. */
    private EmailException.Code provenBy(AddressRow seen, AddressRow account) {
        // The password changed since, or was put there by hand.
        if (!account.id.equals(seen.id) || !seen.passwordHash.equals(account.passwordHash) || !genuine(MoneySeals.Kind.PASSWORD, account.id)) {
            return EmailException.Code.WRONG_PROOF;
        }
        jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, account.emailMac);
        return null;
    }

    private UUID sendChangeCode(char[] token, String client, String address, String target, String network,
            java.util.function.BiFunction<AddressRow, Instant, EmailException.Code> proof) {
        String context = crypto.contextHash(client), code = newCode();
        UUID id = UUID.randomUUID();
        return sending(network, EmailBudget.Use.ORDINARY, () -> {
            byte[] cipher = vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(target));
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                AddressRow account = addressRow(session.accountId());
                Object refusal = changeRefusal(account, target, now);
                if (refusal == null) refusal = proof.apply(account, now);
                if (refusal != null) return new Object[] { refusal, null };
                boolean free = available(target, now);
                // Made for this account, this new address and the one it replaces.
                jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_email_cipher,pending_email_key_id,attempts,created_at,expires_at) VALUES (?,?,'CHANGE',?,?,?,?,?,?,0,?,?)",
                        id.toString(), gate, target, account.id.toString(), context,
                        free ? crypto.emailCodeHash("CHANGE", id.toString(), account.id.toString(), target, account.emailMac, code) : null,
                        free ? cipher : null, free ? vault.keyId() : null, sql(now), sql(now.plus(policy.codeLifetime())));
                return new Object[] { null, free };
            });
            refuse(outcome[0]);
            send(address, Boolean.TRUE.equals(outcome[1]) ? Mails.changeCode(code) : Mails.addressNotAvailable());
            return id;
        });
    }

    /**
     * The code of {@link #startAddressChange}: the account has its new address, confirmed. This session stays open, every
     * other one ends, the codes asked for before stop working, and the former address is told when it was confirmed.
     */
    public void confirmAddressChange(char[] token, String client, UUID codeId, char[] code) {
        UUID changed = changeAddress(token, client, codeId, code);
        // An address never confirmed is told nothing: without this, whoever knows the password would take the account in silence.
        try { addressAlerts.accept(changed); } catch (RuntimeException notTold) { /* the change is done; the alert is a courtesy */ }
    }
    private volatile java.util.function.Consumer<UUID> addressAlerts = account -> { };
    /** Who tells the phones of an account that its address changed. */
    public void useAddressAlerts(java.util.function.Consumer<UUID> alerts) { addressAlerts = Objects.requireNonNull(alerts); }

    private UUID changeAddress(char[] token, String client, UUID codeId, char[] code) {
        return guarded(() -> {
            String supplied = code(code), context = crypto.contextHash(client);
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                CodeRow row = codeRow(codeId, "CHANGE");
                AddressRow account = addressRow(session.accountId());
                if (row == null || !session.accountId().equals(row.accountId) || account == null || account.emailMac == null) {
                    return new Object[] { EmailException.Code.INVALID_CODE, null };
                }
                EmailException.Code refusal = check(row, context, supplied, now, account.emailMac);
                if (refusal != null) return new Object[] { refusal, null };
                markUsed(row.id, now);
                // Rights given, or an address taken, since the code was sent.
                if (!genuine(MoneySeals.Kind.EMAIL, account.id)) return new Object[] { EmailException.Code.SERVICE_UNAVAILABLE, null };
                if (inTeam(account, now)) return new Object[] { EmailException.Code.TEAM_ACCOUNT, null };
                if (!available(row.emailMac, now)) return new Object[] { EmailException.Code.EMAIL_ALREADY_USED, null };
                String former = account.confirmed ? decrypt(account.cipher, account.emailMac) : null;
                jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=?,email_key_id=?,email_verified_at=?,email_changed_at=? WHERE gate_hash=? AND id=?",
                        row.emailMac, row.pendingCipher, row.pendingKeyId, sql(now), sql(now), gate, account.id.toString());
                MoneySeals.sealChangedAddress(jdbc, gate, account.id.toString(), row.emailMac);
                forgetCodes(account.id, now);
                jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac IN (?,?)", gate, account.emailMac, row.emailMac);
                sessions.endOtherSessions(account.id, session.sessionId(), now);
                // Neither address is written in the journal.
                jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,'ACCOUNT_EMAIL_CHANGED',?,'SELF','identity_account',?,?,'CHANGED',NULL)",
                        sql(now), account.id.toString(), account.id.toString(), account.confirmed ? "WAS_CONFIRMED" : "WAS_NOT_CONFIRMED");
                return new Object[] { null, former, account.id };
            });
            refuse(outcome[0]);
            // Not counted in the budget, like the warning about the withdrawal number: it follows a code already sent. An
            // address never confirmed may be a stranger's, reached by a typing mistake: it is told nothing.
            if (outcome[1] != null) {
                Mail mail = Mails.addressChanged();
                try { sender.send(new EmailSender.Message((String) outcome[1], mail.subject, mail.text)); }
                catch (Exception notSent) { /* the change is done; the warning is a courtesy */ }
            }
            return (UUID) outcome[2];
        });
    }

    /** What the change of address needs to know of the account; {@code confirmed}: by a code or by Google, not by hand. */
    private record AddressRow(UUID id, String emailMac, byte[] cipher, boolean confirmed, String passwordHash, String googleMac, Instant changedAt) {
        @Override public String toString() { return "AddressRow[REDACTED]"; }
    }
    private AddressRow addressRow(UUID accountId) {
        var rows = jdbc.query("SELECT email_lookup_mac,email_cipher,email_verified_at IS NOT NULL,password_hash,google_lookup_mac,email_changed_at FROM identity_account WHERE gate_hash=? AND id=?"
                        + PersistentSessionService.rowLock(),
                (rs, n) -> new AddressRow(accountId, rs.getString(1), rs.getBytes(2), rs.getBoolean(3), rs.getString(4), rs.getString(5),
                        rs.getObject(6, LocalDateTime.class) == null ? null : instant(rs.getObject(6, LocalDateTime.class))), gate, accountId.toString());
        if (rows.isEmpty()) return null;
        AddressRow row = rows.getFirst();
        return !row.confirmed || genuine(MoneySeals.Kind.EMAIL_PROVEN, accountId) ? row
                : new AddressRow(row.id, row.emailMac, row.cipher, false, row.passwordHash, row.googleMac, row.changedAt);
    }

    /** Null when this account may ask for this address now: an exception or a code otherwise. The limits come last. */
    private Object changeRefusal(AddressRow account, String target, Instant now) {
        if (account == null || account.emailMac == null) return EmailException.Code.NO_EMAIL;
        if (!genuine(MoneySeals.Kind.EMAIL, account.id)) return EmailException.Code.SERVICE_UNAVAILABLE;
        if (inTeam(account, now)) return EmailException.Code.TEAM_ACCOUNT;
        if (SessionCrypto.equal(account.emailMac, target)) return EmailException.Code.EMAIL_UNCHANGED;
        // So many per new address, and so many per account whatever the addresses.
        if (recentCodes(target, "CHANGE", now) >= policy.codesPerHour()) return tooManyCodes(target, "CHANGE", now);
        var asked = jdbc.query("SELECT created_at FROM identity_email_code WHERE gate_hash=? AND account_id=? AND purpose='CHANGE' AND created_at>? ORDER BY created_at DESC LIMIT ?",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, account.id.toString(), sql(now.minus(Duration.ofHours(1))), policy.codesPerHour());
        return asked.size() < policy.codesPerHour() ? null : new EmailException(EmailException.Code.RATE_LIMITED, secondsUntil(asked.getLast().plus(Duration.ofHours(1)), now));
    }

    /**
     * The rights of the administration are tied to the confirmed address: whoever has some, or is awaited in the team, keeps
     * it. An account under an address never confirmed is not told that somebody invited that address: it has no right to it.
     */
    private boolean inTeam(AddressRow account, Instant now) {
        return found("SELECT 1 FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL LIMIT 1", account.id.toString())
                || found("SELECT 1 FROM admin_staff_post WHERE gate_hash=? AND account_id=? LIMIT 1", account.id.toString())
                || account.confirmed && awaited(account.emailMac, now);
    }
    private boolean awaited(String emailMac, Instant now) {
        return founderMac != null && SessionCrypto.equal(founderMac, emailMac)
                || found("SELECT 1 FROM admin_invitation WHERE gate_hash=? AND email_mac=? AND state='pending' AND expires_at>? LIMIT 1", emailMac, sql(now));
    }
    /** Whether an account may take this address: nobody has it, and it opens nothing in the administration. */
    private boolean available(String emailMac, Instant now) {
        return jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, emailMac).isEmpty()
                && !awaited(emailMac, now);
    }
    private boolean found(String sql, Object... arguments) {
        Object[] all = new Object[arguments.length + 1];
        all[0] = gate;
        System.arraycopy(arguments, 0, all, 1, arguments.length);
        return !jdbc.queryForList(sql, Integer.class, all).isEmpty();
    }

    /** Counts one try of the password of this address, as a sign-in does; not null when there were too many. */
    private EmailException passwordTry(String emailMac, Instant now) {
        var failures = jdbc.query("SELECT failed_at FROM identity_password_failure WHERE gate_hash=? AND email_mac=? AND failed_at>? ORDER BY failed_at DESC LIMIT ?",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, emailMac, sql(now.minus(policy.failureWindow())), policy.failuresPerWindow());
        if (failures.size() >= policy.failuresPerWindow()) {
            return new EmailException(EmailException.Code.RATE_LIMITED, secondsUntil(failures.getLast().plus(policy.failureWindow()), now));
        }
        jdbc.update("INSERT INTO identity_password_failure (gate_hash,email_mac,failed_at) VALUES (?,?,?)", gate, emailMac, sql(now));
        return null;
    }

    /** The codes this account still waits for (a withdrawal number, a deletion, an address) stop working. */
    private void forgetCodes(UUID accountId, Instant now) {
        jdbc.update("UPDATE identity_email_code SET used_at=?,code_mac=NULL,pending_password=NULL,pending_email_cipher=NULL,pending_email_key_id=NULL WHERE gate_hash=? AND account_id=? AND used_at IS NULL",
                sql(now), gate, accountId.toString());
    }

    /** Not null while the withdrawal number waits after a change of address. */
    private EmailException payoutNumberWait(UUID accountId, Instant now) {
        var changed = jdbc.query("SELECT email_changed_at FROM identity_account WHERE gate_hash=? AND id=? AND email_changed_at IS NOT NULL",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, accountId.toString());
        if (changed.isEmpty() || !now.isBefore(changed.getFirst().plus(PAYOUT_NUMBER_DELAY))) return null;
        return new EmailException(EmailException.Code.PAYOUT_NUMBER_WAIT, secondsUntil(changed.getFirst().plus(PAYOUT_NUMBER_DELAY), now));
    }

    private static long secondsUntil(Instant then, Instant now) { return Math.max(1, (Duration.between(now, then).toMillis() + 999) / 1000); }

    // ---- Deleting the account (simulation of 5 December 2026, B2; see AccountDeletions) ----

    /** What the person must finish first, and the balance they would give up. Reads only. */
    public AccountDeletions.Eligibility deletionCheck(char[] token, String client) {
        return guarded(() -> sessions.withAuthenticatedSession(token, client, session -> {
            String account = session.accountId().toString();
            jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
            return deletions.eligibility(account, sessions.currentTime());
        }));
    }

    /** {@link #startDeletion(char[], String, String)} with no visitor's network address (the e-mail uses no share of one). */
    public UUID startDeletion(char[] token, String client) { return startDeletion(token, client, null); }

    /**
     * Sends to the account's address a code that confirms the deletion: a session left open on a lent or stolen phone
     * is not enough to delete an account. Refused at once when something must be finished first.
     * <p>{@code network}: the visitor's network address (null: none). Second review M-1 (6 December 2026): only an
     * account whose address is verified draws on the deletion reserve of the e-mail budget, at most
     * {@value EmailBudget#DELETIONS_PER_NETWORK_HOUR} an hour per network address; for an address never verified the
     * code is an ordinary e-mail (the share of the network address and the ordinary budget), and the deletion stays
     * possible. The budget is counted once the account is known and nothing blocks it.
     */
    public UUID startDeletion(char[] token, String client, String network) {
        return guarded(() -> {
            requireSender();
            String context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            EmailBudget.Ticket[] counted = new EmailBudget.Ticket[1];
            boolean sent = false;
            try {
                Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                    Instant now = sessions.currentTime();
                    String account = session.accountId().toString();
                    var accounts = jdbc.query("SELECT email_lookup_mac,email_cipher,email_verified_at IS NOT NULL FROM identity_account "
                            + "WHERE gate_hash=? AND id=? FOR UPDATE",
                            (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2), rs.getBoolean(3) }, gate, account);
                    if (accounts.isEmpty() || accounts.getFirst()[0] == null) return new Object[] { EmailException.Code.NO_EMAIL, null };
                    String emailMac = (String) accounts.getFirst()[0];
                    if (recentCodes(emailMac, "DELETE", now) >= policy.codesPerHour()) return new Object[] { tooManyCodes(emailMac, "DELETE", now), null };
                    var check = deletions.eligibility(account, now);
                    if (check.blocker() != null) return new Object[] { check.blocker(), null };
                    // Review M-1: the reserve that no other e-mail can reach is for a verified address only.
                    EmailBudget.Use use = Boolean.TRUE.equals(accounts.getFirst()[2]) ? EmailBudget.Use.DELETION : EmailBudget.Use.ORDINARY;
                    EmailBudget.Ticket ticket = sending.take(network, use);
                    if (!ticket.counted()) return new Object[] { new EmailException(EmailException.Code.RATE_LIMITED, ticket.waitSeconds()), null };
                    counted[0] = ticket;
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,attempts,created_at,expires_at) VALUES (?,?,'DELETE',?,?,?,?,0,?,?)",
                            id.toString(), gate, emailMac, account, context, crypto.emailCodeHash("DELETE", id.toString(), account, emailMac, null, code), sql(now), sql(now.plus(policy.codeLifetime())));
                    return new Object[] { null, decrypt((byte[]) accounts.getFirst()[1], emailMac) };
                });
                refuse(outcome[0]);
                send((String) outcome[1], Mails.deletionCode(code));
                sent = true;
                return id;
            } finally {
                // An e-mail that never left gives its count back.
                if (!sent && counted[0] != null) sending.release(counted[0]);
            }
        });
    }

    /**
     * The code of {@link #startDeletion}: the account is closed at once and erased after {@link AccountDeletions#DELAY}.
     * {@code renounceXaf} is the balance the person was shown and gave up in writing (0 when none): it must be the balance
     * left now, so nobody gives up more than they saw.
     */
    public AccountDeletions.Closing confirmDeletion(char[] token, String client, UUID codeId, char[] code, long renounceXaf) {
        return guarded(() -> {
            String supplied = code(code), context = crypto.contextHash(client);
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                CodeRow row = codeRow(codeId, "DELETE");
                if (row != null && !session.accountId().equals(row.accountId)) return new Object[] { EmailException.Code.INVALID_CODE, null };
                EmailException.Code refusal = check(row, context, supplied, now);
                if (refusal != null) return new Object[] { refusal, null };
                String account = session.accountId().toString();
                var status = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
                if (status.isEmpty() || !"ACTIVE".equals(status.getFirst())) return new Object[] { EmailException.Code.INVALID_CREDENTIALS, null };
                // Something came up since the code was sent: the code stays valid while it is finished.
                var eligibility = deletions.eligibility(account, now);
                if (eligibility.blocker() != null) return new Object[] { eligibility.blocker(), null };
                long left = eligibility.creditXaf() + eligibility.earningsXaf();
                if (renounceXaf != left) return new Object[] { AccountDeletions.Blocker.RENOUNCE_REQUIRED, null };
                markUsed(row.id, now);
                return new Object[] { null, deletions.close(account, now, left, "APP") };
            });
            refuse(outcome[0]);
            return (AccountDeletions.Closing) outcome[1];
        });
    }

    // ---- Deletion asked by e-mail to a PRIVACY agent (K46, founder's decision of 5 December 2026) ----

    /** The address in its usual form, or null when it is not an address. */
    public static String normalizedAddress(String email) {
        try { return email == null ? null : EmailAddress.normalize(email); } catch (IllegalArgumentException invalid) { return null; }
    }

    /** The keyed hash under which accounts are looked up by address; the address itself is never kept for the request. */
    public String addressMac(String normalizedAddress) { return crypto.emailHash(normalizedAddress); }

    /** A new 6-digit code for a request by e-mail. */
    public String newRequestCode() { return newCode(); }

    /** The keyed hash of the code of the request {@code requestId}: only this is kept. */
    public String requestCodeMac(UUID requestId, String code) { return crypto.emailCodeHash("privacy-email-deletion:" + requestId, code); }

    /**
     * Outside any transaction: the code goes to the address of the account. {@code offeredXaf}: the small balance that
     * sending the code back gives up, written in the e-mail (0 when none). False when the e-mail could not leave.
     */
    public boolean sendRequestCode(String address, String code, long offeredXaf) {
        return trySend(address, Mails.requestCode(code, offeredXaf));
    }

    /** Outside any transaction: no account uses this address, and only its owner learns it. */
    public boolean sendRequestNoAccount(String address) { return trySend(address, Mails.requestNoAccount()); }

    private boolean trySend(String address, Mail mail) {
        if (sender == null || TransactionSynchronizationManager.isActualTransactionActive()) return false;
        // The service-wide budget counts these e-mails too; over it, nothing leaves (the caller says it could not). They
        // carry a deletion code (or say there is no account): they may use the deletion reserve.
        EmailBudget.Ticket ticket = sending.take(null, EmailBudget.Use.DELETION);
        if (!ticket.counted()) return false;
        try { sender.send(new EmailSender.Message(address, mail.subject, mail.text)); return true; }
        catch (Exception notSent) { sending.release(ticket); return false; }
    }

    /** After the closure is committed: the address learns the date, and how to cancel. Never throws. */
    private void tellClosing(byte[] emailCipher, String emailMac, Instant dueAt) {
        if (sender == null || emailCipher == null) return;
        try {
            Mail mail = Mails.deletionScheduled(dueAt);
            sender.send(new EmailSender.Message(decrypt(emailCipher, emailMac), mail.subject, mail.text));
        } catch (Exception notSent) { /* the closure is done; the e-mail is a courtesy */ }
    }

    private static void refuse(Object reason) {
        if (reason instanceof EmailException known) throw known;
        if (reason instanceof EmailException.Code code) throw failure(code);
        if (reason instanceof AccountDeletions.Blocker blocker) throw new AccountDeletionException(blocker);
    }

    /** An account in its deletion delay can still sign in: that cancels the deletion. */
    private static boolean usable(String status) { return "ACTIVE".equals(status) || "CLOSING".equals(status); }
    /** Founder, 19 December 2026: the status of a suspended account. */
    private static final String SUSPENDED = "DISABLED";

    // ---- Google (K40 + K41) ----

    /**
     * A Google sign-in already checked by GoogleIdTokenVerifier. {@code verifiedEmail} is the address Google marks as
     * verified, or null. The account is the one linked to this Google account, else the one of the same address (it is
     * then linked), else a new one that keeps the address.
     */
    public SessionGrant openGoogle(String googleSubject, String verifiedEmail, String idToken, Instant tokenExpiresAt, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = null;
            if (verifiedEmail != null) {
                try { address = EmailAddress.normalize(verifiedEmail); } catch (IllegalArgumentException ignored) { address = null; }
            }
            String emailMac = address == null ? null : crypto.emailHash(address), context = crypto.contextHash(client);
            byte[] cipher = address == null ? null : vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(emailMac));
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = sessions.inTurn(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    sessions.useGoogle(googleSubject, idToken, tokenExpiresAt, now);
                    String googleMac = crypto.googleHash(googleSubject);
                    var byGoogle = accounts("google_lookup_mac", googleMac);
                    var byEmail = emailMac == null ? List.<AccountRow>of() : accounts("email_lookup_mac", emailMac);
                    UUID accountId;
                    if (!byGoogle.isEmpty()) {
                        AccountRow account = byGoogle.getFirst();
                        // Founder, 19 December 2026: Google proved this very account; it is told it is suspended.
                        if (SUSPENDED.equals(account.status) && genuine(MoneySeals.Kind.GOOGLE, account.id)) {
                            return Outcome.refused(EmailException.Code.ACCOUNT_SUSPENDED);
                        }
                        // A Google account put by hand on somebody else's account opens nothing.
                        if (!usable(account.status) || !genuine(MoneySeals.Kind.GOOGLE, account.id)) return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                        accountId = account.id;
                        AccountDeletions.reopen(jdbc, gate, accountId, now);
                        if (account.emailMac == null && emailMac != null && byEmail.isEmpty()) {
                            jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=?,email_key_id=?,email_verified_at=? WHERE gate_hash=? AND id=?",
                                    emailMac, cipher, vault.keyId(), sql(now), gate, accountId.toString());
                            MoneySeals.sealFirst(jdbc, gate, MoneySeals.Kind.EMAIL, accountId.toString());
                            seal(MoneySeals.Kind.EMAIL_PROVEN, accountId, emailMac);
                        }
                    } else if (!byEmail.isEmpty()) {
                        AccountRow account = byEmail.getFirst();
                        // Google proved the address of this account: it is told it is suspended, and nothing of it changes.
                        if (SUSPENDED.equals(account.status) && genuine(MoneySeals.Kind.EMAIL, account.id)) {
                            return Outcome.refused(EmailException.Code.ACCOUNT_SUSPENDED);
                        }
                        if (!usable(account.status) || !genuine(MoneySeals.Kind.EMAIL, account.id)) return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                        // The address already belongs to an account opened with another Google account.
                        if (account.googleMac != null) return Outcome.refused(EmailException.Code.EMAIL_ALREADY_USED);
                        accountId = account.id;
                        AccountDeletions.reopen(jdbc, gate, accountId, now);
                        Boolean verified = jdbc.queryForObject("SELECT email_verified_at IS NOT NULL FROM identity_account WHERE gate_hash=? AND id=?",
                                Boolean.class, gate, accountId.toString());
                        // Marked verified in the database is not enough: the code must really have reached the address.
                        if (Boolean.TRUE.equals(verified) && genuine(MoneySeals.Kind.EMAIL_PROVEN, accountId)) {
                            jdbc.update("UPDATE identity_account SET google_linked_at=?,google_lookup_mac=? WHERE gate_hash=? AND id=?",
                                    sql(now), googleMac, gate, accountId.toString());
                        } else {
                            // Google proves the address; whoever opened the account under it without proof loses it:
                            // its password and every session end, and the address is now verified.
                            jdbc.update("UPDATE identity_account SET google_lookup_mac=?,google_linked_at=?,email_verified_at=?,password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?",
                                    googleMac, sql(now), sql(now), gate, accountId.toString());
                            seal(MoneySeals.Kind.EMAIL_PROVEN, accountId, emailMac);
                            MoneySeals.sealNone(jdbc, gate, MoneySeals.Kind.PASSWORD, accountId.toString());
                            jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, emailMac);
                            forgetCodes(accountId, now);
                            sessions.endAllSessions(accountId, now);
                        }
                        seal(MoneySeals.Kind.GOOGLE, accountId, googleMac);
                    } else {
                        sessions.asking().accept(com.waka.controls.AppService.SIGN_UPS);
                        accountId = UUID.randomUUID();
                        jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,google_lookup_mac,email_lookup_mac,email_cipher,email_key_id,email_verified_at,status,created_at,phone_verified_at,google_linked_at) VALUES (?,?,NULL,?,?,?,?,?,'ACTIVE',?,NULL,?)",
                                accountId.toString(), gate, googleMac, emailMac, cipher, cipher == null ? null : vault.keyId(),
                                emailMac == null ? null : sql(now), sql(now), sql(now));
                        seal(MoneySeals.Kind.GOOGLE, accountId, googleMac);
                        if (emailMac != null) {
                            seal(MoneySeals.Kind.EMAIL, accountId, emailMac);
                            seal(MoneySeals.Kind.EMAIL_PROVEN, accountId, emailMac);
                        }
                    }
                    return Outcome.opened(accountId, sessions.insertSession(accountId, "GOOGLE", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Internals ----

    private List<AccountRow> accounts(String column, String mac) {
        // column is one of two constants above, never a caller's value.
        return jdbc.query("SELECT id,status,email_lookup_mac,google_lookup_mac FROM identity_account WHERE gate_hash=? AND " + column + "=? FOR UPDATE",
                (rs, n) -> new AccountRow(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getString(4)), gate, mac);
    }

    /** Inside the gate lock. Codes expired for more than a day are forgotten, a few at a time. */
    private void limitCodes(String emailMac, String purpose, Instant now) {
        jdbc.update("DELETE FROM identity_email_code WHERE gate_hash=? AND expires_at<? LIMIT 200", gate, sql(now.minus(Duration.ofDays(1))));
        if (recentCodes(emailMac, purpose, now) >= policy.codesPerHour()) throw tooManyCodes(emailMac, purpose, now);
    }

    /**
     * The refusal of a code over this address's hourly limit, with the whole seconds until its oldest counted code
     * leaves the hour (simulation of 5 December 2026, E8: every 429 says when to try again).
     */
    private EmailException tooManyCodes(String emailMac, String purpose, Instant now) {
        long seconds = Duration.ofHours(1).toSeconds();
        int over = Math.max(0, recentCodes(emailMac, purpose, now) - policy.codesPerHour());
        var oldest = jdbc.query("SELECT created_at FROM identity_email_code WHERE gate_hash=? AND email_mac=? AND purpose=? AND created_at>? "
                        + "ORDER BY created_at LIMIT 1 OFFSET " + over,
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, emailMac, purpose, sql(now.minus(Duration.ofHours(1))));
        if (!oldest.isEmpty()) {
            long millis = Duration.between(now, oldest.getFirst().plus(Duration.ofHours(1))).toMillis();
            seconds = Math.max(1, (millis + 999) / 1000);
        }
        return new EmailException(EmailException.Code.RATE_LIMITED, seconds);
    }

    /**
     * Counts one e-mail in the service-wide budget ({@value #EMAILS_PER_HOUR} an hour, {@value #EMAILS_PER_DAY} a day,
     * see {@link EmailBudget}) before the work that sends it, and gives it back when no e-mail left. Over the budget:
     * RATE_LIMITED with the wait.
     */
    private <T> T sending(String network, EmailBudget.Use use, Supplier<T> work) {
        EmailBudget.Ticket ticket = sending.take(network, use);
        if (!ticket.counted()) throw new EmailException(EmailException.Code.RATE_LIMITED, ticket.waitSeconds());
        boolean sent = false;
        try {
            T result = work.get();
            sent = true;
            return result;
        } finally {
            if (!sent) sending.release(ticket);
        }
    }

    /** Counted per kind of code: requests for a new password cannot use up the sign-up codes, and the other way round. */
    private int recentCodes(String emailMac, String purpose, Instant now) {
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=? AND email_mac=? AND purpose=? AND created_at>?",
                Integer.class, gate, emailMac, purpose, sql(now.minus(Duration.ofHours(1))));
        return count == null ? 0 : count;
    }

    private void seal(MoneySeals.Kind kind, UUID account, String value) { MoneySeals.sealValues(jdbc, gate, kind, account.toString(), value); }
    private boolean genuine(MoneySeals.Kind kind, UUID account) { return MoneySeals.genuine(jdbc, gate, kind, account.toString()); }

    private CodeRow codeRow(UUID id, String purpose) {
        if (id == null) return null;
        var rows = jdbc.query("SELECT * FROM identity_email_code WHERE gate_hash=? AND id=? AND purpose=? FOR UPDATE",
                (rs, n) -> new CodeRow(UUID.fromString(rs.getString("id")), rs.getString("email_mac"),
                        rs.getString("account_id") == null ? null : UUID.fromString(rs.getString("account_id")),
                        rs.getString("context_hash"), rs.getString("code_mac"), rs.getString("pending_password"),
                        rs.getBytes("pending_email_cipher"), rs.getString("pending_email_key_id"), rs.getString("pending_phone_mac"),
                        rs.getInt("attempts"), instant(rs.getObject("expires_at", LocalDateTime.class)),
                        rs.getObject("used_at", LocalDateTime.class) != null, purpose),
                gate, id.toString(), purpose);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Null when the code is right; a wrong code counts one try, which is committed with the refusal. */
    private EmailException.Code check(CodeRow row, String context, String supplied, Instant now) {
        return check(row, context, supplied, now, row == null ? null : "SIGNUP".equals(row.purpose) ? row.pendingPassword : row.pendingPhoneMac);
    }

    /** {@code chosen}: what the code was made for, besides its row. */
    private EmailException.Code check(CodeRow row, String context, String supplied, Instant now, String chosen) {
        if (row == null || !SessionCrypto.equal(row.context, context)) return EmailException.Code.INVALID_CODE;
        if (row.used || !now.isBefore(row.expires) || row.attempts >= policy.maxAttempts()) return EmailException.Code.INVALID_CODE;
        if (tries.waitSeconds(row.id.toString()) > 0) return EmailException.Code.INVALID_CODE;
        // The code of a sign-up is good for the password chosen with it, that of a withdrawal number for this number only,
        // that of a change of address for the address it replaces.
        String expected = crypto.emailCodeHash(row.purpose, row.id.toString(), row.accountId == null ? null : row.accountId.toString(), row.emailMac,
                chosen, supplied);
        if (row.codeMac == null || !SessionCrypto.equal(row.codeMac, expected)) {
            tries.take(row.id.toString());
            jdbc.update("UPDATE identity_email_code SET attempts=attempts+1 WHERE gate_hash=? AND id=?", gate, row.id.toString());
            return EmailException.Code.INVALID_CODE;
        }
        return null;
    }

    private void markUsed(UUID id, Instant now) {
        jdbc.update("UPDATE identity_email_code SET used_at=?,code_mac=NULL,pending_password=NULL,pending_email_cipher=NULL,pending_email_key_id=NULL WHERE gate_hash=? AND id=?",
                sql(now), gate, id.toString());
    }

    private String decrypt(byte[] cipher, String emailMac) {
        if (cipher == null) throw failure(EmailException.Code.NO_EMAIL);
        byte[] plain = vault.decrypt(cipher, aad(emailMac));
        try { return new String(plain, StandardCharsets.UTF_8); } finally { Arrays.fill(plain, (byte) 0); }
    }

    private byte[] aad(String emailMac) { return ProfileCrypto.aad("waka-email-v1", gate, emailMac); }

    private void send(String address, Mail mail) {
        try { sender.send(new EmailSender.Message(address, mail.subject, mail.text)); }
        catch (Exception notSent) { throw failure(EmailException.Code.SERVICE_UNAVAILABLE); }
    }

    private void requireSender() { if (sender == null) throw failure(EmailException.Code.SERVICE_UNAVAILABLE); }

    private static String address(String email) {
        try { return EmailAddress.normalize(email); }
        catch (IllegalArgumentException invalid) { throw failure(EmailException.Code.INVALID_REQUEST); }
    }

    private static String code(char[] code) {
        if (code == null || code.length != 6) throw failure(EmailException.Code.INVALID_CODE);
        for (char c : code) if (c < '0' || c > '9') throw failure(EmailException.Code.INVALID_CODE);
        return new String(code);
    }

    private String newCode() { return String.format("%06d", random.nextInt(1_000_000)); }

    private static <T> T guarded(Supplier<T> operation) {
        try {
            if (TransactionSynchronizationManager.isActualTransactionActive()) throw failure(EmailException.Code.SERVICE_UNAVAILABLE);
            return operation.get();
        } catch (EmailException | AccountDeletionException | com.waka.controls.ServicePausedException | com.waka.controls.ExaminerAccountException known) { throw known; }
        catch (SessionException session) {
            throw failure(switch (session.code()) {
                case INVALID_REQUEST -> EmailException.Code.INVALID_REQUEST;
                case INVALID_PROOF, PROOF_ALREADY_USED, INVALID_SESSION -> EmailException.Code.INVALID_CREDENTIALS;
                default -> EmailException.Code.SERVICE_UNAVAILABLE;
            });
        } catch (org.springframework.dao.DuplicateKeyException race) {
            throw failure(EmailException.Code.EMAIL_ALREADY_USED);
        } catch (RuntimeException hidden) { throw failure(EmailException.Code.SERVICE_UNAVAILABLE); }
    }

    private static EmailException failure(EmailException.Code code) { return new EmailException(code); }
    private static LocalDateTime sql(Instant instant) { return LocalDateTime.ofInstant(instant, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }

    private record AccountRow(UUID id, String status, String emailMac, String googleMac) { }
    private record Snapshot(UUID id, String status, String hash, boolean locked) {
        @Override public String toString() { return "Snapshot[REDACTED]"; }
    }
    private record CodeRow(UUID id, String emailMac, UUID accountId, String context, String codeMac, String pendingPassword,
                           byte[] pendingCipher, String pendingKeyId, String pendingPhoneMac, int attempts, Instant expires, boolean used,
                           String purpose) {
        @Override public String toString() { return "EmailCodeRow[REDACTED]"; }
    }
    private record Outcome(UUID accountId, PersistentSessionService.Opened opened, EmailException.Code refusal) {
        static Outcome refused(EmailException.Code code) { return new Outcome(null, null, code); }
        static Outcome opened(UUID accountId, PersistentSessionService.Opened opened) { return new Outcome(accountId, opened, null); }
        SessionGrant grant(char[] token) {
            if (refusal != null) throw failure(refusal);
            return new SessionGrant(opened.sessionId(), accountId, opened.absolute(), opened.idle(), token);
        }
    }
    private record Mail(String subject, String text) { }

    /** The e-mails, in French, without any link (a link in a code e-mail is what phishing copies). */
    static final class Mails {
        static final String SUBJECT_PAYOUT_DONE = "Ton numéro de retrait Ouimoon a changé";
        private Mails() { }
        static Mail signupCode(String code) {
            return new Mail("Ton code Ouimoon : " + code, "Bienvenue sur Ouimoon.\n\nVoici ton code pour confirmer ton adresse e-mail :\n\n"
                    + code + "\n\nIl est valable 15 minutes. Ne le donne à personne : Ouimoon ne te le demandera jamais par téléphone.\n\n"
                    + "Si tu n'as pas demandé de compte, ignore cet e-mail.");
        }
        static Mail alreadyRegistered() {
            return new Mail("Tu as déjà un compte Ouimoon", "Quelqu'un, peut-être toi, a voulu créer un compte Ouimoon avec cette adresse.\n\n"
                    + "Tu as déjà un compte : connecte-toi avec ton adresse et ton mot de passe, ou choisis « Mot de passe oublié ».\n\n"
                    + "Si ce n'était pas toi, tu n'as rien à faire.");
        }
        static Mail resetCode(String code) {
            return new Mail("Ton code Ouimoon : " + code, "Voici ton code pour choisir un nouveau mot de passe :\n\n" + code
                    + "\n\nIl est valable 15 minutes. Ne le donne à personne.\n\n"
                    + "Si tu n'as rien demandé, ignore cet e-mail : ton mot de passe ne change pas.");
        }
        static Mail noAccount() {
            return new Mail("Ta demande sur Ouimoon", "Quelqu'un, peut-être toi, a demandé un nouveau mot de passe Ouimoon pour cette adresse.\n\n"
                    + "Aucun compte Ouimoon n'utilise cette adresse. Si tu as un compte, essaie avec une autre adresse ou avec Google.\n\n"
                    + "Si ce n'était pas toi, tu n'as rien à faire.");
        }
        static Mail payoutCode(String code, String phone) {
            String shown = phone.substring(0, phone.length() - 8) + " " + "•".repeat(4) + " " + phone.substring(phone.length() - 4);
            return new Mail("Ton code Ouimoon : " + code, "Voici ton code pour que tes retraits aillent au numéro " + shown + " :\n\n" + code
                    + "\n\nIl est valable 15 minutes. Ne le donne à personne.\n\n"
                    + "Si ce n'est pas toi, ne fais rien et change ton mot de passe tout de suite.");
        }
        static Mail confirmationCode(String code) {
            return new Mail("Ton code Ouimoon : " + code, "Voici ton code pour confirmer l'adresse e-mail de ton compte Ouimoon :\n\n" + code
                    + "\n\nIl est valable 15 minutes. Ne le donne à personne.\n\n"
                    + "Si tu n'as rien demandé, ignore cet e-mail : quelqu'un a peut-être tapé ton adresse par erreur.");
        }
        static Mail changeCode(String code) {
            return new Mail("Ton code Ouimoon : " + code, "Voici ton code pour que ton compte Ouimoon utilise cette adresse e-mail :\n\n" + code
                    + "\n\nIl est valable 15 minutes. Ne le donne à personne.\n\n"
                    + "Si tu n'as rien demandé, ignore cet e-mail : rien ne change.");
        }
        /** The same words whether the address has an account or is awaited in the team. */
        static Mail addressNotAvailable() {
            return new Mail("Ta demande sur Ouimoon", "Quelqu'un, peut-être toi, a voulu utiliser cette adresse e-mail pour son compte Ouimoon.\n\n"
                    + "Cette adresse ne peut pas passer sur un autre compte. Si elle a déjà son compte Ouimoon, connecte-toi avec elle. "
                    + "Sinon, choisis une autre adresse.\n\nSi ce n'était pas toi, tu n'as rien à faire.");
        }
        /** To the former address, when it was confirmed: no link, no code, and not the new address. */
        static Mail addressChanged() {
            return new Mail("L'adresse de ton compte Ouimoon a changé", "Ton compte Ouimoon n'utilise plus cette adresse e-mail : une autre l'a remplacée. "
                    + "Les autres appareils ont été déconnectés, et le numéro de retrait ne peut pas changer pendant 2 jours.\n\n"
                    + "Si c'est toi, tu n'as rien à faire.\n\n"
                    + "Si ce n'est pas toi, écris tout de suite à l'assistance, depuis cette adresse : assistance@ouimoon.com. "
                    + "L'équipe peut bloquer le compte.");
        }
        static Mail deletionCode(String code) {
            return new Mail("Ton code Ouimoon : " + code, "Voici ton code pour confirmer la suppression de ton compte Ouimoon :\n\n" + code
                    + "\n\nIl est valable 15 minutes. Ne le donne à personne.\n\n"
                    + "Si tu n'as rien demandé, ignore cet e-mail et change ton mot de passe : ton compte reste tel quel.");
        }
        static Mail requestCode(String code, long offeredXaf) {
            String offer = offeredXaf <= 0 ? "" : "Il te reste " + francs(offeredXaf) + " sur ton compte, trop peu pour un retrait. En renvoyant "
                    + "ce code, tu renonces à ces " + francs(offeredXaf) + " : ils restent dans la comptabilité d'Ouimoon.\n\n";
            return new Mail("Ton code Ouimoon : " + code, "L'équipe Ouimoon a reçu une demande de suppression du compte qui utilise cette adresse.\n\n"
                    + "Si c'est toi, envoie ce code à l'équipe, en réponse à son e-mail :\n\n" + code
                    + "\n\nIl est valable 3 jours. Ton compte sera alors fermé tout de suite, puis supprimé 30 jours plus tard.\n\n" + offer
                    + "Si tu n'as rien demandé, ne réponds pas : ton compte reste tel quel. Par prudence, change ton mot de passe.");
        }
        /** Francs as the app writes them: thousands apart by a narrow no-break space. */
        static String francs(long amount) {
            return String.valueOf(amount).replaceAll("\\B(?=(\\d{3})+(?!\\d))", "\u202f") + " F";
        }
        static Mail requestNoAccount() {
            return new Mail("Ta demande à Ouimoon", "L'équipe Ouimoon a reçu une demande de suppression de compte pour cette adresse.\n\n"
                    + "Aucun compte Ouimoon n'utilise cette adresse : il n'y a rien à supprimer. Si ton compte utilise une autre adresse, "
                    + "donne-la à l'équipe.\n\nSi ce n'était pas toi, tu n'as rien à faire.");
        }
        static Mail deletionScheduled(Instant dueAt) {
            String day = java.time.format.DateTimeFormatter.ofPattern("d MMMM yyyy", java.util.Locale.FRENCH)
                    .withZone(java.time.ZoneId.of("Africa/Douala")).format(dueAt);
            return new Mail("Ton compte Ouimoon sera supprimé le " + day, "Ton compte Ouimoon est fermé : plus personne ne peut s'en servir.\n\n"
                    + "Il sera supprimé pour de bon le " + day + ". Tu as changé d'avis ? Reconnecte-toi avant cette date, avec ton adresse "
                    + "et ton mot de passe ou avec Google : la suppression est annulée et tu retrouves ton compte.\n\n"
                    + "Après la suppression, Ouimoon garde, sans ton nom ni ton adresse e-mail : les paiements et les écritures comptables, "
                    + "tes courses et tes voyages (dates, lieux de départ et d'arrivée) et les messages de tes signalements. Si tu étais "
                    + "chauffeur, ton dossier chauffeur (pièces et photos) reste dans un espace privé et n'est plus utilisé.\n\n"
                    + "Si ce n'est pas toi qui as demandé la suppression, reconnecte-toi tout de suite et change ton mot de passe.");
        }
        static String payoutChanged() {
            return "Ton numéro de retrait vient d'être changé sur Ouimoon.\n\n"
                    + "Si ce n'est pas toi, change ton mot de passe tout de suite et écris-nous depuis l'application.";
        }
    }

    @Override public String toString() { return "EmailAccounts[REDACTED]"; }
}
