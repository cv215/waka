package com.waka.identity.session;

import com.waka.finance.MoneySeals;
import com.waka.identity.otp.OtpException;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Supplier;
import java.util.function.Function;
import javax.sql.DataSource;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;

/** Internal production core only. No bean, HTTP authentication, role or SMS activation. */
public final class PersistentSessionService {
    public record AuthenticatedSession(UUID accountId, UUID sessionId,
            Instant absoluteExpiresAt, Instant idleExpiresAt, Instant serverTime) {
        @Override public String toString() { return "AuthenticatedSession[REDACTED]"; }
    }
    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction, reading;
    /** How long a request waits for its turn, at most; then the person is told to try again. */
    private static final long TURN_SECONDS = 5;
    private final java.util.concurrent.locks.ReentrantLock turn = new java.util.concurrent.locks.ReentrantLock(true);
    private final PersistedOtpProofVerifier proofVerifier;
    private final SessionCrypto crypto;
    private final SessionPolicy policy;
    private final Clock clock;
    private final String gate;
    private final SessionRecoveryPolicy recoveryPolicy;
    private final SessionRecoveryCrypto recoveryCrypto;

    public PersistentSessionService(JdbcTemplate jdbc, DataSourceTransactionManager manager,
            PersistedOtpProofVerifier proofVerifier, SessionCrypto crypto, SessionPolicy policy, Clock clock) {
        this(jdbc, manager, proofVerifier, crypto, policy, clock, null, null);
    }

    public PersistentSessionService(JdbcTemplate jdbc, DataSourceTransactionManager manager,
            PersistedOtpProofVerifier proofVerifier, SessionCrypto crypto, SessionPolicy policy, Clock clock,
            SessionRecoveryPolicy recoveryPolicy, SessionRecoveryCrypto recoveryCrypto) {
        this.jdbc = Objects.requireNonNull(jdbc);
        Objects.requireNonNull(manager);
        this.proofVerifier = Objects.requireNonNull(proofVerifier);
        this.crypto = Objects.requireNonNull(crypto);
        this.policy = Objects.requireNonNull(policy);
        this.clock = Objects.requireNonNull(clock);
        if ((recoveryPolicy == null) != (recoveryCrypto == null)
                || (recoveryCrypto != null && recoveryCrypto.reusesIdentityKey(crypto))) {
            throw new IllegalArgumentException("INVALID_SESSION_RECOVERY_DEPENDENCIES");
        }
        this.recoveryPolicy = recoveryPolicy;
        this.recoveryCrypto = recoveryCrypto;
        if (jdbc.getDataSource() == null || jdbc.getDataSource() != manager.getDataSource()
                || !proofVerifier.usesDataSource(jdbc.getDataSource()) || !proofVerifier.usesClock(clock)) {
            throw new IllegalArgumentException("SESSION_DEPENDENCIES_MISMATCH");
        }
        gate = crypto.gateHash();
        transaction = new TransactionTemplate(manager);
        transaction.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        transaction.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        // One state of the database for the whole read, and MySQL refuses any write in it.
        reading = new TransactionTemplate(manager);
        reading.setIsolationLevel(TransactionDefinition.ISOLATION_REPEATABLE_READ);
        reading.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        reading.setReadOnly(true);
    }

    public SessionGrant open(PersistentOtpService.Proof proof, String client, String phoneNumber) {
        return safe(() -> {
            validateClient(client);
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token);
                String contextHash = crypto.contextHash(client);
                Descriptor descriptor = inTurn(status -> {
                    lock();
                    var verified = proofVerifier.lockAndVerify(proof, client, phoneNumber);
                    Instant now = now();
                    if (!now.isBefore(verified.proofExpiresAt())) throw failure(SessionException.Code.INVALID_PROOF);
                    return create(proof, verified.normalizedPhone(), tokenHash, contextHash, now);
                });
                return new SessionGrant(descriptor.sessionId, descriptor.accountId, descriptor.absolute, descriptor.idle, token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    /** Caller must first run OTP verifyBound with the same key, client, phone and code on every attempt. */
    public SessionGrant openOrReplay(PersistentOtpService.Proof proof, String client, String phoneNumber, UUID verifyKey) {
        return safe(() -> {
            validateClient(client);
            if (verifyKey == null) throw failure(SessionException.Code.INVALID_REQUEST);
            if (recoveryPolicy == null) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
            char[][] secret = { null };
            try {
                OpenOutcome outcome = inTurn(status -> {
                    lock();
                    var verified = proofVerifier.lockAndVerify(proof, client, phoneNumber, verifyKey);
                    Instant current = now();
                    if (!current.isBefore(verified.proofExpiresAt())) throw failure(SessionException.Code.INVALID_PROOF);
                    String request = crypto.recoveryRequestHash(client, verifyKey);
                    String context = crypto.contextHash(client);
                    String payload = crypto.recoveryPayloadHash(proof.challengeId(), proof.proofId(), context,
                            crypto.phoneHash(verified.normalizedPhone()), verified.verificationBinding());
                    Recovery previous = recovery(request);
                    if (previous != null) {
                        if (!SessionCrypto.equal(previous.payload, payload)) {
                            throw failure(SessionException.Code.IDEMPOTENCY_KEY_REUSED);
                        }
                        Row row = findById(previous.sessionId);
                        if (row == null || !SessionCrypto.equal(row.contextHash, context)
                                || !proof.challengeId().equals(row.challengeId) || !proof.proofId().equals(row.proofId)) {
                            throw failure(SessionException.Code.INVALID_PROOF);
                        }
                        if (!usable(row, current)) {
                            expireIfDue(row, current); eraseRecovery(row.id);
                            return new OpenOutcome(null, SessionException.Code.INVALID_SESSION);
                        }
                        if (!current.isBefore(previous.expires) || previous.cipher == null) {
                            eraseRecovery(row.id);
                            return new OpenOutcome(null, SessionException.Code.RECOVERY_EXPIRED);
                        }
                        if (!recoveryCrypto.keyId().equals(previous.keyId)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
                        secret[0] = recoveryCrypto.decrypt(previous.cipher, aad(previous));
                        if (!SessionCrypto.equal(crypto.tokenHash(secret[0]), row.tokenHash)) {
                            throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
                        }
                        // A response retry is not activity: no last_seen, idle or absolute deadline changes.
                        return new OpenOutcome(new Descriptor(row.id, row.accountId, row.absolute, row.idle), null);
                    }
                    secret[0] = crypto.newToken();
                    Descriptor descriptor = create(proof, verified.normalizedPhone(), crypto.tokenHash(secret[0]), context, current);
                    Instant expiry = earliest(current.plus(recoveryPolicy.lifetime()), verified.proofExpiresAt(),
                            descriptor.absolute, descriptor.idle);
                    Recovery created = new Recovery(request, payload, descriptor.sessionId, recoveryCrypto.keyId(), null, current, expiry);
                    byte[] encrypted = recoveryCrypto.encrypt(secret[0], aad(created));
                    try {
                        jdbc.update("INSERT INTO identity_session_recovery (request_hash,gate_hash,payload_mac,session_id,key_id,token_cipher,created_at,expires_at) VALUES (?,?,?,?,?,?,?,?)",
                                request, gate, payload, descriptor.sessionId.toString(), created.keyId, encrypted, sql(current), sql(expiry));
                    } finally { Arrays.fill(encrypted, (byte) 0); }
                    return new OpenOutcome(descriptor, null);
                });
                if (outcome.refusal != null) throw failure(outcome.refusal);
                Descriptor d = outcome.descriptor;
                return new SessionGrant(d.sessionId, d.accountId, d.absolute, d.idle, secret[0]);
            } finally { if (secret[0] != null) Arrays.fill(secret[0], '\0'); }
        });
    }

    // ---- Google (founder, 3 December 2026) ----

    /**
     * Opens a session for a Google sign-in already checked by GoogleIdTokenVerifier. The account is the one linked to
     * this Google account, or a new one. Each Google token opens at most one session, until it expires.
     */
    public SessionGrant openGoogle(String googleSubject, String idToken, Instant tokenExpiresAt, String client) {
        return safe(() -> {
            validateClient(client);
            validateGoogle(googleSubject, idToken, tokenExpiresAt);
            char[] token = crypto.newToken();
            try {
                String tokenHash = crypto.tokenHash(token), contextHash = crypto.contextHash(client);
                Descriptor descriptor = inTurn(status -> {
                    lock();
                    Instant current = now();
                    useGoogleToken(idToken, tokenExpiresAt, current);
                    String googleHash = crypto.googleHash(googleSubject);
                    var accounts = jdbc.query("SELECT id,status FROM identity_account WHERE gate_hash=? AND google_lookup_mac=? FOR UPDATE",
                            (rs, n) -> new Account(UUID.fromString(rs.getString("id")), rs.getString("status")), gate, googleHash);
                    UUID accountId;
                    if (accounts.isEmpty()) {
                        accountId = UUID.randomUUID();
                        jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,google_lookup_mac,status,created_at,phone_verified_at,google_linked_at) VALUES (?,?,NULL,?,'ACTIVE',?,NULL,?)",
                                accountId.toString(), gate, googleHash, sql(current), sql(current));
                        MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.GOOGLE, accountId.toString(), googleHash);
                    } else {
                        if (!"ACTIVE".equals(accounts.getFirst().status)) throw failure(SessionException.Code.INVALID_SESSION);
                        accountId = accounts.getFirst().id;
                        if (!genuine(MoneySeals.Kind.GOOGLE, accountId)) throw failure(SessionException.Code.INVALID_SESSION);
                    }
                    Opened opened = insertSession(accountId, "GOOGLE", tokenHash, contextHash, current);
                    return new Descriptor(opened.sessionId, accountId, opened.absolute, opened.idle);
                });
                return new SessionGrant(descriptor.sessionId, descriptor.accountId, descriptor.absolute, descriptor.idle, token);
            } finally { Arrays.fill(token, '\0'); }
        });
    }

    /** Links a Google account to the signed-in account, so that both open it. A Google account opens one account only. */
    public void linkGoogle(char[] token, String client, String googleSubject, String idToken, Instant tokenExpiresAt) {
        validateGoogle(googleSubject, idToken, tokenExpiresAt);
        withAuthenticatedSession(token, client, session -> {
            useGoogleToken(idToken, tokenExpiresAt, now());
            String googleHash = crypto.googleHash(googleSubject);
            var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND google_lookup_mac=? FOR UPDATE",
                    (rs, n) -> UUID.fromString(rs.getString(1)), gate, googleHash);
            if (!owners.isEmpty()) {
                if (owners.getFirst().equals(session.accountId())) return Boolean.TRUE;
                throw failure(SessionException.Code.GOOGLE_ALREADY_USED);
            }
            var current = jdbc.query("SELECT google_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, session.accountId().toString());
            if (current.isEmpty() || current.getFirst() != null) throw failure(SessionException.Code.ALREADY_LINKED);
            jdbc.update("UPDATE identity_account SET google_lookup_mac=?,google_linked_at=? WHERE gate_hash=? AND id=?",
                    googleHash, sql(now()), gate, session.accountId().toString());
            MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.GOOGLE, session.accountId().toString(), googleHash);
            return Boolean.TRUE;
        });
    }

    /**
     * Adds a number, proved by an SMS code, to a signed-in account that has none (an account opened with Google), so that
     * withdrawals can go to it. The proof is used once, like for a sign-in.
     */
    public void linkPhone(char[] token, String client, PersistentOtpService.Proof proof, String phoneNumber) {
        withAuthenticatedSession(token, client, session -> {
            var verified = proofVerifier.lockAndVerify(proof, client, phoneNumber);
            Instant current = now();
            if (!current.isBefore(verified.proofExpiresAt())) throw failure(SessionException.Code.INVALID_PROOF);
            if (!jdbc.query("SELECT id FROM identity_session WHERE source_challenge_id=? OR source_proof_id=?",
                    (rs, n) -> rs.getString("id"), proof.challengeId().toString(), proof.proofId().toString()).isEmpty()) {
                throw failure(SessionException.Code.PROOF_ALREADY_USED);
            }
            String phoneHash = crypto.phoneHash(verified.normalizedPhone());
            var owners = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=? FOR UPDATE",
                    (rs, n) -> UUID.fromString(rs.getString(1)), gate, phoneHash);
            if (!owners.isEmpty() && !owners.getFirst().equals(session.accountId())) throw failure(SessionException.Code.PHONE_ALREADY_USED);
            var currentPhone = jdbc.query("SELECT phone_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, session.accountId().toString());
            if (currentPhone.isEmpty() || (currentPhone.getFirst() != null && owners.isEmpty())) throw failure(SessionException.Code.ALREADY_LINKED);
            jdbc.update("UPDATE identity_account SET phone_lookup_mac=?,phone_verified_at=? WHERE gate_hash=? AND id=?",
                    phoneHash, sql(current), gate, session.accountId().toString());
            MoneySeals.sealFirst(jdbc, gate, MoneySeals.Kind.PHONE, session.accountId().toString());
            // A closed session records the proof as used, with the same unique markers as a sign-in.
            char[] unused = crypto.newToken();
            String unusedHash;
            try { unusedHash = crypto.tokenHash(unused); } finally { Arrays.fill(unused, '\0'); }
            jdbc.update("INSERT INTO identity_session (id,gate_hash,account_id,token_hash,context_hash,source_kind,source_challenge_id,source_proof_id,created_at,last_seen_at,absolute_expires_at,idle_expires_at,idle_timeout_micros,ended_at,end_reason) VALUES (?,?,?,?,?,'PHONE',?,?,?,?,?,?,?,?,'REVOKED')",
                    UUID.randomUUID().toString(), gate, session.accountId().toString(), unusedHash,
                    crypto.contextHash(client), proof.challengeId().toString(), proof.proofId().toString(), sql(current), sql(current),
                    sql(current.plus(Duration.ofSeconds(1))), sql(current.plus(Duration.ofSeconds(1))), 1_000_000L, sql(current));
            return Boolean.TRUE;
        });
    }

    /**
     * How the signed-in account can be opened, and what it has: a withdrawal number ({@code phone}), a Google account,
     * an e-mail address and a password (K41).
     */
    public record SignInMethods(boolean phone, boolean google, boolean email, boolean password) {
        public SignInMethods(boolean phone, boolean google) { this(phone, google, false, false); }
    }
    public SignInMethods signInMethods(char[] token, String client) {
        return withAuthenticatedSession(token, client, session -> jdbc.query(
                "SELECT phone_lookup_mac IS NOT NULL AS phone, google_lookup_mac IS NOT NULL AS google, email_lookup_mac IS NOT NULL AS email, password_hash IS NOT NULL AS pw FROM identity_account WHERE gate_hash=? AND id=?",
                (rs, n) -> new SignInMethods(rs.getBoolean("phone"), rs.getBoolean("google"), rs.getBoolean("email"), rs.getBoolean("pw")),
                gate, session.accountId().toString()).getFirst());
    }

    // ---- Hooks for EmailAccounts (K41): same package, same gate, same transactions ----

    JdbcTemplate jdbcTemplate() { return jdbc; }
    TransactionTemplate transactionTemplate() { return transaction; }
    SessionCrypto sessionCrypto() { return crypto; }
    void lockGate() { lock(); }
    Instant currentTime() { return now(); }
    static void checkClient(String client) { validateClient(client); }
    void useGoogle(String googleSubject, String idToken, Instant tokenExpiresAt, Instant current) {
        validateGoogle(googleSubject, idToken, tokenExpiresAt);
        useGoogleToken(idToken, tokenExpiresAt, current);
    }
    record Opened(UUID sessionId, Instant absolute, Instant idle) { }
    /** Inside the caller's transaction, after the gate lock: a new session of an active account. */
    Opened insertSession(UUID accountId, String kind, String tokenHash, String contextHash, Instant current) {
        if (!"EMAIL".equals(kind) && !"GOOGLE".equals(kind) && !"DEVICE".equals(kind)) throw failure(SessionException.Code.INVALID_REQUEST);
        UUID sessionId = UUID.randomUUID();
        Instant absolute = current.plus(policy.absoluteLifetime()), idle = current.plus(policy.idleLifetime());
        jdbc.update("INSERT INTO identity_session (id,gate_hash,account_id,token_hash,context_hash,source_kind,created_at,last_seen_at,absolute_expires_at,idle_expires_at,idle_timeout_micros,seal) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                sessionId.toString(), gate, accountId.toString(), tokenHash, contextHash, kind, sql(current), sql(current),
                sql(absolute), sql(idle), policy.idleMicros(),
                MoneySeals.session(gate, sessionId.toString(), accountId.toString(), tokenHash, contextHash, kind, sql(absolute)));
        return new Opened(sessionId, absolute, idle);
    }
    /**
     * Inside the caller's transaction, after the gate lock: a sign-in session reopened by a trusted administration
     * device (founder, 4 December 2026), whose own checks the caller has already made. Only an active account.
     */
    public SessionGrant openForTrustedDevice(UUID accountId, String client, Instant current) {
        validateClient(client);
        var status = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> rs.getString(1), gate, accountId.toString());
        if (status.isEmpty() || !"ACTIVE".equals(status.getFirst())) throw failure(SessionException.Code.INVALID_SESSION);
        char[] token = crypto.newToken();
        try {
            Opened opened = insertSession(accountId, "DEVICE", crypto.tokenHash(token), crypto.contextHash(client), current);
            return new SessionGrant(opened.sessionId(), accountId, opened.absolute(), opened.idle(), token);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Inside the caller's transaction: ends every open session of the account (a new password closes them all). */
    void endAllSessions(UUID accountId, Instant current) {
        // Trusted administration devices too: after a new password, each one signs in fully again.
        jdbc.update("UPDATE admin_trusted_device SET ended_at=?,end_reason='PASSWORD_CHANGED' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(current), gate, accountId.toString());
        // And their notifications (K61): a password is often changed after a lost phone.
        jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND account_id=?", gate, accountId.toString());
        jdbc.update("UPDATE identity_session_recovery r JOIN identity_session s ON s.id=r.session_id AND s.gate_hash=r.gate_hash SET r.token_cipher=NULL WHERE r.gate_hash=? AND s.account_id=? AND r.token_cipher IS NOT NULL",
                gate, accountId.toString());
        jdbc.update("UPDATE identity_session SET ended_at=?,end_reason='REVOKED' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(current), gate, accountId.toString());
    }

    private void validateGoogle(String googleSubject, String idToken, Instant tokenExpiresAt) {
        if (googleSubject == null || !googleSubject.matches("[0-9]{1,255}") || idToken == null || idToken.length() > 4096
                || tokenExpiresAt == null) {
            throw failure(SessionException.Code.INVALID_REQUEST);
        }
    }

    /** A Google token is accepted once, until it expires; used tokens are forgotten once expired. */
    private void useGoogleToken(String idToken, Instant tokenExpiresAt, Instant current) {
        if (!current.isBefore(tokenExpiresAt)) throw failure(SessionException.Code.INVALID_PROOF);
        jdbc.update("DELETE FROM identity_google_token_use WHERE gate_hash=? AND expires_at<=?", gate, sql(current));
        try {
            jdbc.update("INSERT INTO identity_google_token_use (gate_hash,token_mac,expires_at) VALUES (?,?,?)",
                    gate, crypto.googleTokenHash(idToken), sql(tokenExpiresAt));
        } catch (org.springframework.dao.DuplicateKeyException used) {
            throw failure(SessionException.Code.PROOF_ALREADY_USED);
        }
    }

    public AuthenticatedSession authenticate(char[] token, String client) {
        return safe(() -> {
            validateClient(client);
            String tokenHash = crypto.tokenHash(token);
            String contextHash = crypto.contextHash(client);
            // An unknown random token must not contend on the shared session gate.
            // This indexed read grants nothing: an existing candidate is checked again under the gate.
            if (!tokenCandidateExists(tokenHash)) throw failure(SessionException.Code.INVALID_SESSION);
            AuthenticatedSession result = inTurn(status -> {
                lock(); Row row = find(tokenHash); Instant now = now();
                if (row == null || !SessionCrypto.equal(row.contextHash, contextHash)) return null;
                if (row.endedAt != null) { eraseRecovery(row.id); return null; }
                if (now.isBefore(row.lastSeenAt)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
                if (!now.isBefore(row.absolute) || !now.isBefore(row.idle)) {
                    expireIfDue(row, now); eraseRecovery(row.id);
                    return null;
                }
                if (!"ACTIVE".equals(row.accountStatus)) { eraseRecovery(row.id); return null; }
                Instant idle = now.plus(row.idleMicros, ChronoUnit.MICROS);
                if (idle.isAfter(row.absolute)) idle = row.absolute;
                jdbc.update("UPDATE identity_session SET last_seen_at=?,idle_expires_at=? WHERE id=? AND gate_hash=?",
                        sql(now), sql(idle), row.id.toString(), gate);
                return new AuthenticatedSession(row.accountId, row.id, row.absolute, idle, now);
            });
            // Persist the expiry marker before reporting the refusal.
            if (result == null) throw failure(SessionException.Code.INVALID_SESSION);
            return result;
        });
    }

    /** Run an internal account operation under the same gate and transaction as revocation. */
    public <T> T withAuthenticatedSession(char[] token, String client,
            Function<AuthenticatedSession, T> operation) {
        Objects.requireNonNull(operation);
        return safe(() -> {
            validateClient(client);
            String tokenHash = crypto.tokenHash(token);
            String contextHash = crypto.contextHash(client);
            if (!tokenCandidateExists(tokenHash)) throw failure(SessionException.Code.INVALID_SESSION);
            AuthenticatedOutcome<T> result = inTurn(status -> {
                lock(); Row row = find(tokenHash); Instant current = now();
                if (row == null || !SessionCrypto.equal(row.contextHash, contextHash)) return null;
                if (row.endedAt != null) { eraseRecovery(row.id); return null; }
                if (current.isBefore(row.lastSeenAt)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
                if (!current.isBefore(row.absolute) || !current.isBefore(row.idle)) {
                    expireIfDue(row, current); eraseRecovery(row.id); return null;
                }
                if (!"ACTIVE".equals(row.accountStatus)) { eraseRecovery(row.id); return null; }
                Instant idle = current.plus(row.idleMicros, ChronoUnit.MICROS);
                if (idle.isAfter(row.absolute)) idle = row.absolute;
                jdbc.update("UPDATE identity_session SET last_seen_at=?,idle_expires_at=? WHERE id=? AND gate_hash=?",
                        sql(current), sql(idle), row.id.toString(), gate);
                return new AuthenticatedOutcome<>(operation.apply(new AuthenticatedSession(
                        row.accountId, row.id, row.absolute, idle, current)));
            });
            if (result == null) throw failure(SessionException.Code.INVALID_SESSION);
            return result.value;
        });
    }

    /**
     * One request at a time goes through the gate. The others of this server wait here, first come first served, without a
     * database connection in hand: otherwise a few people waiting to book or to sign in would hold them all and stop
     * everybody who only reads. The gate in MySQL still decides, so another server, or an administrator's action, is kept
     * apart as before.
     */
    <T> T inTurn(org.springframework.transaction.support.TransactionCallback<T> request) {
        try {
            if (!turn.tryLock(TURN_SECONDS, java.util.concurrent.TimeUnit.SECONDS)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
        } catch (InterruptedException stopping) {
            Thread.currentThread().interrupt();
            throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
        }
        java.util.List<Runnable> after = new java.util.ArrayList<>();
        T result;
        try {
            afterTurn.set(after);
            result = transaction.execute(request);
        } finally {
            afterTurn.remove();
            turn.unlock();
        }
        after.forEach(Runnable::run);
        return result;
    }
    private final ThreadLocal<java.util.List<Runnable>> afterTurn = new ThreadLocal<>();
    /**
     * Once the current transaction is kept, and after the next person's turn has come: an e-mail, a call to another
     * service, anything slow that must not make the others wait. Nothing runs when the transaction is undone.
     * {@code work} never throws.
     */
    void afterTurn(Runnable work) {
        java.util.List<Runnable> after = afterTurn.get();
        TransactionSynchronizationManager.registerSynchronization(new org.springframework.transaction.support.TransactionSynchronization() {
            @Override public void afterCommit() { if (after == null) work.run(); else after.add(work); }
        });
    }
    /** A periodic task of the service itself, nobody's session, in the same queue as everybody's bookings. */
    public <T> T throughGate(Function<Instant, T> operation) {
        Objects.requireNonNull(operation);
        return safe(() -> inTurn(status -> { lock(); return operation.apply(now()); }));
    }

    /** A read renews the session's idle deadline at most this often: refreshing a screen does not write every time. */
    static final Duration RENEWAL = Duration.ofMinutes(1);
    private record Seen<T>(T value, Row row, Instant at, Instant idle) { }

    /**
     * Founder, 15 December 2026 (« ouvre plusieurs caisses du coup, pour gérer plus de monde »): an operation that only
     * reads does not wait for the other people's requests. The same checks as {@link #withAuthenticatedSession}, in one
     * read-only transaction: the session and everything {@code operation} reads come from one committed state, and a write
     * forgotten there is refused by MySQL instead of crossing another request. A session ended, expired or suspended goes
     * through the gate, which decides and records it. The answer may be a moment old: never decide a write from it
     * without checking again.
     */
    public <T> T withAuthenticatedRead(char[] token, String client, Function<AuthenticatedSession, T> operation) {
        Objects.requireNonNull(operation);
        Seen<T> seen = safe(() -> {
            validateClient(client);
            String tokenHash = crypto.tokenHash(token);
            String contextHash = crypto.contextHash(client);
            return reading.execute(status -> {
                Row row = find(tokenHash);
                if (row == null) throw failure(SessionException.Code.INVALID_SESSION);
                Instant current = now();
                if (!SessionCrypto.equal(row.contextHash, contextHash) || current.isBefore(row.lastSeenAt) || !usable(row, current)) return null;
                Instant idle = current.plus(row.idleMicros, ChronoUnit.MICROS);
                if (idle.isAfter(row.absolute)) idle = row.absolute;
                // Written a moment ago: the deadline told is the one kept, not a later one.
                if (!renewable(row, current)) idle = row.idle;
                return new Seen<>(operation.apply(new AuthenticatedSession(row.accountId, row.id, row.absolute, idle, current)), row, current, idle);
            });
        });
        if (seen == null) return withAuthenticatedSession(token, client, operation);
        renew(seen.row, seen.at, seen.idle);
        return seen.value;
    }
    private static boolean renewable(Row row, Instant current) {
        long every = Math.min(RENEWAL.toNanos() / 1000, row.idleMicros / 20);
        return !current.isBefore(row.lastSeenAt.plus(every, ChronoUnit.MICROS));
    }
    /** The idle deadline moves on, never back, and never for a session ended meanwhile. */
    private void renew(Row row, Instant current, Instant idle) {
        if (!renewable(row, current)) return;
        try {
            jdbc.update("UPDATE identity_session SET last_seen_at=?,idle_expires_at=? WHERE id=? AND gate_hash=? AND ended_at IS NULL AND last_seen_at<?",
                    sql(current), sql(idle), row.id.toString(), gate, sql(current));
        } catch (org.springframework.dao.DataAccessException later) { /* the next read renews it */ }
    }

    /**
     * A short write on the person's own row, beside the gate, after a {@link #withAuthenticatedRead}: the account is held
     * and checked again, so nothing is written for an account closed or a session ended meanwhile. Only for a row that no
     * decision depends on without reading it again: never a booking, a payment or a right.
     */
    public void writeOwn(AuthenticatedSession session, Runnable write) {
        Objects.requireNonNull(write);
        safe(() -> {
            for (int attempt = 1; ; attempt++) {
                try {
                    transaction.executeWithoutResult(status -> {
                        var account = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR SHARE",
                                (rs, n) -> rs.getString(1), gate, session.accountId().toString());
                        var open = jdbc.query("SELECT 1 FROM identity_session WHERE gate_hash=? AND id=? AND ended_at IS NULL",
                                (rs, n) -> rs.getInt(1), gate, session.sessionId().toString());
                        if (account.isEmpty() || !"ACTIVE".equals(account.getFirst()) || open.isEmpty()) {
                            throw failure(SessionException.Code.INVALID_SESSION);
                        }
                        write.run();
                    });
                    return Boolean.TRUE;
                } catch (org.springframework.dao.PessimisticLockingFailureException lost) {
                    // MySQL undid it to let another request go first: nothing is written, it starts again.
                    if (attempt == 3) throw lost;
                }
            }
        });
    }
    /**
     * The row lock of a request that goes through the gate; nothing in a {@link #withAuthenticatedRead}, which sees one
     * committed state and makes nobody wait.
     */
    public static String rowLock() {
        return TransactionSynchronizationManager.isCurrentTransactionReadOnly() ? "" : " FOR UPDATE";
    }

    public boolean usesDataSource(DataSource source) { return source != null && jdbc.getDataSource() == source; }
    public boolean usesClock(Clock candidate) { return clock == candidate; }
    public String identityGateHash() { return gate; }
    /** R14: whether a normalized number is the verified number of the account (withdrawals go only there). */
    public boolean isAccountPhone(UUID accountId, String normalizedPhone) {
        var macs = jdbc.query("SELECT phone_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?",
                (rs, n) -> rs.getString(1), gate, accountId.toString());
        return !macs.isEmpty() && macs.getFirst() != null && java.security.MessageDigest.isEqual(macs.getFirst().getBytes(java.nio.charset.StandardCharsets.US_ASCII),
                crypto.phoneHash(normalizedPhone).getBytes(java.nio.charset.StandardCharsets.US_ASCII));
    }
    /** K41: whether the account's verified e-mail address is this normalized one (the founder's admin bootstrap). */
    public boolean hasVerifiedEmail(UUID accountId, String normalizedEmail) {
        var macs = jdbc.query("SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? AND email_verified_at IS NOT NULL AND status='ACTIVE'",
                (rs, n) -> rs.getString(1), gate, accountId.toString());
        return !macs.isEmpty() && macs.getFirst() != null && java.security.MessageDigest.isEqual(macs.getFirst().getBytes(StandardCharsets.US_ASCII),
                crypto.emailHash(normalizedEmail).getBytes(StandardCharsets.US_ASCII));
    }
    /**
     * K42: the keyed lookup value of a normalized address, the same as {@code identity_account.email_lookup_mac}, so an
     * invitation can be matched to the account whose verified address it is without storing the address in clear.
     */
    public String emailLookupHash(String normalizedEmail) { return crypto.emailHash(normalizedEmail); }
    public boolean reusesIdentityKey(byte[] key) { return crypto.matchesKey(key); }
    public boolean reusesSessionKey(byte[] key) {
        return crypto.matchesKey(key) || (recoveryCrypto != null && recoveryCrypto.matchesKey(key));
    }

    public void revoke(char[] token, String client) {
        revokeInternal(null, token, client, null);
    }

    public void revoke(UUID expectedSessionId, char[] token, String client) {
        if (expectedSessionId == null) throw failure(SessionException.Code.INVALID_REQUEST);
        revokeInternal(expectedSessionId, token, client, null);
    }

    public void revoke(UUID expectedSessionId, char[] token, String client, UUID revocationKey) {
        if (expectedSessionId == null || revocationKey == null) throw failure(SessionException.Code.INVALID_REQUEST);
        revokeInternal(expectedSessionId, token, client, revocationKey);
    }

    private void revokeInternal(UUID expectedSessionId, char[] token, String client, UUID revocationKey) {
        safe(() -> {
            validateClient(client);
            String tokenHash = crypto.tokenHash(token);
            String contextHash = crypto.contextHash(client);
            if (!tokenCandidateExists(tokenHash)) throw failure(SessionException.Code.INVALID_SESSION);
            SessionException.Code refusal = inTurn(status -> {
                lock(); Row row = find(tokenHash);
                if (row == null || !SessionCrypto.equal(row.contextHash, contextHash)
                        || (expectedSessionId != null && !expectedSessionId.equals(row.id))) return SessionException.Code.INVALID_SESSION;
                String request = revocationKey == null ? null : crypto.revocationRequestHash(client, revocationKey);
                if (request != null) {
                    var bound = jdbc.query("SELECT id FROM identity_session WHERE gate_hash=? AND revocation_key_hash=? FOR UPDATE",
                            (rs, n) -> UUID.fromString(rs.getString("id")), gate, request);
                    if (!bound.isEmpty() && !bound.getFirst().equals(row.id)) {
                        return SessionException.Code.IDEMPOTENCY_KEY_REUSED;
                    }
                    if (row.endedAt != null && (!"REVOKED".equals(row.endReason)
                            || !SessionCrypto.equal(row.revocationKey, request))) return SessionException.Code.INVALID_SESSION;
                }
                if (row.endedAt == null) {
                    Instant now = now();
                    if (now.isBefore(row.lastSeenAt)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
                    jdbc.update("UPDATE identity_session SET ended_at=?,end_reason='REVOKED',revocation_key_hash=? WHERE id=? AND gate_hash=? AND ended_at IS NULL",
                            sql(now), request, row.id.toString(), gate);
                }
                eraseRecovery(row.id);
                return null;
            });
            if (refusal != null) throw failure(refusal);
            return Boolean.TRUE;
        });
    }

    /** Explicit maintenance hook; the runtime owner must schedule it before activation. Tombstones remain. */
    public int eraseExpiredRecoverySecrets() {
        return safe(() -> inTurn(status -> {
            lock(); Instant current = now();
            return jdbc.update("UPDATE identity_session_recovery r JOIN identity_session s ON s.id=r.session_id AND s.gate_hash=r.gate_hash JOIN identity_account a ON a.id=s.account_id AND a.gate_hash=s.gate_hash SET r.token_cipher=NULL WHERE r.gate_hash=? AND r.token_cipher IS NOT NULL AND (r.expires_at<=? OR s.ended_at IS NOT NULL OR s.absolute_expires_at<=? OR s.idle_expires_at<=? OR a.status<>'ACTIVE')",
                    gate, sql(current), sql(current), sql(current));
        }));
    }

    private Descriptor create(PersistentOtpService.Proof proof, String phone, String tokenHash, String contextHash, Instant current) {
        if (!jdbc.query("SELECT id FROM identity_session WHERE source_challenge_id=? OR source_proof_id=?",
                (rs, n) -> rs.getString("id"), proof.challengeId().toString(), proof.proofId().toString()).isEmpty()) {
            throw failure(SessionException.Code.PROOF_ALREADY_USED);
        }
        String phoneHash = crypto.phoneHash(phone);
        var accounts = jdbc.query("SELECT id,status FROM identity_account WHERE gate_hash=? AND phone_lookup_mac=? FOR UPDATE",
                (rs, n) -> new Account(UUID.fromString(rs.getString("id")), rs.getString("status")), gate, phoneHash);
        UUID accountId;
        if (accounts.isEmpty()) {
            accountId = UUID.randomUUID();
            jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,status,created_at,phone_verified_at) VALUES (?,?,?,'ACTIVE',?,?)",
                    accountId.toString(), gate, phoneHash, sql(current), sql(current));
            MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.PHONE, accountId.toString(), phoneHash);
        } else {
            Account account = accounts.getFirst();
            if (!"ACTIVE".equals(account.status) || !genuine(MoneySeals.Kind.PHONE, account.id)) throw failure(SessionException.Code.INVALID_SESSION);
            accountId = account.id;
            jdbc.update("UPDATE identity_account SET phone_verified_at=? WHERE id=? AND gate_hash=?",
                    sql(current), accountId.toString(), gate);
        }
        UUID sessionId = UUID.randomUUID();
        Instant absolute = current.plus(policy.absoluteLifetime()), idle = current.plus(policy.idleLifetime());
        // These unique source columns remain the durable marker, even after ciphertext erasure.
        jdbc.update("INSERT INTO identity_session (id,gate_hash,account_id,token_hash,context_hash,source_kind,source_challenge_id,source_proof_id,created_at,last_seen_at,absolute_expires_at,idle_expires_at,idle_timeout_micros,seal) VALUES (?,?,?,?,?,'PHONE',?,?,?,?,?,?,?,?)",
                sessionId.toString(), gate, accountId.toString(), tokenHash, contextHash, proof.challengeId().toString(),
                proof.proofId().toString(), sql(current), sql(current), sql(absolute), sql(idle), policy.idleMicros(),
                MoneySeals.session(gate, sessionId.toString(), accountId.toString(), tokenHash, contextHash, "PHONE", sql(absolute)));
        return new Descriptor(sessionId, accountId, absolute, idle);
    }

    private boolean usable(Row row, Instant current) {
        if (current.isBefore(row.lastSeenAt)) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
        return row.endedAt == null && "ACTIVE".equals(row.accountStatus)
                && current.isBefore(row.absolute) && current.isBefore(row.idle);
    }
    private void expireIfDue(Row row, Instant current) {
        if (row.endedAt == null && (!current.isBefore(row.absolute) || !current.isBefore(row.idle))) {
            jdbc.update("UPDATE identity_session SET ended_at=?,end_reason='EXPIRED' WHERE id=? AND gate_hash=? AND ended_at IS NULL",
                    sql(current), row.id.toString(), gate);
        }
    }
    private void eraseRecovery(UUID sessionId) {
        jdbc.update("UPDATE identity_session_recovery SET token_cipher=NULL WHERE gate_hash=? AND session_id=? AND token_cipher IS NOT NULL",
                gate, sessionId.toString());
    }
    private Recovery recovery(String request) {
        var rows = jdbc.query("SELECT * FROM identity_session_recovery WHERE gate_hash=? AND request_hash=? FOR UPDATE",
                (rs, n) -> new Recovery(rs.getString("request_hash"), rs.getString("payload_mac"),
                        UUID.fromString(rs.getString("session_id")), rs.getString("key_id"), rs.getBytes("token_cipher"),
                        rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
                        rs.getObject("expires_at", LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate, request);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private byte[] aad(Recovery recovery) {
        String[] values = { "waka-session-recovery-v1", gate, recovery.request, recovery.payload,
                recovery.sessionId.toString(), recovery.keyId, recovery.created.toString(), recovery.expires.toString() };
        byte[][] bytes = Arrays.stream(values).map(value -> value.getBytes(StandardCharsets.UTF_8)).toArray(byte[][]::new);
        int length = Arrays.stream(bytes).mapToInt(value -> 4 + value.length).sum();
        ByteBuffer result = ByteBuffer.allocate(length);
        for (byte[] value : bytes) result.putInt(value.length).put(value);
        return result.array();
    }
    private static Instant earliest(Instant... times) { return Arrays.stream(times).min(Instant::compareTo).orElseThrow(); }

    private void lock() {
        Instant beforeLock = now();
        jdbc.update("INSERT INTO identity_session_gate (gate_hash,created_at,last_operation_at) VALUES (?,?,?) ON DUPLICATE KEY UPDATE gate_hash=gate_hash",
                gate, sql(beforeLock), sql(beforeLock));
        LocalDateTime last = jdbc.queryForObject("SELECT last_operation_at FROM identity_session_gate WHERE gate_hash=? FOR UPDATE",
                LocalDateTime.class, gate);
        Instant current = now();
        if (current.isBefore(last.toInstant(ZoneOffset.UTC))) throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
        jdbc.update("UPDATE identity_session_gate SET last_operation_at=? WHERE gate_hash=?", sql(current), gate);
    }
    private Row find(String tokenHash) {
        List<Row> rows = jdbc.query("SELECT s.*,a.status AS account_status FROM identity_session s JOIN identity_account a ON a.id=s.account_id AND a.gate_hash=s.gate_hash WHERE s.gate_hash=? AND s.token_hash=?" + rowLock(),
                rowMapper(), gate, tokenHash);
        return ours(rows);
    }
    private boolean tokenCandidateExists(String tokenHash) {
        return !jdbc.query("SELECT 1 FROM identity_session WHERE gate_hash=? AND token_hash=?",
                (rs, n) -> rs.getInt(1), gate, tokenHash).isEmpty();
    }
    private Row findById(UUID id) {
        List<Row> rows = jdbc.query("SELECT s.*,a.status AS account_status FROM identity_session s JOIN identity_account a ON a.id=s.account_id AND a.gate_hash=s.gate_hash WHERE s.gate_hash=? AND s.id=? FOR UPDATE",
                rowMapper(), gate, id.toString());
        return ours(rows);
    }
    /**
     * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication ») : a session the server did not open
     * itself, or opened for another account, is no session at all.
     */
    private Row ours(List<Row> rows) {
        Row row = rows.isEmpty() ? null : rows.getFirst();
        return row != null && MoneySeals.sessionGenuine(gate, row.seal, row.id.toString(), row.accountId.toString(), row.tokenHash,
                row.contextHash, row.source, sql(row.absolute)) ? row : null;
    }
    private boolean genuine(MoneySeals.Kind kind, UUID accountId) { return MoneySeals.genuine(jdbc, gate, kind, accountId.toString()); }
    private static RowMapper<Row> rowMapper() {
        return (rs, n) -> new Row(UUID.fromString(rs.getString("id")), UUID.fromString(rs.getString("account_id")),
                        rs.getString("context_hash"), rs.getObject("last_seen_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
                        rs.getObject("absolute_expires_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
                        rs.getObject("idle_expires_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
                        rs.getLong("idle_timeout_micros"), rs.getObject("ended_at", LocalDateTime.class),
                        rs.getString("account_status"), rs.getString("token_hash"), rs.getString("end_reason"),
                        rs.getString("revocation_key_hash"), uuidOrNull(rs.getString("source_challenge_id")),
                        uuidOrNull(rs.getString("source_proof_id")), rs.getString("source_kind"), rs.getBytes("seal"));
    }
    private static UUID uuidOrNull(String value) { return value == null ? null : UUID.fromString(value); }
    private Instant now() { return clock.instant().truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant instant) { return LocalDateTime.ofInstant(instant, ZoneOffset.UTC); }
    private static void validateClient(String client) {
        if (client == null || !client.matches("[A-Za-z0-9_-]{16,128}")) throw failure(SessionException.Code.INVALID_REQUEST);
    }
    private static SessionException failure(SessionException.Code code) { return new SessionException(code); }
    private static <T> T safe(Supplier<T> operation) {
        try {
            if (TransactionSynchronizationManager.isActualTransactionActive()) {
                throw failure(SessionException.Code.SERVICE_UNAVAILABLE);
            }
            return operation.get();
        } catch (SessionException known) { throw known; }
        catch (OtpException invalid) {
            throw failure(invalid.code() == OtpException.Code.VERIFICATION_INVALID
                    || invalid.code() == OtpException.Code.INVALID_REQUEST
                    ? SessionException.Code.INVALID_PROOF : SessionException.Code.SERVICE_UNAVAILABLE);
        } catch (RuntimeException hidden) { throw failure(SessionException.Code.SERVICE_UNAVAILABLE); }
    }
    private record Descriptor(UUID sessionId, UUID accountId, Instant absolute, Instant idle) { }
    private record OpenOutcome(Descriptor descriptor, SessionException.Code refusal) { }
    private record AuthenticatedOutcome<T>(T value) { }
    private record Recovery(String request, String payload, UUID sessionId, String keyId, byte[] cipher,
                            Instant created, Instant expires) {
        @Override public String toString() { return "SessionRecoveryRow[REDACTED]"; }
    }
    private record Account(UUID id, String status) { }
    private record Row(UUID id, UUID accountId, String contextHash, Instant lastSeenAt,
                       Instant absolute, Instant idle, long idleMicros, LocalDateTime endedAt, String accountStatus,
                       String tokenHash, String endReason, String revocationKey, UUID challengeId, UUID proofId, String source, byte[] seal) {
        @Override public String toString() { return "SessionRow[REDACTED]"; }
    }
}

