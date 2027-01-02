package com.waka.identity.admin;

import com.waka.finance.MoneySeals;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import com.waka.identity.session.RateWindows;
import java.net.URLEncoder;
import java.util.function.BiFunction;
import java.util.function.Function;
import java.nio.charset.StandardCharsets;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.EnumSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * 05.05: nominative administrative access. A client session alone never opens it: an active grant
 * and a single-use TOTP code are both required, and the administrative session dies with its
 * client session. Construct explicitly after qualifying keys and policy; not assembled by default.
 */
public final class PersistentAdminService {
    /** Shown once at enrollment; the secret is never returned again. */
    public record Enrollment(String secret, String otpauthUri) {
        @Override public String toString() { return "Enrollment[REDACTED]"; }
    }
    public record AdminContext(UUID accountId, UUID adminSessionId, List<AdminFunction> functions,
            Instant idleExpiresAt, Instant absoluteExpiresAt, Instant serverTime) {
        /** K106: what the founder alone opened stays his, even in a session opened before it became an access he can give. */
        public boolean allows(AdminFunction function) {
            return functions.contains(function) || function.founders() && functions.contains(AdminFunction.HABILITATIONS);
        }
        /** By which right this is done, for the journal: the founder's own, or the access somebody else was given. */
        public String scope(AdminFunction function) {
            return (functions.contains(AdminFunction.HABILITATIONS) ? AdminFunction.HABILITATIONS : function).name();
        }
        @Override public String toString() { return "AdminContext[REDACTED]"; }
    }
    public static final class AdminGrant implements AutoCloseable {
        private final char[] token;
        private final AdminContext context;
        AdminGrant(char[] token, AdminContext context) { this.token = token; this.context = context; }
        public synchronized char[] token() { return token.clone(); }
        public AdminContext context() { return context; }
        @Override public synchronized void close() { Arrays.fill(token, '\0'); }
        @Override public String toString() { return "AdminGrant[REDACTED]"; }
    }
    private record TotpRow(String state, String keyId, byte[] cipher, Instant createdAt, long lastStep, int failures,
            Instant windowStart, Instant lockedUntil) {
        @Override public String toString() { return "AdminTotpRow[REDACTED]"; }
    }
    private record Outcome<T>(T value, AdminException.Code refusal) { }
    public static final String FOUNDER_BOOTSTRAP = "FOUNDER_BOOTSTRAP";
    static final String SUPER_ADMIN_ALL = "SUPER_ADMIN_ALL";
    /** Prefix of the reason of every grant that comes from a post, so leaving the post removes exactly those. */
    static final String POST_REASON = "POST_";
    /** The reasons of the accesses that end with a post or with a place in the team. */
    private static final String TEAM_REASON = "TEAM_";
    /** The accesses shown on the page; the closed ones give way to the open ones, {@code CLOSED} of them at least stay. */
    private static final int SHOWN = 200, CLOSED = 20;
    static final int WRONG_CODES_PER_HOUR = 30, WRONG_CODES_PER_DAY = 60;
    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final AdminCrypto crypto;
    private final AdminPolicy policy;
    private final Clock clock;
    private final String gate;
    private final TransactionTemplate maintenance;

    /**
     * The wrong codes of each account, counted here too, above the lock kept in the database: erasing that lock by hand
     * does not allow trying every code.
     */
    private final RateWindows wrongCodes;

    /** The founder's e-mail address (K41), from the server's private configuration; null when none is configured. */
    private final String founderEmail;

    public PersistentAdminService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager manager,
            AdminCrypto crypto, AdminPolicy policy, Clock clock) {
        this(sessions, jdbc, manager, crypto, policy, clock, null);
    }

    /**
     * @param founderEmail founder, 4 December 2026: "le compte admin ne puisse être créé qu'avec mon adresse mail". While
     * no grant has ever existed, the account whose verified address is this one, and only it, receives every function
     * when it first asks to enroll. The address is never written in Git: it comes from the server's environment.
     */
    public PersistentAdminService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager manager,
            AdminCrypto crypto, AdminPolicy policy, Clock clock, String founderEmail) {
        this.founderEmail = founderEmail == null || founderEmail.isBlank() ? null
                : com.waka.identity.email.EmailAddress.normalize(founderEmail);
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.policy = Objects.requireNonNull(policy);
        this.clock = Objects.requireNonNull(clock);
        this.wrongCodes = new RateWindows(clock::millis, new RateWindows.Window(WRONG_CODES_PER_HOUR, java.time.Duration.ofHours(1)),
                new RateWindows.Window(WRONG_CODES_PER_DAY, java.time.Duration.ofDays(1)));
        if (jdbc.getDataSource() == null || jdbc.getDataSource() != Objects.requireNonNull(manager).getDataSource()
                || !sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock))
            throw new IllegalArgumentException("ADMIN_DEPENDENCIES_MISMATCH");
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("ADMIN_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
        maintenance = new TransactionTemplate(manager);
        maintenance.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        maintenance.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    // ---- Local maintenance only (never exposed over HTTP) ----

    /** The founder's first grants, allowed only while no grant has ever existed in this namespace. */
    public void bootstrapFounder(UUID accountId, Set<AdminFunction> functions) {
        if (accountId == null || functions == null || functions.isEmpty()) throw invalid();
        unwrap(maintenance.execute(status -> {
            lockGate();
            if (!"ACTIVE".equals(accountStatus(accountId))) return new Outcome<>(null, AdminException.Code.ACCOUNT_NOT_FOUND);
            if (everGranted()) return new Outcome<>(null, AdminException.Code.BOOTSTRAP_ALREADY_DONE);
            Instant now = now();
            EnumSet<AdminFunction> office = EnumSet.copyOf(functions);
            office.retainAll(AdminFunction.OFFICE);
            for (AdminFunction function : office) {
                insertGrant(UUID.randomUUID().toString(), accountId.toString(), function, FOUNDER_BOOTSTRAP, FOUNDER_BOOTSTRAP, now);
            }
            return new Outcome<>(Boolean.TRUE, null);
        }));
    }

    /**
     * Inside the enrollment transaction: the first grants, once, for the founder's verified address only. Any other
     * account, or any later request once a grant has ever existed, changes nothing.
     */
    private void bootstrapByFounderEmail(UUID accountId, Instant now) {
        if (founderEmail == null || !sessions.hasVerifiedEmail(accountId, founderEmail) || !proven(accountId)) return;
        lockGate();
        if (everGranted()) return;
        for (AdminFunction function : AdminFunction.OFFICE) {
            insertGrant(UUID.randomUUID().toString(), accountId.toString(), function, FOUNDER_BOOTSTRAP, FOUNDER_BOOTSTRAP, now);
        }
    }

    /** The first grants are given once: emptying the table of the rights does not bring that day back, their seals stay. */
    private boolean everGranted() {
        Integer existing = jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=?", Integer.class, gate);
        return existing != null && existing > 0 || MoneySeals.any(jdbc, gate, MoneySeals.Kind.GRANT);
    }

    /**
     * K42: inside the enrollment or opening transaction, for an account without any function, the pending invitation of
     * its verified address gives the invited post. Only a verified, active address counts; an expired invitation is
     * closed instead. The grants carry the inviter as author and the post as reason.
     */
    private void acceptInvitation(UUID accountId, Instant now) {
        var macs = jdbc.query("SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' AND email_verified_at IS NOT NULL AND email_lookup_mac IS NOT NULL",
                (rs, n) -> rs.getString(1), gate, accountId.toString());
        if (macs.isEmpty() || !proven(accountId)) return;
        lockGate();
        // K119: somebody on a break waits to be resumed; nothing else brings their place back.
        if (onBreak(accountId.toString())) return;
        record Pending(String id, StaffPost post, StaffPost.Level level, String invitedBy, Instant expires, String city, String commercial) { }
        var rows = jdbc.query("SELECT id,post,post_level,invited_by,expires_at,city,commercial_id FROM admin_invitation WHERE gate_hash=? AND email_mac=? AND state='pending' FOR UPDATE",
                (rs, n) -> new Pending(rs.getString(1), StaffPost.parse(rs.getString(2)), StaffPost.parseLevel(rs.getString(3)),
                        rs.getString(4), instant(rs.getObject(5, LocalDateTime.class)), rs.getString(6), rs.getString(7)), gate, macs.getFirst());
        // An invitation nobody sent from the administration, or closed since, gives nothing.
        if (rows.isEmpty() || MoneySeals.standing(jdbc, gate, MoneySeals.Kind.INVITATION, MoneySeals.Kind.INVITATION_CLOSED,
                List.of(rows.getFirst().id)).isEmpty()) return;
        Pending invitation = rows.getFirst();
        if (!now.isBefore(invitation.expires) || invitation.post == null || invitation.level == null) {
            jdbc.update("UPDATE admin_invitation SET state='expired',open_marker=NULL,closed_at=?,closed_by='EXPIRED' WHERE gate_hash=? AND id=? AND state='pending'",
                    sql(now), gate, invitation.id);
            return;
        }
        // The inviter must still be allowed to give this post today: rights taken away since then end their invitations.
        if (!inviterMayGive(invitation.invitedBy, invitation.post, invitation.level)) {
            jdbc.update("UPDATE admin_invitation SET state='cancelled',open_marker=NULL,closed_at=?,closed_by='INVITER_RIGHTS' WHERE gate_hash=? AND id=? AND state='pending'",
                    sql(now), gate, invitation.id);
            auditEvent(now, "ADMIN_INVITATION_CANCELLED", invitation.invitedBy, "TEAM", "admin_invitation", invitation.id, "INVITER_RIGHTS", null);
            return;
        }
        String actor = accountId.toString(), reason = POST_REASON + invitation.post.name();
        // K119: a prospector without a code would be one in name only. The commercial's code promised to him is the one the server
        // wrote in the invitation.
        if (invitation.post == StaffPost.PROSPECTEUR && (prospectors == null || invitation.commercial != null
                && !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PROSPECTOR_INVITED, invitation.id)
                || !prospectors.arrive(actor, invitation.city, invitation.commercial, invitation.invitedBy, now))) return;
        // A post row left without any function (rights taken away by hand) is replaced by the new post.
        jdbc.update("DELETE FROM admin_staff_post WHERE gate_hash=? AND account_id=?", gate, actor);
        jdbc.update("INSERT INTO admin_staff_post (gate_hash,account_id,post,post_level,invitation_id,assigned_at,assigned_by) VALUES (?,?,?,?,?,?,?)",
                gate, actor, invitation.post.name(), invitation.level.name(), invitation.id, sql(now), invitation.invitedBy);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.POST, actor);
        for (AdminFunction function : passed(invitation.invitedBy, actor, invitation.post, invitation.level)) {
            insertGrantIfMissing(actor, function, invitation.invitedBy, reason, now);
        }
        jdbc.update("UPDATE admin_invitation SET state='accepted',open_marker=NULL,closed_at=?,closed_by=?,accepted_account=? WHERE gate_hash=? AND id=?",
                sql(now), actor, actor, gate, invitation.id);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.INVITATION_CLOSED, invitation.id);
        auditEvent(now, "ADMIN_INVITATION_ACCEPTED", actor, "TEAM", "admin_invitation", invitation.id, reason, null);
    }

    /**
     * Founder, 12 December 2026 (« il a des difficultés à se connecter »): an invitation is accepted only for a verified
     * address, and an account opened in the app with an address and a password is not verified yet. Its owner, already
     * signed in, is told to confirm the address (a code sent to it) instead of « no right »; nothing else is said, so
     * the answer reveals no invitation. Any other account without a function keeps NOT_AUTHORIZED.
     */
    private AdminException.Code noAccess(String account) {
        if (onBreak(account)) return AdminException.Code.ACCESS_PAUSED;
        Integer unverified = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' AND email_lookup_mac IS NOT NULL AND email_verified_at IS NULL",
                Integer.class, gate, account);
        return unverified != null && unverified > 0 ? AdminException.Code.EMAIL_NOT_VERIFIED : AdminException.Code.NOT_AUTHORIZED;
    }

    /** The super administrator, or a TEAM holder whose current post may give this post (K42). */
    private boolean inviterMayGive(String inviter, StaffPost post, StaffPost.Level level) {
        if (inviter == null) return false;
        List<AdminFunction> functions = activeFunctions(inviter);
        if (functions.contains(AdminFunction.HABILITATIONS)) return post.accepts(level);
        if (!functions.contains(AdminFunction.TEAM)) return false;
        var rows = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)) }, gate, inviter);
        return !rows.isEmpty() && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, inviter) && StaffPost.mayManage((StaffPost) rows.getFirst()[0], (StaffPost.Level) rows.getFirst()[1], post, level);
    }

    // ---- What a post opens (K119) ----

    /** The setting of a post: « EXAMINATEUR-MEMBRE ». */
    static String settingOf(StaffPost post, StaffPost.Level level) { return post.name() + "-" + level.name(); }

    /**
     * What a post opens today: what it opens by itself ({@link StaffPost#functions}), changed by the founder's setting. A
     * setting the server did not write opens nothing at all, rather than what the founder had closed.
     */
    public Set<AdminFunction> postFunctions(StaffPost post, StaffPost.Level level) {
        EnumSet<AdminFunction> open = EnumSet.noneOf(AdminFunction.class);
        var settings = jdbc.query("SELECT added,removed FROM admin_post_setting WHERE gate_hash=? AND id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, settingOf(post, level));
        if (!settings.isEmpty() && !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST_SETTING, settingOf(post, level))) return open;
        open.addAll(post.functions(level));
        for (String[] setting : settings) {
            open.removeAll(functions(setting[1]));
            open.addAll(functions(setting[0]));
        }
        open.retainAll(post.possible());
        return open;
    }
    private static Set<AdminFunction> functions(String names) {
        EnumSet<AdminFunction> all = EnumSet.noneOf(AdminFunction.class);
        for (String name : names.split(",")) if (!name.isEmpty()) all.add(AdminFunction.valueOf(name));
        return all;
    }

    /**
     * Whether what the post opens may be given to this member without undoing what was decided about them: an access somebody
     * took back from the person since they have this post stays taken back. What ended with a post, its setting, a break or the
     * chief who had lent it is not such a decision. A line reopened by hand in the database is worth nothing, and is never
     * replaced by a good one.
     */
    boolean mayReceive(String account, AdminFunction function) {
        Integer open = jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NULL",
                Integer.class, gate, account, function.name());
        if (open == null || open > 0) return false;
        var last = jdbc.queryForList("SELECT g.revoke_reason FROM admin_grant g JOIN admin_staff_post p ON p.gate_hash=g.gate_hash AND p.account_id=g.account_id "
                + "WHERE g.gate_hash=? AND g.account_id=? AND g.admin_function=? AND g.revoked_at>=p.assigned_at ORDER BY g.revoked_at DESC,g.granted_at DESC LIMIT 1",
                String.class, gate, account, function.name());
        return last.isEmpty() || ofThePost(last.getFirst());
    }

    /**
     * What a post gives to {@code account} when {@code giver} names them to it. From the founder, all of it. From anybody else,
     * neither what he added to this post and they do not hold themselves (naming people must not be a way to hand out the money or
     * the settings), nor what he took back from this person: moved to another post and back, or removed and invited again, they
     * would have it again. He gives it on the person's page.
     */
    Set<AdminFunction> passed(String giver, String account, StaffPost post, StaffPost.Level level) {
        Set<AdminFunction> wanted = postFunctions(post, level);
        var held = activeFunctions(giver);
        if (held.contains(AdminFunction.HABILITATIONS)) return wanted;
        Set<AdminFunction> given = new java.util.LinkedHashSet<>();
        for (AdminFunction function : wanted) {
            if (!post.functions(level).contains(function) && !held.contains(function)) continue;
            var last = jdbc.query("SELECT revoke_reason,revoked_by FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NOT NULL "
                    + "ORDER BY revoked_at DESC,granted_at DESC LIMIT 1", (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, account, function.name());
            if (last.isEmpty() || ofThePost(last.getFirst()[0]) || !FounderShield.holds(jdbc, gate, last.getFirst()[1])) given.add(function);
        }
        return given;
    }
    /** What ends with a post, its setting, a break or the chief who had lent it: nothing decided about the person. */
    private static boolean ofThePost(String reason) { return reason.startsWith(TEAM_REASON) || reason.equals("GRANTOR_LOST_ACCESS"); }

    /** A member on a break: no access at all until somebody resumes them. */
    boolean onBreak(String account) {
        Integer paused = jdbc.queryForObject("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND account_id=? AND paused_at IS NOT NULL",
                Integer.class, gate, account);
        return paused != null && paused > 0;
    }

    private volatile Prospectors prospectors;
    /** The codes of the prospectors, once the profiles are there: without them nobody is named to that post. */
    void prospectors(Prospectors codes) { this.prospectors = Objects.requireNonNull(codes); }
    Prospectors prospectors() { return prospectors; }

    // ---- Shared with AdminTeam (same package), always inside a transaction opened here ----

    JdbcTemplate jdbc() { return jdbc; }
    /** The founder's address in the server's own settings; null when there is none. */
    String founderEmail() { return founderEmail; }
    String gate() { return gate; }
    AdminCrypto crypto() { return crypto; }
    PersistentSessionService sessions() { return sessions; }
    void lockGateShared() { lockGate(); }
    List<AdminFunction> functionsOf(String account) { return activeFunctions(account); }
    /** The lines of the rights that really open something for this account. */
    List<UUID> heldBy(String account) {
        var open = jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL ORDER BY granted_at,id", String.class, gate, account);
        var standing = standing(open);
        return open.stream().filter(standing::contains).map(UUID::fromString).toList();
    }
    /** Runs in its own short transaction (after a commit, for instance when an e-mail could not leave). */
    <T> T inNewTransaction(java.util.function.Supplier<T> work) { return maintenance.execute(status -> { lockGate(); return work.get(); }); }

    /** An identical active grant is kept as it is; otherwise one is added. */
    void insertGrantIfMissing(String account, AdminFunction function, String grantedBy, String reason, Instant now) {
        var active = jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NULL",
                String.class, gate, account, function.name());
        if (standing(active).isEmpty()) insertGrant(UUID.randomUUID().toString(), account, function, grantedBy, reason, now);
    }

    /**
     * The only two places that give and take back a right. Founder, 16 December 2026 (« verifie que tu as rendu impossible
     * une trafication ») : each carries a seal only the server can make, so a right written by hand in the database, or one
     * that was taken back and put again, opens nothing.
     */
    void insertGrant(String id, String account, AdminFunction function, String grantedBy, String reason, Instant now) {
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,?,?,?)",
                gate, id, account, function.name(), sql(now), grantedBy, reason);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.GRANT, id);
    }
    void endGrant(String id, String actor, String reason, Instant now) {
        jdbc.update("UPDATE admin_grant SET revoked_at=?,revoked_by=?,revoke_reason=? WHERE gate_hash=? AND id=? AND revoked_at IS NULL",
                sql(now), actor, reason, gate, id);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.GRANT_ENDED, id);
    }
    private Set<String> standing(java.util.Collection<String> grants) {
        return MoneySeals.standing(jdbc, gate, MoneySeals.Kind.GRANT, MoneySeals.Kind.GRANT_ENDED, grants);
    }
    /** Whether the account's address was proven to the server, not only marked so in the database. */
    private boolean proven(UUID account) { return MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL_PROVEN, account.toString()); }

    /** Opaque references and codes only, never an address or content. */
    void auditEvent(Instant now, String event, String actor, String scope, String objectType, String objectRef, String reason,
            String correlation) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, actor, scope, objectType, objectRef, reason, "APPLIED", correlation);
    }

    /** K106: the founder's private notebook opened by somebody he gave it to; his own readings leave no line. */
    public void founderNotesRead(AdminContext context) {
        if (context.allows(AdminFunction.HABILITATIONS)) return;
        auditEvent(context.serverTime(), "FOUNDER_NOTES_READ", context.accountId().toString(), context.scope(AdminFunction.FOUNDER_NOTES), "founder_notes",
                "NOTES", "READ", context.adminSessionId().toString());
    }

    /** Lost phone: removes the second factor and ends open administrative sessions; grants are kept. */
    public void resetSecondFactor(UUID accountId) {
        if (accountId == null) throw invalid();
        maintenance.executeWithoutResult(status -> {
            lockGate();
            forgetFactor(accountId);
        });
    }
    private void forgetFactor(UUID accountId) {
        Instant now = now();
        jdbc.update("DELETE FROM admin_totp WHERE gate_hash=? AND account_id=?", gate, accountId.toString());
        MoneySeals.factorTaken(jdbc, gate, accountId.toString());
        jdbc.update("UPDATE admin_trusted_device SET ended_at=?,end_reason='FACTOR_RESET' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(now), gate, accountId.toString());
        jdbc.update("UPDATE admin_session SET ended_at=?,end_reason='FACTOR_RESET' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(now), gate, accountId.toString());
        // K61: a lost phone no longer says what waits in the team's work; turned on again from the new one.
        jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND account_id=?", gate, accountId.toString());
    }

    /**
     * The founder's authenticator is lost. {@code asked}: a date and hour written in the server's own settings by the person
     * who holds the server; good once, within a day of that hour. Only the account that has the founder's proven address and
     * the first grants is concerned, and nothing else is sealed again. True when an authenticator may now be set up.
     */
    public boolean forgetFounderFactor(LocalDateTime asked) {
        if (asked == null || founderEmail == null || java.time.Duration.between(asked, LocalDateTime.ofInstant(now(), ZoneOffset.UTC)).abs()
                .compareTo(java.time.Duration.ofDays(1)) > 0) return false;
        return Boolean.TRUE.equals(maintenance.execute(status -> {
            lockGate();
            var first = new java.util.HashMap<String, String>();
            jdbc.query("SELECT id,account_id FROM admin_grant WHERE gate_hash=? AND granted_by=? AND revoked_at IS NULL",
                    rs -> { first.put(rs.getString(1), rs.getString(2)); }, gate, FOUNDER_BOOTSTRAP);
            for (String account : MoneySeals.standing(jdbc, gate, MoneySeals.Kind.GRANT, MoneySeals.Kind.GRANT_ENDED, first.keySet()).stream()
                    .map(first::get).distinct().toList()) {
                UUID founder = UUID.fromString(account);
                if (!sessions.hasVerifiedEmail(founder, founderEmail) || !proven(founder)) continue;
                if (!MoneySeals.firstAsked(jdbc, gate, account, asked)) return false;
                forgetFactor(founder);
                return true;
            }
            return false;
        }));
    }

    // ---- Trusted devices (founder, 4 December 2026: « laisser connecté depuis mes appareils de confiance ») ----

    /** Unused this long, a trusted device signs in fully again. */
    public static final java.time.Duration DEVICE_IDLE = java.time.Duration.ofDays(30);
    /** And in any case this long after the full sign-in that trusted it. */
    public static final java.time.Duration DEVICE_ABSOLUTE = java.time.Duration.ofDays(90);
    /** A device is trusted only right after a full sign-in (the authenticator code just given). */
    static final java.time.Duration DEVICE_FRESHNESS = java.time.Duration.ofMinutes(10);
    /** At most this many trusted devices per agent: the oldest one ends when another is trusted. */
    static final int DEVICE_LIMIT = 8;
    /** A token just replaced still opens the device this long (a second tab, an answer lost on the way). */
    static final java.time.Duration DEVICE_GRACE = java.time.Duration.ofSeconds(30);

    public record TrustedDeviceView(UUID deviceId, String label, Instant createdAt, Instant lastUsedAt, Instant expiresAt,
            boolean current) { }

    /** What a trusted device receives when it opens again: a sign-in session, an administrative one, its next token. */
    public static final class Resumption implements AutoCloseable {
        private final com.waka.identity.session.SessionGrant client;
        private final AdminGrant admin;
        private final char[] deviceToken;
        Resumption(com.waka.identity.session.SessionGrant client, AdminGrant admin, char[] deviceToken) {
            this.client = client; this.admin = admin; this.deviceToken = deviceToken;
        }
        public com.waka.identity.session.SessionGrant client() { return client; }
        public AdminGrant admin() { return admin; }
        public synchronized char[] deviceToken() { return deviceToken.clone(); }
        @Override public synchronized void close() { client.close(); admin.close(); Arrays.fill(deviceToken, '\0'); }
        @Override public String toString() { return "Resumption[REDACTED]"; }
    }

    /**
     * Trusts the browser of this administrative session and returns its token, to keep in an HttpOnly cookie. Only
     * within {@link #DEVICE_FRESHNESS} of a full sign-in: a session reopened by a device cannot trust another one, so
     * a stolen cookie can never extend itself past {@link #DEVICE_ABSOLUTE}.
     */
    public char[] trustDevice(char[] token, String client, char[] adminToken, String label) {
        String name = deviceLabel(label);
        return unwrap(withAdmin(token, client, adminToken, null, (session, context) -> {
            Instant now = session.serverTime();
            var opened = jdbc.query("SELECT a.created_at,s.source_kind FROM admin_session a JOIN identity_session s ON s.gate_hash=a.gate_hash AND s.id=a.base_session_id WHERE a.gate_hash=? AND a.id=?",
                    (rs, n) -> new Object[] { instant(rs.getObject(1, LocalDateTime.class)), rs.getString(2) },
                    gate, context.adminSessionId().toString());
            if (opened.isEmpty() || "DEVICE".equals(opened.getFirst()[1])
                    || ((Instant) opened.getFirst()[0]).isBefore(now.minus(DEVICE_FRESHNESS))) {
                return new Outcome<char[]>(null, AdminException.Code.NOT_AUTHORIZED);
            }
            String actor = context.accountId().toString();
            // The oldest devices end first when the agent already trusts the most allowed.
            List<String> active = jdbc.query("SELECT id FROM admin_trusted_device WHERE gate_hash=? AND account_id=? AND ended_at IS NULL AND idle_expires_at>? ORDER BY last_used_at DESC",
                    (rs, n) -> rs.getString(1), gate, actor, sql(now));
            for (String old : active.subList(Math.min(active.size(), DEVICE_LIMIT - 1), active.size())) {
                jdbc.update("UPDATE admin_trusted_device SET ended_at=?,end_reason='REPLACED' WHERE gate_hash=? AND id=? AND ended_at IS NULL",
                        sql(now), gate, old);
            }
            char[] deviceToken = crypto.newToken();
            String id = UUID.randomUUID().toString();
            Instant absolute = now.plus(DEVICE_ABSOLUTE);
            jdbc.update("INSERT INTO admin_trusted_device (gate_hash,id,account_id,token_hash,previous_token_hash,label,created_at,last_used_at,idle_expires_at,absolute_expires_at) VALUES (?,?,?,?,NULL,?,?,?,?,?)",
                    gate, id, actor, crypto.deviceHash(deviceToken), name, sql(now), sql(now), sql(now.plus(DEVICE_IDLE)), sql(absolute));
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.DEVICE, id);
            auditEvent(now, "ADMIN_DEVICE_TRUSTED", actor, "ADMIN_SESSION", "admin_trusted_device", id, "AGENT_CHOICE", null);
            return new Outcome<>(deviceToken, null);
        }, code -> new Outcome<char[]>(null, code)));
    }

    /**
     * Opens the administration again from a trusted device, with no password and no code: a new sign-in session, a new
     * administrative session, and a new device token (the one presented stops working). A token already replaced and
     * presented again means a copy exists: the device ends at once.
     */
    public Resumption resume(char[] deviceToken, String client) {
        if (deviceToken == null || deviceToken.length != 43) throw new AdminException(AdminException.Code.INVALID_ADMIN_SESSION);
        String hash = crypto.deviceHash(deviceToken);
        if (!deviceKnown(hash)) throw new AdminException(AdminException.Code.INVALID_ADMIN_SESSION);
        return unwrap(maintenance.execute(status -> {
            lockGate();
            Instant now = now();
            record Row(String id, String account, String tokenHash, String previousHash, Instant idle, Instant absolute,
                    boolean ended, Instant lastUsed) { }
            org.springframework.jdbc.core.RowMapper<Row> mapper = (rs, n) -> new Row(rs.getString(1), rs.getString(2), rs.getString(3),
                    rs.getString(4), instant(rs.getObject(5, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class)),
                    rs.getObject(7) != null, instant(rs.getObject(8, LocalDateTime.class)));
            String columns = "SELECT id,account_id,token_hash,previous_token_hash,idle_expires_at,absolute_expires_at,ended_at,last_used_at FROM admin_trusted_device WHERE gate_hash=? AND ";
            var rows = jdbc.query(columns + "token_hash=? FOR UPDATE", mapper, gate, hash);
            boolean graced = false;
            if (rows.isEmpty()) {
                var replaced = jdbc.query(columns + "previous_token_hash=? AND ended_at IS NULL FOR UPDATE", mapper, gate, hash);
                if (replaced.isEmpty()) return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
                Row old = replaced.getFirst();
                // A second tab opened at the same moment, or an answer lost on the way: the token just replaced is
                // accepted for a few seconds. Later, it means a copy exists: the device ends at once.
                if (!AdminCrypto.equal(hash, old.previousHash) || old.lastUsed.isBefore(now.minus(DEVICE_GRACE))) {
                    endDevice(old.id, now, "TOKEN_REUSED");
                    auditEvent(now, "ADMIN_DEVICE_REUSED", old.account, "ADMIN_SESSION", "admin_trusted_device", old.id, "TOKEN_REUSED", null);
                    return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
                }
                rows = replaced;
                graced = true;
            }
            Row row = rows.getFirst();
            if (row.ended || !graced && !AdminCrypto.equal(hash, row.tokenHash)
                    || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.DEVICE, row.id)) return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
            if (!now.isBefore(row.idle) || !now.isBefore(row.absolute)) {
                endDevice(row.id, now, "EXPIRED");
                return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
            }
            List<AdminFunction> functions = activeFunctions(row.account);
            TotpRow factor = totp(row.account);
            if (functions.isEmpty() || factor == null || !"active".equals(factor.state)) {
                endDevice(row.id, now, "NO_GRANT");
                return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
            }
            if (!"ACTIVE".equals(accountStatus(row.account))) {
                // A suspended or closed account: its devices end, so reopening the account does not revive them.
                endDevice(row.id, now, "NO_ACCOUNT");
                return new Outcome<Resumption>(null, AdminException.Code.INVALID_ADMIN_SESSION);
            }
            functions = everyFunctionOfTheDeputy(row.account, everyFunctionOfTheSuperAdministrator(row.account, functions, now), now);
            var clientGrant = sessions.openForTrustedDevice(UUID.fromString(row.account), client, now);
            char[] adminToken = crypto.newToken();
            String adminId = UUID.randomUUID().toString();
            Instant adminAbsolute = earliest(now.plus(policy.absoluteLifetime()), clientGrant.absoluteExpiresAt());
            Instant adminIdle = earliest(now.plus(policy.idleLifetime()), adminAbsolute);
            jdbc.update("INSERT INTO admin_session (gate_hash,id,account_id,base_session_id,token_hash,created_at,last_seen_at,idle_expires_at,absolute_expires_at,trusted_device_id) VALUES (?,?,?,?,?,?,?,?,?,?)",
                    gate, adminId, row.account, clientGrant.sessionId().toString(), crypto.tokenHash(adminToken),
                    sql(now), sql(now), sql(adminIdle), sql(adminAbsolute), row.id);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.ADMIN_SESSION, adminId);
            char[] next = crypto.newToken();
            // After a graced token, the one handed out just before stays the accepted previous one: whichever answer
            // the browser keeps last still works.
            jdbc.update("UPDATE admin_trusted_device SET token_hash=?,previous_token_hash=?,last_used_at=?,idle_expires_at=? WHERE gate_hash=? AND id=?",
                    crypto.deviceHash(next), graced ? row.tokenHash : hash, sql(now),
                    sql(earliest(now.plus(DEVICE_IDLE), row.absolute)), gate, row.id);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.DEVICE, row.id);
            auditEvent(now, "ADMIN_DEVICE_RESUMED", row.account, "ADMIN_SESSION", "admin_trusted_device", row.id, "TRUSTED_DEVICE", null);
            var admin = new AdminGrant(adminToken, new AdminContext(UUID.fromString(row.account), UUID.fromString(adminId), functions,
                    adminIdle, adminAbsolute, now));
            return new Outcome<>(new Resumption(clientGrant, admin, next), null);
        }));
    }

    /**
     * Anybody can send a made-up token, as often as they like: it must not take the shared gate, nor hold a connection
     * while waiting for it. This read grants nothing: a known token is checked again under the gate.
     */
    private boolean deviceKnown(String hash) {
        return !jdbc.queryForList("SELECT 1 FROM admin_trusted_device WHERE gate_hash=? AND (token_hash=? OR previous_token_hash=?) LIMIT 1",
                Integer.class, gate, hash, hash).isEmpty();
    }

    /** « Se déconnecter » on a trusted device: that device is no longer trusted. Unknown or ended tokens change nothing. */
    public void forgetDevice(char[] deviceToken) {
        if (deviceToken == null || deviceToken.length != 43) return;
        String hash = crypto.deviceHash(deviceToken);
        if (!deviceKnown(hash)) return;
        maintenance.execute(status -> {
            lockGate();
            Instant now = now();
            var ids = jdbc.query("SELECT id,account_id FROM admin_trusted_device WHERE gate_hash=? AND token_hash=? AND ended_at IS NULL FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, hash);
            for (String[] row : ids) {
                endDevice(row[0], now, "SIGNED_OUT");
                auditEvent(now, "ADMIN_DEVICE_FORGOTTEN", row[1], "ADMIN_SESSION", "admin_trusted_device", row[0], "SIGNED_OUT", null);
            }
            return ids.size();
        });
    }

    /** The agent's own trusted devices; [currentToken] (the cookie, when the browser sent it) marks this one. */
    public List<TrustedDeviceView> devices(char[] token, String client, char[] adminToken, char[] currentToken) {
        String current = currentToken == null || currentToken.length != 43 ? null : crypto.deviceHash(currentToken);
        return unwrap(withAdmin(token, client, adminToken, null, (session, context) -> new Outcome<>(
                jdbc.query("SELECT id,label,created_at,last_used_at,idle_expires_at,absolute_expires_at,token_hash FROM admin_trusted_device WHERE gate_hash=? AND account_id=? AND ended_at IS NULL AND idle_expires_at>? AND absolute_expires_at>? ORDER BY last_used_at DESC",
                        (rs, n) -> new TrustedDeviceView(UUID.fromString(rs.getString(1)), rs.getString(2),
                                instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(4, LocalDateTime.class)),
                                earliest(instant(rs.getObject(5, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class))),
                                current != null && AdminCrypto.equal(current, rs.getString(7))),
                        gate, context.accountId().toString(), sql(session.serverTime()), sql(session.serverTime())), null),
                code -> new Outcome<List<TrustedDeviceView>>(null, code)));
    }

    /** Ends one of the agent's own trusted devices; another agent's device is « not found » (no hint it exists). */
    public void untrustDevice(char[] token, String client, char[] adminToken, UUID deviceId) {
        if (deviceId == null) throw invalid();
        unwrap(withAdmin(token, client, adminToken, null, (session, context) -> {
            Instant now = session.serverTime();
            String actor = context.accountId().toString();
            var own = jdbc.query("SELECT id FROM admin_trusted_device WHERE gate_hash=? AND id=? AND account_id=? AND ended_at IS NULL FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, deviceId.toString(), actor);
            if (own.isEmpty()) return new Outcome<Boolean>(null, AdminException.Code.NOT_FOUND);
            endDevice(own.getFirst(), now, "REMOVED");
            auditEvent(now, "ADMIN_DEVICE_REMOVED", actor, "ADMIN_SESSION", "admin_trusted_device", deviceId.toString(), "AGENT_CHOICE", null);
            return new Outcome<>(Boolean.TRUE, null);
        }, code -> new Outcome<Boolean>(null, code)));
    }

    /** Ends the device and, at once, the sessions it reopened (administrative and sign-in), wherever they are open. */
    private void endDevice(String id, Instant now, String reason) {
        jdbc.update("UPDATE admin_trusted_device SET ended_at=?,end_reason=? WHERE gate_hash=? AND id=? AND ended_at IS NULL",
                sql(now), reason, gate, id);
        jdbc.update("UPDATE identity_session s JOIN admin_session a ON a.gate_hash=s.gate_hash AND a.base_session_id=s.id SET s.ended_at=?,s.end_reason='REVOKED' WHERE a.gate_hash=? AND a.trusted_device_id=? AND s.ended_at IS NULL",
                sql(now), gate, id);
        jdbc.update("UPDATE admin_session SET ended_at=?,end_reason='DEVICE_ENDED' WHERE gate_hash=? AND trusted_device_id=? AND ended_at IS NULL",
                sql(now), gate, id);
    }

    private String accountStatus(String accountId) {
        var status = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=?", (rs, n) -> rs.getString(1), gate, accountId);
        return status.isEmpty() ? null : status.getFirst();
    }

    /** A short name the agent recognises (« Chrome · Windows »), built by the server from the browser's own words. */
    static String deviceLabel(String userAgent) {
        String ua = userAgent == null ? "" : userAgent;
        String browser = ua.contains("Edg/") ? "Edge" : ua.contains("OPR/") || ua.contains("Opera") ? "Opera"
                : ua.contains("Firefox/") ? "Firefox" : ua.contains("SamsungBrowser/") ? "Samsung Internet"
                : ua.contains("Chrome/") || ua.contains("CriOS/") ? "Chrome" : ua.contains("Safari/") ? "Safari" : "Navigateur";
        String system = ua.contains("iPhone") ? "iPhone" : ua.contains("iPad") ? "iPad" : ua.contains("Android") ? "Android"
                : ua.contains("Windows") ? "Windows" : ua.contains("Mac OS X") || ua.contains("Macintosh") ? "Mac"
                : ua.contains("CrOS") ? "Chromebook" : ua.contains("Linux") ? "Linux" : "appareil";
        return browser + " · " + system;
    }

    // ---- Authenticated client session, then second factor ----

    /** Starts (or restarts while unconfirmed) an enrollment for an account holding at least one grant. */
    public Enrollment enroll(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            if (activeFunctions(actor).isEmpty()) bootstrapByFounderEmail(session.accountId(), session.serverTime());
            if (activeFunctions(actor).isEmpty()) acceptInvitation(session.accountId(), session.serverTime());
            if (activeFunctions(actor).isEmpty()) return new Outcome<Enrollment>(null, noAccess(actor));
            TotpRow row = totp(actor);
            // Nor once one was set up: the row removed from the database does not let somebody else set up another.
            if (row != null && "active".equals(row.state) || !MoneySeals.factorAllowed(jdbc, gate, actor)) {
                return new Outcome<Enrollment>(null, AdminException.Code.ALREADY_ENROLLED);
            }
            Instant now = session.serverTime();
            byte[] secret = crypto.newSecret();
            try {
                byte[] cipher = crypto.encrypt(secret, secretAad(actor, now, crypto.keyId()));
                jdbc.update("DELETE FROM admin_totp WHERE gate_hash=? AND account_id=?", gate, actor);
                jdbc.update("INSERT INTO admin_totp (gate_hash,account_id,state,key_id,secret_cipher,created_at,last_step,failures) VALUES (?,?,'pending',?,?,?,-1,0)",
                        gate, actor, crypto.keyId(), cipher, sql(now));
                String encoded = Totp.base32(secret);
                // The label names the service only: no phone number or account identifier.
                String uri = "otpauth://totp/" + URLEncoder.encode("Ouimoon:administration", StandardCharsets.UTF_8)
                        + "?secret=" + encoded + "&issuer=Ouimoon&algorithm=SHA1&digits=6&period=30";
                return new Outcome<>(new Enrollment(encoded, uri), null);
            } finally { Arrays.fill(secret, (byte) 0); }
        }));
    }

    /** Proves the authenticator works; only then can an administrative session be opened. */
    public void confirmEnrollment(char[] token, String client, String code) {
        unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            if (activeFunctions(actor).isEmpty()) return new Outcome<>(null, AdminException.Code.NOT_AUTHORIZED);
            TotpRow row = totp(actor);
            if (row == null) return new Outcome<>(null, AdminException.Code.ENROLLMENT_REQUIRED);
            if ("active".equals(row.state) || !MoneySeals.factorAllowed(jdbc, gate, actor)) return new Outcome<>(null, AdminException.Code.ALREADY_ENROLLED);
            Instant now = session.serverTime();
            AdminException.Code refusal = checkCode(actor, row, code, now);
            if (refusal != null) return new Outcome<>(null, refusal);
            jdbc.update("UPDATE admin_totp SET state='active',confirmed_at=? WHERE gate_hash=? AND account_id=?", sql(now), gate, actor);
            MoneySeals.factorConfirmed(jdbc, gate, actor);
            return new Outcome<>(Boolean.TRUE, null);
        }));
    }

    /** Opens an administrative session. Not replayable: a lost answer needs a new code (K15). */
    public AdminGrant open(char[] token, String client, String code) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            List<AdminFunction> functions = activeFunctions(actor);
            // The administration app asks for the code first and enrolls only on ENROLLMENT_REQUIRED, so the founder's
            // first grants must also be possible here, or the founder is refused before ever reaching the enrollment.
            if (functions.isEmpty()) {
                bootstrapByFounderEmail(session.accountId(), session.serverTime());
                functions = activeFunctions(actor);
            }
            if (functions.isEmpty()) {
                acceptInvitation(session.accountId(), session.serverTime());
                functions = activeFunctions(actor);
            }
            if (functions.isEmpty()) return new Outcome<AdminGrant>(null, noAccess(actor));
            TotpRow row = totp(actor);
            if (row == null || !"active".equals(row.state)) return new Outcome<AdminGrant>(null, AdminException.Code.ENROLLMENT_REQUIRED);
            Instant now = session.serverTime();
            AdminException.Code refusal = checkCode(actor, row, code, now);
            if (refusal != null) return new Outcome<AdminGrant>(null, refusal);
            functions = everyFunctionOfTheDeputy(actor, everyFunctionOfTheSuperAdministrator(actor, functions, now), now);
            char[] adminToken = crypto.newToken();
            UUID id = UUID.randomUUID();
            Instant absolute = earliest(now.plus(policy.absoluteLifetime()), session.absoluteExpiresAt());
            Instant idle = earliest(now.plus(policy.idleLifetime()), absolute);
            jdbc.update("INSERT INTO admin_session (gate_hash,id,account_id,base_session_id,token_hash,created_at,last_seen_at,idle_expires_at,absolute_expires_at) VALUES (?,?,?,?,?,?,?,?,?)",
                    gate, id.toString(), actor, session.sessionId().toString(), crypto.tokenHash(adminToken),
                    sql(now), sql(now), sql(idle), sql(absolute));
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.ADMIN_SESSION, id.toString());
            return new Outcome<>(new AdminGrant(adminToken, new AdminContext(session.accountId(), id, functions, idle, absolute, now)), null);
        }));
    }

    /**
     * K42: the super administrator holds every function, including those added after the first grants. Founder, 28 December
     * 2026 (« je n'ai pas boite d'assistance »): on a trusted device too, which may never ask for the code again for three
     * months. Whoever does not hold HABILITATIONS keeps exactly what was given.
     */
    private List<AdminFunction> everyFunctionOfTheSuperAdministrator(String actor, List<AdminFunction> functions, Instant now) {
        if (!functions.contains(AdminFunction.HABILITATIONS) || functions.containsAll(AdminFunction.OFFICE)) return functions;
        EnumSet<AdminFunction> wanted = EnumSet.copyOf(AdminFunction.OFFICE);
        functions.forEach(wanted::remove);
        for (AdminFunction missing : wanted) {
            insertGrantIfMissing(actor, missing, actor, SUPER_ADMIN_ALL, now);
        }
        auditEvent(now, "ADMIN_SUPER_ADMIN_FUNCTIONS", actor, "HABILITATIONS", "identity_account", actor, SUPER_ADMIN_ALL, null);
        return activeFunctions(actor);
    }

    /**
     * K106 (founder, 30 December 2026: « il n'a toujours pas tout les acces […] donnes lui les acces deja »): a deputy named
     * before an access existed receives it at his next opening, in the name of the one who named him. Only what he never had
     * since that day: an access the founder took back stays taken back, and without « Équipe » nothing more arrives. What the
     * change of post itself ended is not what he took back; a line reopened by hand in the database is worth nothing and is
     * never replaced by a good one.
     */
    private List<AdminFunction> everyFunctionOfTheDeputy(String actor, List<AdminFunction> functions, Instant now) {
        Set<AdminFunction> wanted = postFunctions(StaffPost.SUPPLEANT, StaffPost.Level.CHEF);
        if (functions.contains(AdminFunction.HABILITATIONS) || !functions.contains(AdminFunction.TEAM) || functions.containsAll(wanted)
                || !deputy(actor, true)) return functions;
        int added = 0;
        for (AdminFunction missing : wanted) {
            if (functions.contains(missing) || !mayReceive(actor, missing)) continue;
            String namedBy = jdbc.queryForObject("SELECT assigned_by FROM admin_staff_post WHERE gate_hash=? AND account_id=?", String.class, gate, actor);
            insertGrant(UUID.randomUUID().toString(), actor, missing, namedBy, POST_REASON + StaffPost.SUPPLEANT.name(), now);
            added++;
        }
        if (added == 0) return functions;
        auditEvent(now, "ADMIN_POST_COMPLETED", null, "TEAM", "identity_account", actor, POST_REASON + StaffPost.SUPPLEANT.name(), null);
        return activeFunctions(actor);
    }

    /** Checks both proofs and the current grants; every administrative route starts here. */
    public AdminContext authenticate(char[] token, String client, char[] adminToken) {
        return unwrap(withAdmin(token, client, adminToken, null,
                (session, context) -> new Outcome<>(context, null), code -> new Outcome<AdminContext>(null, code)));
    }

    /**
     * Runs {@code operation} in the same transaction as the client session, administrative session and
     * grant checks, so a revocation cannot slip between authorization and effect. Refusals are values
     * (never thrown inside the transaction) so that session expiry markers are committed.
     */
    public <T> T withAdmin(char[] token, String client, char[] adminToken, AdminFunction required,
            BiFunction<AuthenticatedSession, AdminContext, T> operation, Function<AdminException.Code, T> refused) {
        if (adminToken == null) throw new AdminException(AdminException.Code.INVALID_ADMIN_SESSION);
        Objects.requireNonNull(operation); Objects.requireNonNull(refused);
        String hash = crypto.tokenHash(adminToken);
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            var rows = jdbc.query("SELECT id,account_id,base_session_id,token_hash,idle_expires_at,absolute_expires_at,ended_at FROM admin_session WHERE gate_hash=? AND token_hash=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString("id"), rs.getString("account_id"), rs.getString("base_session_id"),
                            rs.getString("token_hash"), instant(rs.getObject("idle_expires_at", LocalDateTime.class)),
                            instant(rs.getObject("absolute_expires_at", LocalDateTime.class)), rs.getObject("ended_at", LocalDateTime.class) },
                    gate, hash);
            if (rows.isEmpty()) return refused.apply(AdminException.Code.INVALID_ADMIN_SESSION);
            Object[] row = rows.getFirst();
            String id = (String) row[0];
            Instant now = session.serverTime(), idle = (Instant) row[4], absolute = (Instant) row[5];
            if (!actor.equals(row[1]) || !session.sessionId().toString().equals(row[2])
                    || !AdminCrypto.equal(hash, (String) row[3]) || row[6] != null
                    || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.ADMIN_SESSION, id)) {
                return refused.apply(AdminException.Code.INVALID_ADMIN_SESSION);
            }
            if (!now.isBefore(idle) || !now.isBefore(absolute)) {
                end(id, now, "EXPIRED");
                return refused.apply(AdminException.Code.INVALID_ADMIN_SESSION);
            }
            List<AdminFunction> functions = activeFunctions(actor);
            if (functions.isEmpty()) {
                end(id, now, "NO_GRANT");
                return refused.apply(AdminException.Code.NOT_AUTHORIZED);
            }
            Instant nextIdle = earliest(now.plus(policy.idleLifetime()), absolute);
            jdbc.update("UPDATE admin_session SET last_seen_at=?,idle_expires_at=? WHERE gate_hash=? AND id=?", sql(now), sql(nextIdle), gate, id);
            var context = new AdminContext(session.accountId(), UUID.fromString(id), functions, nextIdle, absolute, now);
            if (required != null && !context.allows(required)) return refused.apply(AdminException.Code.NOT_AUTHORIZED);
            return operation.apply(session, context);
        });
    }

    public record GrantView(UUID grantId, UUID accountId, AdminFunction function, Instant grantedAt, String grantedBy,
            String reasonCode, Instant revokedAt, String revokedBy, String revokeReason, boolean idempotentReplay) { }
    public record AuditView(long id, Instant occurredAt, String eventType, String actorRef, String actorScope,
            String objectType, String objectRef, String reasonCode, String outcome) { }
    private static final String REASON = "[A-Z][A-Z0-9_]{2,47}";

    /**
     * Who gives and takes back accesses. Founder, 30 December 2026, about his deputy: « il peut donner des acces à d'autres
     * et en retirer aussi juste qu'il peut pas me toucher ». The deputy is recognised by the post the server sealed, and by
     * TEAM: the founder ends this right by taking « Équipe » back, or by changing the post.
     */
    private enum Giver { FOUNDER, DEPUTY, NOBODY }
    private Giver giver(AdminContext context) {
        if (context.allows(AdminFunction.HABILITATIONS)) return Giver.FOUNDER;
        if (!context.allows(AdminFunction.TEAM)) return Giver.NOBODY;
        return deputy(context.accountId().toString(), true) ? Giver.DEPUTY : Giver.NOBODY;
    }
    /** {@code lock}: the one who acts keeps his post until the end; the other is only read, so two deputies never wait for each other. */
    private boolean deputy(String account, boolean lock) {
        var posts = jdbc.queryForList("SELECT post FROM admin_staff_post WHERE gate_hash=? AND account_id=?" + (lock ? " FOR UPDATE" : ""),
                String.class, gate, account);
        return !posts.isEmpty() && StaffPost.parse(posts.getFirst()) == StaffPost.SUPPLEANT
                && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, account);
    }
    /** The founder gives every access but his own; the deputy those he holds, and « Équipe » only with a post. */
    private static List<AdminFunction> giveable(Giver giver, AdminContext context) {
        return switch (giver) {
            case NOBODY -> List.of();
            case FOUNDER -> AdminFunction.OFFICE.stream().filter(one -> one != AdminFunction.HABILITATIONS).toList();
            case DEPUTY -> context.functions().stream().filter(one -> AdminFunction.OFFICE.contains(one) && one != AdminFunction.HABILITATIONS && one != AdminFunction.TEAM).toList();
        };
    }
    /** What the deputy never touches: the founder, then another deputy. Null when he may act; the founder may always. */
    private AdminException.Code outOfReach(Giver giver, UUID account) {
        if (giver == Giver.FOUNDER) return null;
        if (FounderShield.holds(jdbc, gate, account.toString())) return AdminException.Code.SUPER_ADMIN_ONLY;
        return deputy(account.toString(), false) ? AdminException.Code.POST_NOT_ALLOWED : null;
    }

    /** The same answers for the page of the team, inside its own transaction: what may be given, and to whom. */
    List<AdminFunction> giveableBy(AdminContext context) { return giveable(giver(context), context); }
    boolean mayGiveTo(AdminContext context, UUID account) {
        Giver giver = giver(context);
        return giver != Giver.NOBODY && !context.accountId().equals(account) && outOfReach(giver, account) == null;
    }

    /** The accesses this session may give: none for whoever does not manage them (the page is then not offered). */
    public List<AdminFunction> giveable(char[] token, String client, char[] adminToken) {
        return unwrap(withAdmin(token, client, adminToken, null,
                (session, context) -> new Outcome<>(giveable(giver(context), context), null),
                code -> new Outcome<List<AdminFunction>>(null, code)));
    }

    /**
     * Every open access, newest first, then those closed last ({@value #SHOWN} lines in all, unless the open ones are more); for the founder, and for the deputy without the
     * founder's own. Independent review, 30 December 2026: an open access never leaves this list, or nobody would think of closing it.
     */
    public List<GrantView> grants(char[] token, String client, char[] adminToken) {
        return unwrap(withAdmin(token, client, adminToken, null, (session, context) -> {
            Giver giver = giver(context);
            if (giver == Giver.NOBODY) return new Outcome<List<GrantView>>(null, AdminException.Code.NOT_AUTHORIZED);
            String others = giver == Giver.FOUNDER ? "" : " AND account_id NOT IN (SELECT account_id FROM admin_grant WHERE gate_hash=? "
                    + "AND admin_function='HABILITATIONS' AND revoked_at IS NULL)";
            Object[] whose = giver == Giver.FOUNDER ? new Object[] { gate } : new Object[] { gate, gate };
            var all = new java.util.ArrayList<GrantView>();
            String read = "SELECT * FROM admin_grant WHERE gate_hash=?" + others;
            all.addAll(jdbc.query(read + " AND revoked_at IS NULL ORDER BY granted_at DESC,id", (rs, n) -> grantView(rs, false), whose));
            all.addAll(jdbc.query(read + " AND revoked_at IS NOT NULL ORDER BY revoked_at DESC,id LIMIT " + Math.max(CLOSED, SHOWN - all.size()),
                    (rs, n) -> grantView(rs, false), whose));
            return new Outcome<>(List.copyOf(all), null);
        }, code -> new Outcome<List<GrantView>>(null, code)));
    }

    /**
     * Grants a function to another active account. Never to oneself (no self-escalation); an identical
     * active grant is returned as is, so a repeated command has a single effect. Audited.
     * HABILITATIONS itself is never granted here: it makes the super administrator, whose accesses, account and file nobody
     * else touches; everything else he opens can be given (K106). It comes only from the founder's one-time bootstrap (local maintenance), so a simple agent, or a
     * stolen administrative session, can never create another super administrator. The deputy gives only what he holds, to
     * anyone but the founder, another deputy and himself (see {@link Giver}).
     */
    public GrantView grant(char[] token, String client, char[] adminToken, UUID accountId, AdminFunction function, String reasonCode) {
        if (accountId == null || function == null || reasonCode == null || !reasonCode.matches(REASON)) throw invalid();
        // K42: these reasons mark grants that a post change or the super administrator sync manages; never typed by hand.
        if (reasonCode.startsWith(POST_REASON) || reasonCode.equals(SUPER_ADMIN_ALL)) throw invalid();
        return unwrap(withAdmin(token, client, adminToken, null, (session, context) -> {
            Giver giver = giver(context);
            if (giver == Giver.NOBODY) return new Outcome<GrantView>(null, AdminException.Code.NOT_AUTHORIZED);
            if (function == AdminFunction.HABILITATIONS) return new Outcome<GrantView>(null, AdminException.Code.SUPER_ADMIN_ONLY);
            if (context.accountId().equals(accountId)) return new Outcome<GrantView>(null, AdminException.Code.SELF_GRANT_FORBIDDEN);
            var refusal = outOfReach(giver, accountId);
            if (refusal != null) return new Outcome<GrantView>(null, refusal);
            if (!giveable(giver, context).contains(function)) return new Outcome<GrantView>(null, AdminException.Code.POST_NOT_ALLOWED);
            if (!"ACTIVE".equals(accountStatus(accountId))) return new Outcome<GrantView>(null, AdminException.Code.NOT_FOUND);
            var existing = jdbc.query("SELECT * FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function=? AND revoked_at IS NULL FOR UPDATE",
                    (rs, n) -> grantView(rs, true), gate, accountId.toString(), function.name());
            var standing = standing(existing.stream().map(one -> one.grantId().toString()).toList());
            existing.removeIf(one -> !standing.contains(one.grantId().toString()));
            if (!existing.isEmpty()) return new Outcome<>(existing.getFirst(), null);
            if (onBreak(accountId.toString())) return new Outcome<GrantView>(null, AdminException.Code.MEMBER_PAUSED);
            UUID id = UUID.randomUUID();
            Instant now = session.serverTime();
            // K119: the founder gives back what the post opens: it belongs to the post again, and leaves with it. Given by the
            // deputy, it keeps the reason typed, which the founder is told of.
            StaffPost opener = giver == Giver.FOUNDER ? opens(accountId.toString(), function) : null;
            String reason = opener == null ? reasonCode : POST_REASON + opener.name();
            insertGrant(id.toString(), accountId.toString(), function, context.accountId().toString(), reason, now);
            audit(now, "ADMIN_GRANT", context, giver, id, reasonCode);
            return new Outcome<>(new GrantView(id, accountId, function, now, context.accountId().toString(), reason,
                    null, null, null, false), null);
        }, code -> new Outcome<GrantView>(null, code)));
    }

    /** The post of this account when it opens this access today, or null. */
    private StaffPost opens(String account, AdminFunction function) {
        var posts = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)) }, gate, account);
        if (posts.isEmpty() || posts.getFirst()[0] == null || posts.getFirst()[1] == null || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, account)) return null;
        StaffPost post = (StaffPost) posts.getFirst()[0];
        return postFunctions(post, (StaffPost.Level) posts.getFirst()[1]).contains(function) ? post : null;
    }

    /**
     * Revokes another person's grant, dated and reasoned. Never one's own, and never the last active
     * HABILITATIONS grant (recovery would otherwise need maintenance). Repeating it changes nothing. Audited. The deputy
     * takes back any access of anyone but the founder, another deputy and himself.
     */
    public GrantView revoke(char[] token, String client, char[] adminToken, UUID grantId, String reasonCode) {
        if (grantId == null || reasonCode == null || !reasonCode.matches(REASON)) throw invalid();
        // Written by the server itself when a post ends: typed by hand, the founder would not be told of it.
        if (reasonCode.startsWith(TEAM_REASON) || reasonCode.startsWith(POST_REASON) || reasonCode.equals(SUPER_ADMIN_ALL)) throw invalid();
        return unwrap(withAdmin(token, client, adminToken, null, (session, context) -> {
            Giver giver = giver(context);
            if (giver == Giver.NOBODY) return new Outcome<GrantView>(null, AdminException.Code.NOT_AUTHORIZED);
            var rows = jdbc.query("SELECT * FROM admin_grant WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> grantView(rs, true), gate, grantId.toString());
            if (rows.isEmpty()) return new Outcome<GrantView>(null, AdminException.Code.NOT_FOUND);
            GrantView grant = rows.getFirst();
            if (grant.accountId().equals(context.accountId())) return new Outcome<GrantView>(null, AdminException.Code.SELF_GRANT_FORBIDDEN);
            var refusal = outOfReach(giver, grant.accountId());
            if (refusal != null) return new Outcome<GrantView>(null, refusal);
            if (grant.revokedAt() != null) return new Outcome<>(grant, null);
            if (grant.function() == AdminFunction.HABILITATIONS) {
                Integer holders = jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' AND revoked_at IS NULL",
                        Integer.class, gate);
                if (holders == null || holders <= 1) return new Outcome<GrantView>(null, AdminException.Code.LAST_HABILITATIONS_HOLDER);
            }
            Instant now = session.serverTime();
            endGrant(grantId.toString(), context.accountId().toString(), reasonCode, now);
            audit(now, "ADMIN_REVOKE", context, giver, grantId, reasonCode);
            if (grant.function() == AdminFunction.SUPPORT_MAIL) {
                revokeSupportMailGivenBy(grant.accountId().toString(), context.accountId().toString(), "GRANTOR_LOST_ACCESS", now,
                        context.adminSessionId().toString());
            }
            return new Outcome<>(new GrantView(grant.grantId(), grant.accountId(), grant.function(), grant.grantedAt(),
                    grant.grantedBy(), grant.reasonCode(), now, context.accountId().toString(), reasonCode, false), null);
        }, code -> new Outcome<GrantView>(null, code)));
    }

    /**
     * Founder, 13 December 2026: the assistance mailbox a chief of the customer service gave ends when he no longer holds it
     * himself, leaves that post or the team. What the super administrator gave stays. Inside the caller's transaction.
     */
    int revokeSupportMailGivenBy(String grantor, String actor, String reason, Instant now, String correlation) {
        var ids = jdbc.query("SELECT id FROM admin_grant WHERE gate_hash=? AND admin_function='SUPPORT_MAIL' AND granted_by=? AND reason_code=? "
                + "AND revoked_at IS NULL FOR UPDATE", (rs, n) -> rs.getString(1), gate, grantor, SupportMailbox.CHIEF_REASON);
        for (String id : ids) {
            endGrant(id, actor, reason, now);
            auditEvent(now, "SUPPORT_MAIL_ACCESS_WITHDRAWN", actor, "CASCADE", "admin_grant", id, reason, correlation);
        }
        return ids.size();
    }

    /**
     * A41: audit entries newest first, optionally for one object, with a cursor (entries strictly before
     * {@code beforeId}); AUDIT only. Entries hold opaque references and codes, never content or secrets.
     */
    public List<AuditView> audit(char[] token, String client, char[] adminToken, String objectType, String objectRef,
            Long beforeId, int limit) {
        if (limit < 1 || limit > 100 || (objectType != null && !objectType.matches("[a-z_]{3,64}"))
                || (objectRef != null && !objectRef.matches("[A-Za-z0-9-]{1,128}")) || (beforeId != null && beforeId < 1)) {
            throw invalid();
        }
        return unwrap(withAdmin(token, client, adminToken, AdminFunction.AUDIT, (session, context) -> {
            var sql = new StringBuilder("SELECT id,occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome FROM audit_event WHERE 1=1");
            var args = new ArrayList<Object>();
            if (objectType != null) { sql.append(" AND object_type=?"); args.add(objectType); }
            if (objectRef != null) { sql.append(" AND object_ref=?"); args.add(objectRef); }
            if (beforeId != null) { sql.append(" AND id<?"); args.add(beforeId); }
            sql.append(" ORDER BY id DESC LIMIT ").append(limit);
            return new Outcome<>(jdbc.query(sql.toString(), (rs, n) -> new AuditView(rs.getLong(1),
                    instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3), rs.getString(4), rs.getString(5),
                    rs.getString(6), rs.getString(7), rs.getString(8), rs.getString(9)), args.toArray()), null);
        }, code -> new Outcome<List<AuditView>>(null, code)));
    }

    private void audit(Instant now, String event, AdminContext context, Giver giver, UUID grantId, String reasonCode) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(), giver == Giver.FOUNDER ? "HABILITATIONS" : "TEAM", "admin_grant", grantId.toString(), reasonCode,
                "APPLIED", context.adminSessionId().toString());
    }
    private static GrantView grantView(ResultSet rs, boolean replay) throws SQLException {
        return new GrantView(UUID.fromString(rs.getString("id")), UUID.fromString(rs.getString("account_id")),
                AdminFunction.valueOf(rs.getString("admin_function")), instant(rs.getObject("granted_at", LocalDateTime.class)),
                rs.getString("granted_by"), rs.getString("reason_code"), nullable(rs.getObject("revoked_at", LocalDateTime.class)),
                rs.getString("revoked_by"), rs.getString("revoke_reason"), replay);
    }

    /** Explicit end of the administrative session; the client session stays open. */
    public void close(char[] token, String client, char[] adminToken) {
        if (adminToken == null) throw new AdminException(AdminException.Code.INVALID_ADMIN_SESSION);
        String hash = crypto.tokenHash(adminToken);
        unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            int ended = jdbc.update("UPDATE admin_session SET ended_at=?,end_reason='LOGOUT' WHERE gate_hash=? AND token_hash=? AND account_id=? AND base_session_id=? AND ended_at IS NULL",
                    sql(session.serverTime()), gate, hash, session.accountId().toString(), session.sessionId().toString());
            return ended == 1 ? new Outcome<>(Boolean.TRUE, null) : new Outcome<Boolean>(null, AdminException.Code.INVALID_ADMIN_SESSION);
        }));
    }

    /** Single-use code with drift of one step, failure window and temporary lock; state changes are committed. */
    private AdminException.Code checkCode(String actor, TotpRow row, String code, Instant now) {
        if (row.lockedUntil != null && now.isBefore(row.lockedUntil) || wrongCodes.waitSeconds(actor) > 0) return AdminException.Code.LOCKED;
        if (!crypto.keyId().equals(row.keyId)) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        byte[] secret = crypto.decrypt(row.cipher, secretAad(actor, row.createdAt, row.keyId));
        long step;
        try { step = Totp.verify(secret, code, now, row.lastStep); }
        finally { Arrays.fill(secret, (byte) 0); }
        if (step >= 0) {
            jdbc.update("UPDATE admin_totp SET last_step=?,failures=0,failure_window_start=NULL,locked_until=NULL WHERE gate_hash=? AND account_id=?",
                    step, gate, actor);
            return null;
        }
        wrongCodes.take(actor);
        boolean fresh = row.windowStart == null || !now.isBefore(row.windowStart.plus(policy.failureWindow()));
        int failures = fresh ? 1 : row.failures + 1;
        Instant windowStart = fresh ? now : row.windowStart;
        if (failures >= policy.maxFailures()) {
            jdbc.update("UPDATE admin_totp SET failures=0,failure_window_start=NULL,locked_until=? WHERE gate_hash=? AND account_id=?",
                    sql(now.plus(policy.lockDuration())), gate, actor);
            return AdminException.Code.LOCKED;
        }
        jdbc.update("UPDATE admin_totp SET failures=?,failure_window_start=? WHERE gate_hash=? AND account_id=?",
                failures, sql(windowStart), gate, actor);
        return AdminException.Code.INVALID_SECOND_FACTOR;
    }

    private List<AdminFunction> activeFunctions(String actor) {
        record Held(String id, AdminFunction function) { }
        var held = jdbc.query("SELECT id,admin_function FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL",
                (rs, n) -> new Held(rs.getString(1), AdminFunction.valueOf(rs.getString(2))), gate, actor);
        var standing = standing(held.stream().map(Held::id).toList());
        var functions = held.stream().filter(one -> standing.contains(one.id)).map(Held::function).distinct().sorted().toList();
        // K119: on a break nothing opens, whatever was given meanwhile and by whichever page. The founder is never on one.
        return functions.isEmpty() || functions.contains(AdminFunction.HABILITATIONS) || !onBreak(actor) ? functions : List.of();
    }
    private TotpRow totp(String actor) {
        var rows = jdbc.query("SELECT state,key_id,secret_cipher,created_at,last_step,failures,failure_window_start,locked_until FROM admin_totp WHERE gate_hash=? AND account_id=? FOR UPDATE",
                (rs, n) -> new TotpRow(rs.getString("state"), rs.getString("key_id"), rs.getBytes("secret_cipher"),
                        instant(rs.getObject("created_at", LocalDateTime.class)), rs.getLong("last_step"), rs.getInt("failures"),
                        nullable(rs.getObject("failure_window_start", LocalDateTime.class)),
                        nullable(rs.getObject("locked_until", LocalDateTime.class))),
                gate, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private void end(String id, Instant now, String reason) {
        jdbc.update("UPDATE admin_session SET ended_at=?,end_reason=? WHERE gate_hash=? AND id=? AND ended_at IS NULL", sql(now), reason, gate, id);
    }
    private String accountStatus(UUID accountId) {
        var rows = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> rs.getString(1), gate, accountId.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** Same gate row as the session service, so maintenance and HTTP operations are serialized. */
    private void lockGate() {
        Instant now = now();
        jdbc.update("INSERT INTO identity_session_gate (gate_hash,created_at,last_operation_at) VALUES (?,?,?) ON DUPLICATE KEY UPDATE gate_hash=gate_hash",
                gate, sql(now), sql(now));
        jdbc.queryForObject("SELECT gate_hash FROM identity_session_gate WHERE gate_hash=? FOR UPDATE", String.class, gate);
    }
    private byte[] secretAad(String actor, Instant created, String keyId) {
        return AdminCrypto.aad("waka-admin-totp-v1", gate, actor, created.toString(), keyId);
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new AdminException(outcome.refusal);
        return outcome.value;
    }
    private Instant now() { return clock.instant().truncatedTo(ChronoUnit.MICROS); }
    private static Instant earliest(Instant a, Instant b) { return a.isBefore(b) ? a : b; }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static Instant nullable(LocalDateTime value) { return value == null ? null : instant(value); }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    @Override public String toString() { return "PersistentAdminService[REDACTED]"; }
}
