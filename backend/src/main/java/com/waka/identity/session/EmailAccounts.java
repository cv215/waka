package com.waka.identity.session;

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
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;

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

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction;
    private final SessionCrypto crypto;
    private final ProfileCrypto vault;
    private final PasswordHasher passwords;
    private final EmailSender sender;
    private final Policy policy;
    private final SecureRandom random;
    private final String gate;

    /** @param sender null when no e-mail service is configured: every operation that sends a code answers 503 */
    public EmailAccounts(PersistentSessionService sessions, ProfileCrypto vault, PasswordHasher passwords, EmailSender sender,
            Policy policy, SecureRandom random) {
        this.sessions = Objects.requireNonNull(sessions);
        this.vault = Objects.requireNonNull(vault);
        if (vault.reusesSessionKey(sessions)) throw new IllegalArgumentException("EMAIL_KEYS_REUSED");
        this.passwords = Objects.requireNonNull(passwords);
        this.sender = sender;
        this.policy = Objects.requireNonNull(policy);
        this.random = Objects.requireNonNull(random);
        this.jdbc = sessions.jdbcTemplate();
        this.transaction = sessions.transactionTemplate();
        this.crypto = sessions.sessionCrypto();
        this.gate = sessions.identityGateHash();
    }

    public boolean sending() { return sender != null; }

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
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client);
            if (recentCodes(emailMac, "SIGNUP", sessions.currentTime()) >= policy.codesPerHour()) throw failure(EmailException.Code.RATE_LIMITED);
            String hash = passwords.hash(password);
            byte[] cipher = vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(emailMac));
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = transaction.execute(status -> {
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
                    return Outcome.opened(accountId, sessions.insertSession(accountId, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    /** Sends a code to confirm the address (or a "you already have an account" e-mail); the answer is the same. */
    public UUID startSignup(String email, char[] password, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = address(email);
            if (!PasswordHasher.acceptable(password, address)) throw failure(EmailException.Code.WEAK_PASSWORD);
            requireSender();
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client);
            // A cheap look first: no slow hash for an address that has already had its codes this hour.
            if (recentCodes(emailMac, "SIGNUP", sessions.currentTime()) >= policy.codesPerHour()) throw failure(EmailException.Code.RATE_LIMITED);
            String hash = passwords.hash(password);
            byte[] cipher = vault.encrypt(address.getBytes(StandardCharsets.UTF_8), aad(emailMac));
            String code = newCode();
            UUID id = UUID.randomUUID();
            boolean taken = transaction.execute(status -> {
                sessions.lockGate();
                Instant now = sessions.currentTime();
                limitCodes(emailMac, "SIGNUP", now);
                boolean used =!jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=?",
                        (rs, n) -> rs.getString(1), gate, emailMac).isEmpty();
                jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_password,pending_email_cipher,pending_email_key_id,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'SIGNUP',?,NULL,?,?,?,?,?,NULL,0,?,?)",
                        id.toString(), gate, emailMac, context, used ? null : crypto.emailCodeHash(id.toString(), code),
                        used ? null : hash, used ? null : cipher, used ? null : vault.keyId(), sql(now), sql(now.plus(policy.codeLifetime())));
                return used;
            });
            send(address, taken ? Mails.alreadyRegistered() : Mails.signupCode(code));
            return id;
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
                Outcome outcome = transaction.execute(status -> {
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
            Snapshot snapshot = transaction.execute(status -> {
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
            boolean right = passwords.matches(password, snapshot.hash) && "ACTIVE".equals(snapshot.status);
            if (!right) throw failure(EmailException.Code.INVALID_CREDENTIALS);
            String upgraded = passwords.outdated(snapshot.hash) ? passwords.hash(password) : null;
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                Outcome outcome = transaction.execute(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    var current = jdbc.query("SELECT status,password_hash FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                            (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, snapshot.id.toString());
                    // The password changed, or the account was closed, between the check and now.
                    if (current.isEmpty() || !"ACTIVE".equals(current.getFirst()[0]) || !snapshot.hash.equals(current.getFirst()[1])) {
                        return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                    }
                    jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, emailMac);
                    if (upgraded != null) {
                        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", upgraded, gate, snapshot.id.toString());
                    }
                    return Outcome.opened(snapshot.id, sessions.insertSession(snapshot.id, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Forgotten password ----

    /** Sends a code when the address has an account; answers the same way when it has none. */
    public UUID startReset(String email, String client) {
        return guarded(() -> {
            PersistentSessionService.checkClient(client);
            String address = address(email);
            requireSender();
            String emailMac = crypto.emailHash(address), context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            boolean known = transaction.execute(status -> {
                sessions.lockGate();
                Instant now = sessions.currentTime();
                limitCodes(emailMac, "RESET", now);
                var accounts =jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=? AND status='ACTIVE'",
                        (rs, n) -> rs.getString(1), gate, emailMac);
                jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,attempts,created_at,expires_at) VALUES (?,?,'RESET',?,?,?,?,0,?,?)",
                        id.toString(), gate, emailMac, accounts.isEmpty() ? null : accounts.getFirst(), context,
                        accounts.isEmpty() ? null : crypto.emailCodeHash(id.toString(), code), sql(now), sql(now.plus(policy.codeLifetime())));
                return !accounts.isEmpty();
            });
            // An unknown address also gets an e-mail (with no code): the answer takes as long, and fails the same way.
            send(address, known ? Mails.resetCode(code) : Mails.noAccount());
            return id;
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
                Outcome outcome = transaction.execute(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    CodeRow row = codeRow(codeId, "RESET");
                    EmailException.Code refusal = check(row, context, supplied, now);
                    if (refusal != null) return Outcome.refused(refusal);
                    var accounts = jdbc.query("SELECT status,email_cipher FROM identity_account WHERE gate_hash=? AND id=? AND email_lookup_mac=? FOR UPDATE",
                            (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, row.accountId.toString(), row.emailMac);
                    if (accounts.isEmpty() || !"ACTIVE".equals(accounts.getFirst()[0])) {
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
                    jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, row.emailMac);
                    // Other codes still waiting for this address stop working too.
                    jdbc.update("UPDATE identity_email_code SET used_at=?,code_mac=NULL,pending_password=NULL,pending_email_cipher=NULL,pending_email_key_id=NULL WHERE gate_hash=? AND email_mac=? AND purpose IN ('SIGNUP','RESET') AND used_at IS NULL",
                            sql(now), gate, row.emailMac);
                    sessions.endAllSessions(row.accountId, now);
                    return Outcome.opened(row.accountId, sessions.insertSession(row.accountId, "EMAIL", tokenHash, context, now));
                });
                return outcome.grant(token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    // ---- Withdrawal number (founder, 4 December 2026: no SMS; a code by e-mail instead) ----

    /** Sends to the account's address a code that sets (or replaces) its withdrawal number. */
    public UUID startPayoutNumber(char[] token, String client, String phoneNumber) {
        return guarded(() -> {
            String phone;
            try { phone = CameroonMobilePhoneFormat.normalize(phoneNumber); }
            catch (IllegalArgumentException invalid) { throw failure(EmailException.Code.INVALID_REQUEST); }
            requireSender();
            String phoneMac = crypto.phoneHash(phone), context = crypto.contextHash(client), code = newCode();
            UUID id = UUID.randomUUID();
            Object[] outcome = sessions.withAuthenticatedSession(token, client, session -> {
                Instant now = sessions.currentTime();
                var accounts = jdbc.query("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                        (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, session.accountId().toString());
                if (accounts.isEmpty() || accounts.getFirst()[0] == null) return new Object[] { EmailException.Code.NO_EMAIL, null };
                String emailMac = (String) accounts.getFirst()[0];
                // The limit comes first: an account cannot try number after number to learn which ones are taken.
                if (recentCodes(emailMac, "PAYOUT", now) >= policy.codesPerHour()) return new Object[] { EmailException.Code.RATE_LIMITED, null };
                var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=?",
                        (rs, n) -> rs.getString(1), gate, phoneMac);
                if (!owners.isEmpty() && !owners.getFirst().equals(session.accountId().toString())) {
                    jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'PAYOUT',?,?,?,NULL,?,0,?,?)",
                            id.toString(), gate, emailMac, session.accountId().toString(), context, phoneMac, sql(now), sql(now.plus(policy.codeLifetime())));
                    return new Object[] { EmailException.Code.PHONE_ALREADY_USED, null };
                }
                jdbc.update("INSERT INTO identity_email_code (id,gate_hash,purpose,email_mac,account_id,context_hash,code_mac,pending_phone_mac,attempts,created_at,expires_at) VALUES (?,?,'PAYOUT',?,?,?,?,?,0,?,?)",
                        id.toString(), gate, emailMac, session.accountId().toString(), context, crypto.emailCodeHash(id.toString(), code),
                        phoneMac, sql(now), sql(now.plus(policy.codeLifetime())));
                return new Object[] { null, decrypt((byte[]) accounts.getFirst()[1], emailMac) };
            });
            if (outcome[0] != null) throw failure((EmailException.Code) outcome[0]);
            send((String) outcome[1], Mails.payoutCode(code, phone));
            return id;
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
                var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=? FOR UPDATE",
                        (rs, n) -> rs.getString(1), gate, row.pendingPhoneMac);
                if (!owners.isEmpty() && !owners.getFirst().equals(row.accountId.toString())) {
                    return new Object[] { EmailException.Code.PHONE_ALREADY_USED, null };
                }
                var cipher = jdbc.query("SELECT email_cipher FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                        (rs, n) -> rs.getBytes(1), gate, row.accountId.toString());
                // The code reached the account's address: the address is verified too.
                jdbc.update("UPDATE identity_account SET phone_lookup_mac=?,phone_verified_at=?,email_verified_at=COALESCE(email_verified_at,?) WHERE gate_hash=? AND id=?",
                        row.pendingPhoneMac, sql(now), sql(now), gate, row.accountId.toString());
                return new Object[] { null, decrypt(cipher.getFirst(), row.emailMac) };
            });
            if (outcome[0] != null) throw failure((EmailException.Code) outcome[0]);
            // A warning to the address: if this was not the account's owner, they know at once.
            try { sender.send(new EmailSender.Message((String) outcome[1], Mails.SUBJECT_PAYOUT_DONE, Mails.payoutChanged())); }
            catch (Exception notSent) { /* the change is done; the warning is a courtesy */ }
            return Boolean.TRUE;
        });
    }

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
                Outcome outcome = transaction.execute(status -> {
                    sessions.lockGate();
                    Instant now = sessions.currentTime();
                    sessions.useGoogle(googleSubject, idToken, tokenExpiresAt, now);
                    String googleMac = crypto.googleHash(googleSubject);
                    var byGoogle = accounts("google_lookup_mac", googleMac);
                    var byEmail = emailMac == null ? List.<AccountRow>of() : accounts("email_lookup_mac", emailMac);
                    UUID accountId;
                    if (!byGoogle.isEmpty()) {
                        AccountRow account = byGoogle.getFirst();
                        if (!"ACTIVE".equals(account.status)) return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                        accountId = account.id;
                        if (account.emailMac == null && emailMac != null && byEmail.isEmpty()) {
                            jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=?,email_key_id=?,email_verified_at=? WHERE gate_hash=? AND id=?",
                                    emailMac, cipher, vault.keyId(), sql(now), gate, accountId.toString());
                        }
                    } else if (!byEmail.isEmpty()) {
                        AccountRow account = byEmail.getFirst();
                        if (!"ACTIVE".equals(account.status)) return Outcome.refused(EmailException.Code.INVALID_CREDENTIALS);
                        // The address already belongs to an account opened with another Google account.
                        if (account.googleMac != null) return Outcome.refused(EmailException.Code.EMAIL_ALREADY_USED);
                        accountId = account.id;
                        Boolean verified = jdbc.queryForObject("SELECT email_verified_at IS NOT NULL FROM identity_account WHERE gate_hash=? AND id=?",
                                Boolean.class, gate, accountId.toString());
                        if (Boolean.TRUE.equals(verified)) {
                            jdbc.update("UPDATE identity_account SET google_linked_at=?,google_lookup_mac=? WHERE gate_hash=? AND id=?",
                                    sql(now), googleMac, gate, accountId.toString());
                        } else {
                            // Google proves the address; whoever opened the account under it without proof loses it:
                            // its password and every session end, and the address is now verified.
                            jdbc.update("UPDATE identity_account SET google_lookup_mac=?,google_linked_at=?,email_verified_at=?,password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?",
                                    googleMac, sql(now), sql(now), gate, accountId.toString());
                            jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, emailMac);
                            sessions.endAllSessions(accountId, now);
                        }
                    } else {
                        accountId = UUID.randomUUID();
                        jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,google_lookup_mac,email_lookup_mac,email_cipher,email_key_id,email_verified_at,status,created_at,phone_verified_at,google_linked_at) VALUES (?,?,NULL,?,?,?,?,?,'ACTIVE',?,NULL,?)",
                                accountId.toString(), gate, googleMac, emailMac, cipher, cipher == null ? null : vault.keyId(),
                                emailMac == null ? null : sql(now), sql(now), sql(now));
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
        if (recentCodes(emailMac, purpose, now) >= policy.codesPerHour()) throw failure(EmailException.Code.RATE_LIMITED);
    }

    /** Counted per kind of code: requests for a new password cannot use up the sign-up codes, and the other way round. */
    private int recentCodes(String emailMac, String purpose, Instant now) {
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=? AND email_mac=? AND purpose=? AND created_at>?",
                Integer.class, gate, emailMac, purpose, sql(now.minus(Duration.ofHours(1))));
        return count == null ? 0 : count;
    }

    private CodeRow codeRow(UUID id, String purpose) {
        if (id == null) return null;
        var rows = jdbc.query("SELECT * FROM identity_email_code WHERE gate_hash=? AND id=? AND purpose=? FOR UPDATE",
                (rs, n) -> new CodeRow(UUID.fromString(rs.getString("id")), rs.getString("email_mac"),
                        rs.getString("account_id") == null ? null : UUID.fromString(rs.getString("account_id")),
                        rs.getString("context_hash"), rs.getString("code_mac"), rs.getString("pending_password"),
                        rs.getBytes("pending_email_cipher"), rs.getString("pending_email_key_id"), rs.getString("pending_phone_mac"),
                        rs.getInt("attempts"), instant(rs.getObject("expires_at", LocalDateTime.class)),
                        rs.getObject("used_at", LocalDateTime.class) != null),
                gate, id.toString(), purpose);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Null when the code is right; a wrong code counts one try, which is committed with the refusal. */
    private EmailException.Code check(CodeRow row, String context, String supplied, Instant now) {
        if (row == null || !SessionCrypto.equal(row.context, context)) return EmailException.Code.INVALID_CODE;
        if (row.used || !now.isBefore(row.expires) || row.attempts >= policy.maxAttempts()) return EmailException.Code.INVALID_CODE;
        String expected = crypto.emailCodeHash(row.id.toString(), supplied);
        if (row.codeMac == null || !SessionCrypto.equal(row.codeMac, expected)) {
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
        } catch (EmailException known) { throw known; }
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
                           byte[] pendingCipher, String pendingKeyId, String pendingPhoneMac, int attempts, Instant expires, boolean used) {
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
        static String payoutChanged() {
            return "Ton numéro de retrait vient d'être changé sur Ouimoon.\n\n"
                    + "Si ce n'est pas toi, change ton mot de passe tout de suite et écris-nous depuis l'application.";
        }
    }

    @Override public String toString() { return "EmailAccounts[REDACTED]"; }
}
