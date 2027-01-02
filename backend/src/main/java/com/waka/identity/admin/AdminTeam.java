package com.waka.identity.admin;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.finance.MoneySeals;
import com.waka.identity.email.EmailAddress;
import com.waka.identity.email.EmailSender;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K42 (founder, 4 December 2026): the Ouimoon team. A holder of TEAM invites, changes or removes people within the
 * limits of their own post ({@link StaffPost#mayManage}); the super administrator (HABILITATIONS) may do everything.
 * <ul>
 *   <li>An invitation is bound to an address: the person opens an Ouimoon account with that address, signs in on the
 *   administration and receives the post there, after confirming the address. No link and no code is e-mailed.</li>
 *   <li>The second factor stays mandatory for everyone: the rights cannot be used before it is confirmed.</li>
 *   <li>Nobody acts on themselves or on the super administrator; every effect is written to the audit journal.</li>
 *   <li>Limits: 20 invitations per person per day, 100 pending in all, one pending per address, 7 days of validity.</li>
 * </ul>
 * K119 (founder, 1 January 2027: « permet moi de facilement géré chaque personnes de l'admin et chaque poste à mon bon vouloir »):
 * what each post opens is his to set, and he alone ({@link #setPost}); whoever may remove a member may also put them on a
 * break ({@link #pause}): every access ends at once, and the same ones come back. A prospector ({@link Prospectors}) must have
 * a Ouimoon account before he is named.
 */
public final class AdminTeam {
    public static final Duration VALIDITY = Duration.ofDays(7);
    /** Per person and per day; pending per person; pending in all; per address and per day (no e-mail flood to one person). */
    static final int DAILY_INVITATIONS = 20, PENDING_PER_INVITER = 30, PENDING_LIMIT = 100, DAILY_PER_ADDRESS = 2;
    static final String SUPER_ADMIN = "SUPER_ADMIN";
    /** Somebody who holds accesses given one by one, without any post. */
    static final String NO_POST = "NONE";
    private static final String BREAK = "TEAM_PAUSE", SETTING = "TEAM_POST_SETTING";

    /**
     * Review 5 (L7, 6 December 2026): {@code emailBudgetGrantId} is the id of the member's active EMAIL_BUDGET grant given
     * by the super administrator (as {@code grantId} in GET /api/v1/admin/grants), for the Team page's switch; null when
     * there is none, for a super administrator (who holds every function), and when the reader is not the super
     * administrator (only he gives and withdraws it). Always written, null included: the Team page reads it on every member.
     */
    public record MemberView(UUID accountId, String email, String name, String post, String level, Instant since,
            boolean secondFactorActive, Instant lastAdminSessionAt, boolean you, boolean manageable,
            @JsonInclude(JsonInclude.Include.ALWAYS) UUID emailBudgetGrantId, Instant pausedAt, boolean resumable, List<AccessView> accesses) {
        @Override public String toString() { return "TeamMember[REDACTED]"; }
    }
    /**
     * K119. One access of a member, for whoever gives and takes them back, null for the others. {@code fromPost}: it came with the
     * post and leaves with it. On a break: the ones that come back.
     */
    public record AccessView(UUID grantId, AdminFunction function, boolean fromPost) { }
    public record InvitationView(UUID invitationId, String email, String post, String level, Instant createdAt,
            Instant expiresAt, String state, boolean cancellable) {
        @Override public String toString() { return "TeamInvitation[REDACTED]"; }
    }
    public record Assignable(String post, String level, String label) { }
    /**
     * {@code giveable}: the accesses the reader may give one by one, none for whoever does not. {@code posts}: what each post
     * opens, for the founder only, null otherwise.
     */
    public record TeamView(List<MemberView> members, List<InvitationView> invitations, List<Assignable> assignable,
            List<AdminFunction> giveable, List<PostView> posts) { }
    /** {@code functions}: what the post opens today; {@code start}: what it opened before any setting; {@code people}: who has it. */
    public record PostView(String post, String level, String label, List<AdminFunction> functions, List<AdminFunction> start, int people) { }
    /** One access a new setting opens or closes, and for how many people at once. */
    public record PostEffect(AdminFunction function, boolean opened, int people) { }
    /** {@code saved}: false when it was only asked what the setting would do. */
    public record PostSetting(PostView post, List<PostEffect> effects, boolean saved) { }

    private record Outcome<T>(T value, AdminException.Code refusal) { }
    /** Who acts: super administrator, or the holder of a post (null when none). */
    private record Actor(String id, boolean superAdmin, StaffPost post, StaffPost.Level level) {
        boolean mayManage(StaffPost target, StaffPost.Level targetLevel) {
            return superAdmin ? target != null && targetLevel != null && target.accepts(targetLevel)
                    : StaffPost.mayManage(post, level, target, targetLevel);
        }
        boolean sees(StaffPost target) { return superAdmin || StaffPost.seesWholeTeam(post) || (post != null && post == target); }
        boolean seesSuperAdmins() { return superAdmin || StaffPost.seesWholeTeam(post); }
    }
    private record PostRow(StaffPost post, StaffPost.Level level, String invitationId, Instant since, Instant pausedAt, String pausedBy, String pausedGrants) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final AdminCrypto crypto;
    private final String gate;
    private final EmailSender sender;

    /** @param sender null when no e-mail service is configured: inviting then answers 503, the rest works. */
    public AdminTeam(PersistentAdminService admin, EmailSender sender) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.crypto = admin.crypto();
        this.gate = admin.gate();
        this.sender = sender;
    }

    // ---- Reading ----

    /**
     * E6 (6 December 2026, after review): who sent a file of the media library, by post only, as the Team page names the
     * posts: « Publicité », « Design (responsable) » for a chief, « Suppléant », « Fondateur » for the super administrator,
     * « Ancien membre » once the post is gone. Never an address nor a part of an identifier. Runs inside the caller's
     * administrative transaction (MEDIA checked by the caller).
     */
    public Map<String, String> postLabels(Collection<String> accountIds) {
        Map<String, String> labels = new HashMap<>();
        if (accountIds == null || accountIds.isEmpty()) return labels;
        Set<String> wanted = new HashSet<>(accountIds);
        Set<String> superAdmins = new HashSet<>(jdbc.query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' AND revoked_at IS NULL",
                (rs, n) -> rs.getString(1), gate));
        jdbc.query("SELECT account_id,post,post_level FROM admin_staff_post WHERE gate_hash=?", rs -> {
            String id = rs.getString(1);
            StaffPost post = StaffPost.parse(rs.getString(2));
            StaffPost.Level level = StaffPost.parseLevel(rs.getString(3));
            if (!wanted.contains(id) || post == null || level == null) return;
            labels.put(id, post == StaffPost.SUPPLEANT ? "Suppléant" : post.label() + (level == StaffPost.Level.CHEF ? " (responsable)" : ""));
        }, gate);
        for (String id : wanted) {
            if (superAdmins.contains(id)) labels.put(id, "Fondateur");
            else labels.putIfAbsent(id, "Ancien membre");
        }
        return labels;
    }

    public TeamView team(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            Actor actor = actor(context);
            Instant now = session.serverTime();
            List<MemberView> members = new ArrayList<>();
            var giveable = admin.giveableBy(context);
            if (actor.seesSuperAdmins()) {
                for (String id : jdbc.query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND admin_function='HABILITATIONS' AND revoked_at IS NULL ORDER BY account_id",
                        (rs, n) -> rs.getString(1), gate)) {
                    members.add(new MemberView(UUID.fromString(id), null, null, SUPER_ADMIN, null, null, factorActive(id), lastSession(id),
                            id.equals(actor.id), false, null, null, false, null));
                }
            }
            for (var row : jdbc.query("SELECT p.account_id,p.post,p.post_level,p.assigned_at,i.id,i.email_cipher,i.key_id,p.paused_at,p.paused_by FROM admin_staff_post p LEFT JOIN admin_invitation i ON i.gate_hash=p.gate_hash AND i.id=p.invitation_id WHERE p.gate_hash=? ORDER BY p.post,p.assigned_at",
                    (rs, n) -> new Object[] { rs.getString(1), StaffPost.parse(rs.getString(2)), StaffPost.parseLevel(rs.getString(3)),
                            instant(rs.getObject(4, LocalDateTime.class)), rs.getString(5), rs.getBytes(6), rs.getString(7),
                            rs.getObject(8, LocalDateTime.class), rs.getString(9) }, gate)) {
                String id = (String) row[0];
                StaffPost post = (StaffPost) row[1];
                StaffPost.Level level = (StaffPost.Level) row[2];
                if (post == null || level == null || !actor.sees(post)) continue;
                boolean you = id.equals(actor.id), manageable = !you && actor.mayManage(post, level);
                Instant paused = row[7] == null ? null : instant((LocalDateTime) row[7]);
                members.add(new MemberView(UUID.fromString(id), email((String) row[4], (byte[]) row[5], (String) row[6]), null, post.name(),
                        level.name(), (Instant) row[3], factorActive(id), lastSession(id), you, manageable, emailBudgetGrant(actor, id), paused,
                        paused != null && manageable && resumable(actor, id, (String) row[8]), accesses(context, id, paused != null)));
            }
            // Accesses given one by one to somebody without a post: seen by whoever gives them, or nobody would think of closing them.
            if (!giveable.isEmpty()) {
                for (String id : jdbc.queryForList("SELECT DISTINCT g.account_id FROM admin_grant g WHERE g.gate_hash=? AND g.revoked_at IS NULL AND NOT EXISTS "
                        + "(SELECT 1 FROM admin_staff_post p WHERE p.gate_hash=g.gate_hash AND p.account_id=g.account_id)"
                        + FounderShield.outside("g.gate_hash", "g.account_id") + " ORDER BY g.account_id", String.class, gate)) {
                    members.add(new MemberView(UUID.fromString(id), null, null, NO_POST, null, null, factorActive(id), lastSession(id), id.equals(actor.id),
                            actor.superAdmin, emailBudgetGrant(actor, id), null, false, accesses(context, id, false)));
                }
            }
            List<InvitationView> invitations = new ArrayList<>();
            for (var row : jdbc.query("SELECT id,email_cipher,key_id,post,post_level,invited_by,created_at,expires_at FROM admin_invitation WHERE gate_hash=? AND state='pending' ORDER BY created_at DESC LIMIT 200",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2), rs.getString(3), StaffPost.parse(rs.getString(4)),
                            StaffPost.parseLevel(rs.getString(5)), rs.getString(6), instant(rs.getObject(7, LocalDateTime.class)),
                            instant(rs.getObject(8, LocalDateTime.class)) }, gate)) {
                StaffPost post = (StaffPost) row[3];
                StaffPost.Level level = (StaffPost.Level) row[4];
                Instant expires = (Instant) row[7];
                if (post == null || level == null || !actor.sees(post) || !now.isBefore(expires)) continue;
                boolean cancellable = actor.superAdmin || actor.id.equals(row[5]) || actor.mayManage(post, level);
                invitations.add(new InvitationView(UUID.fromString((String) row[0]), email((String) row[0], (byte[]) row[1], (String) row[2]),
                        post.name(), level.name(), (Instant) row[6], expires, "pending", cancellable));
            }
            return new Outcome<>(new TeamView(named(members), invitations, assignable(actor), giveable, actor.superAdmin ? posts() : null), null);
        }, code -> new Outcome<TeamView>(null, code)));
    }

    // ---- Invitations ----

    public InvitationView invite(char[] token, String client, char[] adminToken, String email, StaffPost post, StaffPost.Level level) {
        return invite(token, client, adminToken, email, post, level, null, null);
    }

    /**
     * Invites an address to a post; the e-mail leaves after the commit, and an e-mail that cannot leave cancels it. A prospector
     * (K119) must have his Ouimoon account already; he receives a code for the town {@code city}, or the one of {@code commercial},
     * somebody who signed people up before prospectors had an account.
     */
    public InvitationView invite(char[] token, String client, char[] adminToken, String email, StaffPost post, StaffPost.Level level, String city, UUID commercial) {
        if (post == null || level == null || !post.accepts(level)) throw invalid();
        if (post == StaffPost.PROSPECTEUR ? (city == null) == (commercial == null) || city != null && !Commercials.CITIES.contains(city)
                : city != null || commercial != null) throw invalid();
        String address;
        try { address = EmailAddress.normalize(email); } catch (IllegalArgumentException wrong) { throw invalid(); }
        String mac = admin.sessions().emailLookupHash(address);
        UUID id = UUID.randomUUID();
        InvitationView created = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            admin.lockGateShared();
            Actor actor = actor(context);
            if (!actor.mayManage(post, level)) return new Outcome<InvitationView>(null, AdminException.Code.POST_NOT_ALLOWED);
            if (sender == null) return new Outcome<InvitationView>(null, AdminException.Code.SERVICE_UNAVAILABLE);
            Instant now = session.serverTime();
            jdbc.update("UPDATE admin_invitation SET state='expired',open_marker=NULL,closed_at=?,closed_by='EXPIRED' WHERE gate_hash=? AND state='pending' AND expires_at<=?",
                    sql(now), gate, sql(now));
            List<String> accounts = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND email_lookup_mac=?",
                    (rs, n) -> rs.getString(1), gate, mac);
            if (!accounts.isEmpty() && inTeam(accounts.getFirst())) return new Outcome<InvitationView>(null, AdminException.Code.ALREADY_IN_TEAM);
            Integer pending = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND email_mac=? AND state='pending'",
                    Integer.class, gate, mac);
            if (pending != null && pending > 0) return new Outcome<InvitationView>(null, AdminException.Code.ALREADY_INVITED);
            if (post == StaffPost.PROSPECTEUR) {
                if (admin.prospectors() == null) return new Outcome<InvitationView>(null, AdminException.Code.SERVICE_UNAVAILABLE);
                if (accounts.isEmpty() || !open(accounts.getFirst())) return new Outcome<InvitationView>(null, AdminException.Code.ACCOUNT_REQUIRED);
                var refusal = admin.prospectors().refusal(accounts.getFirst(), commercial, now);
                if (refusal != null) return new Outcome<InvitationView>(null, refusal);
            }
            Integer today = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND invited_by=? AND created_at>?",
                    Integer.class, gate, actor.id, sql(now.minus(Duration.ofDays(1))));
            Integer open = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND state='pending'", Integer.class, gate);
            Integer mine = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND invited_by=? AND state='pending'",
                    Integer.class, gate, actor.id);
            Integer sameAddress = jdbc.queryForObject("SELECT COUNT(*) FROM admin_invitation WHERE gate_hash=? AND email_mac=? AND created_at>?",
                    Integer.class, gate, mac, sql(now.minus(Duration.ofDays(1))));
            if ((today != null && today >= DAILY_INVITATIONS) || (open != null && open >= PENDING_LIMIT)
                    || (mine != null && mine >= PENDING_PER_INVITER) || (sameAddress != null && sameAddress >= DAILY_PER_ADDRESS)) {
                return new Outcome<InvitationView>(null, AdminException.Code.TOO_MANY_INVITATIONS);
            }
            byte[] plain = address.getBytes(StandardCharsets.UTF_8);
            byte[] cipher;
            try { cipher = crypto.encrypt(plain, aad(id.toString(), crypto.keyId())); } finally { Arrays.fill(plain, (byte) 0); }
            Instant expires = now.plus(VALIDITY);
            jdbc.update("INSERT INTO admin_invitation (gate_hash,id,email_mac,email_cipher,key_id,post,post_level,invited_by,created_at,expires_at,state,open_marker,city,commercial_id) VALUES (?,?,?,?,?,?,?,?,?,?,'pending',1,?,?)",
                    gate, id.toString(), mac, cipher, crypto.keyId(), post.name(), level.name(), actor.id, sql(now), sql(expires), city,
                    commercial == null ? null : commercial.toString());
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.INVITATION, id.toString());
            if (commercial != null) MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PROSPECTOR_INVITED, id.toString());
            admin.auditEvent(now, "ADMIN_INVITATION_CREATED", actor.id, "TEAM", "admin_invitation", id.toString(),
                    PersistentAdminService.POST_REASON + post.name(), context.adminSessionId().toString());
            return new Outcome<>(new InvitationView(id, address, post.name(), level.name(), now, expires, "pending", true), null);
        }, code -> new Outcome<InvitationView>(null, code)));
        try {
            sender.send(new EmailSender.Message(address, post == StaffPost.PROSPECTEUR ? "Deviens prospecteur Ouimoon" : "Invitation dans l'équipe Ouimoon",
                    invitationText(post, level)));
        } catch (Exception notSent) {
            admin.inNewTransaction(() -> {
                int closed = jdbc.update("UPDATE admin_invitation SET state='cancelled',open_marker=NULL,closed_at=?,closed_by='EMAIL_FAILED' WHERE gate_hash=? AND id=? AND state='pending'",
                        sql(created.createdAt()), gate, id.toString());
                if (closed == 1) MoneySeals.seal(jdbc, gate, MoneySeals.Kind.INVITATION_CLOSED, id.toString());
                return closed;
            });
            throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        }
        return created;
    }

    /** Cancels a pending invitation; repeating it changes nothing. One the actor may not manage is reported as unknown. */
    public InvitationView cancel(char[] token, String client, char[] adminToken, UUID invitationId) {
        if (invitationId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            admin.lockGateShared();
            Actor actor = actor(context);
            var rows = jdbc.query("SELECT email_cipher,key_id,post,post_level,invited_by,created_at,expires_at,state FROM admin_invitation WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getBytes(1), rs.getString(2), StaffPost.parse(rs.getString(3)), StaffPost.parseLevel(rs.getString(4)),
                            rs.getString(5), instant(rs.getObject(6, LocalDateTime.class)), instant(rs.getObject(7, LocalDateTime.class)), rs.getString(8) },
                    gate, invitationId.toString());
            if (rows.isEmpty()) return new Outcome<InvitationView>(null, AdminException.Code.NOT_FOUND);
            Object[] row = rows.getFirst();
            StaffPost post = (StaffPost) row[2];
            StaffPost.Level level = (StaffPost.Level) row[3];
            if (post == null || level == null || !(actor.superAdmin || actor.id.equals(row[4]) || actor.mayManage(post, level))) {
                return new Outcome<InvitationView>(null, AdminException.Code.NOT_FOUND);
            }
            String email = email(invitationId.toString(), (byte[]) row[0], (String) row[1]);
            if (!"pending".equals(row[7])) {
                return new Outcome<>(new InvitationView(invitationId, email, post.name(), level.name(), (Instant) row[5], (Instant) row[6],
                        (String) row[7], false), null);
            }
            Instant now = session.serverTime();
            jdbc.update("UPDATE admin_invitation SET state='cancelled',open_marker=NULL,closed_at=?,closed_by=? WHERE gate_hash=? AND id=? AND state='pending'",
                    sql(now), actor.id, gate, invitationId.toString());
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.INVITATION_CLOSED, invitationId.toString());
            admin.auditEvent(now, "ADMIN_INVITATION_CANCELLED", actor.id, "TEAM", "admin_invitation", invitationId.toString(),
                    PersistentAdminService.POST_REASON + post.name(), context.adminSessionId().toString());
            return new Outcome<>(new InvitationView(invitationId, email, post.name(), level.name(), (Instant) row[5], (Instant) row[6],
                    "cancelled", false), null);
        }, code -> new Outcome<InvitationView>(null, code)));
    }

    // ---- Members ----

    public MemberView changePost(char[] token, String client, char[] adminToken, UUID accountId, StaffPost post, StaffPost.Level level) {
        return changePost(token, client, adminToken, accountId, post, level, null);
    }

    /**
     * Moves a member to another post or level: the rights of the old post that the new one lacks are removed. {@code city}: the town
     * of the code of somebody who becomes a prospector (K119). The post they already have changes nothing: it would give back what
     * was taken from the person.
     */
    public MemberView changePost(char[] token, String client, char[] adminToken, UUID accountId, StaffPost post, StaffPost.Level level, String city) {
        if (accountId == null || post == null || level == null || !post.accepts(level)
                || city != null && (post != StaffPost.PROSPECTEUR || !Commercials.CITIES.contains(city))) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            admin.lockGateShared();
            Actor actor = actor(context);
            String target = accountId.toString();
            AdminException.Code refusal = targetRefusal(actor, target);
            if (refusal != null) return new Outcome<MemberView>(null, refusal);
            PostRow current = postRow(target);
            if (current == null || !actor.sees(current.post)) return new Outcome<MemberView>(null, AdminException.Code.NOT_FOUND);
            if (!actor.mayManage(current.post, current.level) || !actor.mayManage(post, level)) {
                return new Outcome<MemberView>(null, AdminException.Code.POST_NOT_ALLOWED);
            }
            if (current.pausedAt != null) return new Outcome<MemberView>(null, AdminException.Code.MEMBER_PAUSED);
            if (post == current.post && level == current.level) return new Outcome<>(shown(context, actor, accountId, current), null);
            Instant now = session.serverTime();
            if (post == StaffPost.PROSPECTEUR) {
                if (admin.prospectors() == null) return new Outcome<MemberView>(null, AdminException.Code.SERVICE_UNAVAILABLE);
                var reason = admin.prospectors().refusal(target, null, now);
                if (reason != null) return new Outcome<MemberView>(null, reason);
                if (!admin.prospectors().arrive(target, city, null, actor.id, now)) return new Outcome<MemberView>(null, AdminException.Code.INVALID_REQUEST);
            }
            Set<AdminFunction> wanted = admin.postFunctions(post, level), given = admin.passed(actor.id, target, post, level);
            for (var grant : postGrants(target)) {
                if (!wanted.contains(grant.function)) revokeGrant(grant.id, actor.id, "TEAM_POST_CHANGE", now);
            }
            // Founder, 13 December 2026: the assistance mailbox given by a chief of the customer service belongs to the members
            // of that service; leaving it (or becoming a chief) ends it. What the super administrator gave stays.
            if (post != StaffPost.SERVICE_CLIENT || level != StaffPost.Level.MEMBRE) {
                for (String grant : jdbc.query("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='SUPPORT_MAIL' "
                        + "AND revoked_at IS NULL AND reason_code=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, target, SupportMailbox.CHIEF_REASON)) {
                    revokeGrant(grant, actor.id, "TEAM_POST_CHANGE", now);
                }
            }
            // After what ends: a post that carries the mailbox gives its own, never the one a chief had lent.
            for (AdminFunction function : given) {
                admin.insertGrantIfMissing(target, function, actor.id, PersistentAdminService.POST_REASON + post.name(), now);
            }
            // A chief who leaves that post no longer stands behind those he gave the mailbox to.
            if (post != StaffPost.SERVICE_CLIENT || level != StaffPost.Level.CHEF) {
                admin.revokeSupportMailGivenBy(target, actor.id, "TEAM_POST_CHANGE", now, context.adminSessionId().toString());
            }
            jdbc.update("UPDATE admin_staff_post SET post=?,post_level=?,assigned_at=?,assigned_by=? WHERE gate_hash=? AND account_id=?",
                    post.name(), level.name(), sql(now), actor.id, gate, target);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.POST, target);
            cancelInvitationsBy(target, actor.id, now);
            admin.auditEvent(now, "ADMIN_POST_CHANGED", actor.id, "TEAM", "identity_account", target,
                    PersistentAdminService.POST_REASON + post.name(), context.adminSessionId().toString());
            return new Outcome<>(shown(context, actor, accountId, new PostRow(post, level, current.invitationId, now, null, null, null)), null);
        }, code -> new Outcome<MemberView>(null, code)));
    }

    /**
     * Puts a member on a break, or resumes them (K119). On a break every access ends at once, those of the post and the others,
     * with the open administrative sessions; the post and the authenticator stay. Resumed: the same accesses, without what the
     * founder closed for that post meanwhile, and with what he opened. Whom the founder paused, he alone resumes. The same
     * request again changes nothing.
     */
    public MemberView pause(char[] token, String client, char[] adminToken, UUID accountId, boolean paused) {
        if (accountId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            admin.lockGateShared();
            Actor actor = actor(context);
            String target = accountId.toString();
            AdminException.Code refusal = targetRefusal(actor, target);
            if (refusal != null) return new Outcome<MemberView>(null, refusal);
            PostRow current = postRow(target);
            if (current == null || !actor.sees(current.post)) return new Outcome<MemberView>(null, AdminException.Code.NOT_FOUND);
            if (!actor.mayManage(current.post, current.level)) return new Outcome<MemberView>(null, AdminException.Code.POST_NOT_ALLOWED);
            if (paused == (current.pausedAt != null)) return new Outcome<>(shown(context, actor, accountId, current), null);
            if (!paused && !resumable(actor, target, current.pausedBy)) return new Outcome<MemberView>(null, AdminException.Code.FOUNDER_ONLY);
            Instant now = session.serverTime();
            if (paused) {
                var ended = new ArrayList<String>();
                for (var grant : admin.heldBy(target)) {
                    revokeGrant(grant.toString(), actor.id, BREAK, now);
                    ended.add(grant.toString());
                }
                // A line that opens nothing (reopened by hand) is closed too, and never comes back.
                for (String rest : jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL FOR UPDATE", String.class, gate, target)) {
                    revokeGrant(rest, actor.id, BREAK, now);
                }
                jdbc.update("UPDATE admin_staff_post SET paused_at=?,paused_by=?,paused_grants=? WHERE gate_hash=? AND account_id=?",
                        sql(now), actor.id, String.join(",", ended), gate, target);
                MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PAUSE, target);
                // The mailbox a chief had lent ends with his own access, as when he leaves; he lends it again once resumed.
                admin.revokeSupportMailGivenBy(target, actor.id, "GRANTOR_LOST_ACCESS", now, context.adminSessionId().toString());
                jdbc.update("UPDATE admin_session SET ended_at=?,end_reason=? WHERE gate_hash=? AND account_id=? AND ended_at IS NULL", sql(now), BREAK, gate, target);
            } else {
                Set<AdminFunction> today = admin.postFunctions(current.post, current.level);
                for (var grant : endedByBreak(target, current)) {
                    boolean fromPost = grant.reason.startsWith(PersistentAdminService.POST_REASON);
                    if (fromPost && !today.contains(grant.function)) continue;
                    // The mailbox a chief had lent, while he still holds it himself.
                    if (SupportMailbox.CHIEF_REASON.equals(grant.reason) && !admin.functionsOf(grant.grantedBy).contains(AdminFunction.SUPPORT_MAIL)) continue;
                    admin.insertGrantIfMissing(target, grant.function, grant.grantedBy, grant.reason, now);
                }
                jdbc.update("UPDATE admin_staff_post SET paused_at=NULL,paused_by=NULL,paused_grants=NULL WHERE gate_hash=? AND account_id=?", gate, target);
                MoneySeals.sealNone(jdbc, gate, MoneySeals.Kind.PAUSE, target);
                for (AdminFunction function : admin.passed(actor.id, target, current.post, current.level)) {
                    if (admin.mayReceive(target, function)) {
                        admin.insertGrantIfMissing(target, function, actor.id, PersistentAdminService.POST_REASON + current.post.name(), now);
                    }
                }
            }
            admin.auditEvent(now, paused ? "ADMIN_TEAM_PAUSED" : "ADMIN_TEAM_RESUMED", actor.id, "TEAM", "identity_account", target,
                    PersistentAdminService.POST_REASON + current.post.name(), context.adminSessionId().toString());
            return new Outcome<>(shown(context, actor, accountId, postRow(target)), null);
        }, code -> new Outcome<MemberView>(null, code)));
    }

    /**
     * Removes a member from the team: every right ends at once, with their open administrative sessions and their
     * authenticator. Review 5 (M1, 6 December 2026): the grants given directly by the super administrator (EMAIL_BUDGET,
     * a mission) end too, in the same transaction as those of the post: nobody out of the team keeps an access. Whom the founder
     * paused, he alone removes (K119): removed then invited back by somebody else, the break would be over.
     */
    public MemberView remove(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            admin.lockGateShared();
            Actor actor = actor(context);
            String target = accountId.toString();
            AdminException.Code refusal = targetRefusal(actor, target);
            if (refusal != null) return new Outcome<MemberView>(null, refusal);
            PostRow current = postRow(target);
            // K119: somebody who only holds accesses given one by one leaves the same way, by the founder.
            boolean withoutPost = current == null && actor.superAdmin && !admin.functionsOf(target).isEmpty();
            if (current == null && !withoutPost || current != null && !actor.sees(current.post)) return new Outcome<MemberView>(null, AdminException.Code.NOT_FOUND);
            if (current != null && !actor.mayManage(current.post, current.level)) return new Outcome<MemberView>(null, AdminException.Code.POST_NOT_ALLOWED);
            if (current != null && current.pausedAt != null && !resumable(actor, target, current.pausedBy)) return new Outcome<MemberView>(null, AdminException.Code.FOUNDER_ONLY);
            Instant now = session.serverTime();
            for (var grant : postGrants(target)) revokeGrant(grant.id, actor.id, "TEAM_REMOVAL", now);
            admin.revokeSupportMailGivenBy(target, actor.id, "TEAM_REMOVAL", now, context.adminSessionId().toString());
            for (var grant : directGrants(target)) {
                revokeGrant(grant.id, actor.id, "TEAM_REMOVAL", now);
                admin.auditEvent(now, "ADMIN_REVOKE", actor.id, "TEAM", "admin_grant", grant.id, "TEAM_REMOVAL", context.adminSessionId().toString());
            }
            jdbc.update("DELETE FROM admin_staff_post WHERE gate_hash=? AND account_id=?", gate, target);
            MoneySeals.sealNone(jdbc, gate, MoneySeals.Kind.POST, target);
            if (current != null && current.pausedAt != null) MoneySeals.sealNone(jdbc, gate, MoneySeals.Kind.PAUSE, target);
            // No function is left: the sessions end, and someone invited back later enrolls a new authenticator (an old
            // phone never opens the new post).
            jdbc.update("UPDATE admin_session SET ended_at=?,end_reason='TEAM_REMOVAL' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                    sql(now), gate, target);
            jdbc.update("DELETE FROM admin_totp WHERE gate_hash=? AND account_id=?", gate, target);
            MoneySeals.factorTaken(jdbc, gate, target);
            cancelInvitationsBy(target, actor.id, now);
            String post = current == null ? NO_POST : current.post.name();
            admin.auditEvent(now, "ADMIN_TEAM_REMOVAL", actor.id, "TEAM", "identity_account", target,
                    PersistentAdminService.POST_REASON + post, context.adminSessionId().toString());
            return new Outcome<>(named(List.of(new MemberView(accountId, current == null ? null : email(current.invitationId), null, post,
                    current == null ? null : current.level.name(), current == null ? null : current.since, factorActive(target), lastSession(target),
                    false, false, null, null, false, null))).getFirst(), null);
        }, code -> new Outcome<MemberView>(null, code)));
    }

    // ---- What a post opens ----

    /**
     * The founder sets what a post opens (K119: « chaque poste à mon bon vouloir »), and he alone: the deputy, who holds
     * everything else, could otherwise open his own post wider than he was given. {@code save} false: says what it would do and
     * changes nothing. Who already has the post gains or loses, at once, the accesses ticked or unticked and no other: what was
     * given or taken back from a person stays so. A post opens something, or it would not be one.
     */
    public PostSetting setPost(char[] token, String client, char[] adminToken, StaffPost post, StaffPost.Level level, Set<AdminFunction> functions, boolean save) {
        if (post == null || level == null || !post.accepts(level) || functions == null || functions.isEmpty() || !post.possible().containsAll(functions)
                || post == StaffPost.PROSPECTEUR && !functions.contains(AdminFunction.PROSPECTION)) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.TEAM, (session, context) -> {
            if (!context.allows(AdminFunction.HABILITATIONS)) return new Outcome<PostSetting>(null, AdminException.Code.FOUNDER_ONLY);
            admin.lockGateShared();
            String actor = context.accountId().toString(), id = PersistentAdminService.settingOf(post, level);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            Set<AdminFunction> before = admin.postFunctions(post, level);
            var effects = new ArrayList<PostEffect>();
            EnumSet<AdminFunction> opened = EnumSet.copyOf(functions), closed = EnumSet.noneOf(AdminFunction.class);
            opened.removeAll(before);
            closed.addAll(before);
            closed.removeAll(functions);
            if (save && !(opened.isEmpty() && closed.isEmpty())) {
                EnumSet<AdminFunction> added = EnumSet.copyOf(functions), removed = EnumSet.noneOf(AdminFunction.class);
                added.removeAll(post.functions(level));
                removed.addAll(post.functions(level));
                removed.removeAll(functions);
                jdbc.update("INSERT INTO admin_post_setting (gate_hash,id,added,removed,changed_by,changed_at) VALUES (?,?,?,?,?,?) "
                        + "ON DUPLICATE KEY UPDATE added=VALUES(added),removed=VALUES(removed),changed_by=VALUES(changed_by),changed_at=VALUES(changed_at)",
                        gate, id, names(added), names(removed), actor, sql(now));
                MoneySeals.seal(jdbc, gate, MoneySeals.Kind.POST_SETTING, id);
            }
            // Somebody on a break gains or loses them when resumed, as the post is that day.
            var holders = jdbc.queryForList("SELECT account_id FROM admin_staff_post WHERE gate_hash=? AND post=? AND post_level=? AND paused_at IS NULL ORDER BY account_id",
                    String.class, gate, post.name(), level.name());
            var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, holders);
            for (AdminFunction function : AdminFunction.values()) {
                boolean opens = opened.contains(function);
                if (!opens && !closed.contains(function)) continue;
                int people = 0;
                for (String holder : holders) {
                    if (!genuine.contains(holder)) continue;
                    if (opens) {
                        if (admin.functionsOf(holder).contains(function) || !admin.mayReceive(holder, function)) continue;
                        if (save) admin.insertGrant(UUID.randomUUID().toString(), holder, function, actor, PersistentAdminService.POST_REASON + post.name(), now);
                        people++;
                        continue;
                    }
                    var ending = postGrants(holder).stream().filter(grant -> grant.function == function).toList();
                    if (ending.isEmpty()) continue;
                    people++;
                    if (!save) continue;
                    for (var grant : ending) revokeGrant(grant.id, actor, SETTING, now);
                    if (function == AdminFunction.SUPPORT_MAIL) {
                        admin.revokeSupportMailGivenBy(holder, actor, "GRANTOR_LOST_ACCESS", now, context.adminSessionId().toString());
                    }
                }
                effects.add(new PostEffect(function, opens, people));
                if (save) admin.auditEvent(now, "ADMIN_POST_SETTING", actor, "HABILITATIONS", "admin_post_setting", id, (opens ? "ADDED_" : "REMOVED_") + function,
                        context.adminSessionId().toString());
            }
            return new Outcome<>(new PostSetting(postView(post, level, save ? admin.postFunctions(post, level) : EnumSet.copyOf(functions)), effects, save), null);
        }, code -> new Outcome<PostSetting>(null, code)));
    }
    private static String names(Collection<AdminFunction> functions) { return String.join(",", functions.stream().map(AdminFunction::name).toList()); }

    private List<PostView> posts() {
        List<PostView> all = new ArrayList<>();
        for (StaffPost post : StaffPost.values()) {
            for (StaffPost.Level level : StaffPost.Level.values()) {
                if (post.accepts(level)) all.add(postView(post, level, admin.postFunctions(post, level)));
            }
        }
        return all;
    }
    private PostView postView(StaffPost post, StaffPost.Level level, Set<AdminFunction> functions) {
        Integer people = jdbc.queryForObject("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND post=? AND post_level=?", Integer.class, gate,
                post.name(), level.name());
        return new PostView(post.name(), level.name(), post.label(), functions.stream().sorted().toList(), post.functions(level).stream().sorted().toList(),
                people == null ? 0 : people);
    }

    // ---- Internals ----

    private Actor actor(PersistentAdminService.AdminContext context) {
        String id = context.accountId().toString();
        PostRow row = postRow(id);
        return new Actor(id, context.allows(AdminFunction.HABILITATIONS), row == null ? null : row.post, row == null ? null : row.level);
    }

    /** Never oneself, never the super administrator. */
    private AdminException.Code targetRefusal(Actor actor, String target) {
        if (actor.id.equals(target)) return AdminException.Code.SELF_GRANT_FORBIDDEN;
        if (admin.functionsOf(target).contains(AdminFunction.HABILITATIONS)) {
            // Someone who does not see the super administrator in the list learns nothing more by trying an identifier.
            return actor.seesSuperAdmins() ? AdminException.Code.SUPER_ADMIN_ONLY : AdminException.Code.NOT_FOUND;
        }
        return null;
    }

    private PostRow postRow(String account) {
        var rows = jdbc.query("SELECT post,post_level,invitation_id,assigned_at,paused_at,paused_by,paused_grants FROM admin_staff_post WHERE gate_hash=? AND account_id=? FOR UPDATE",
                (rs, n) -> new PostRow(StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)), rs.getString(3),
                        instant(rs.getObject(4, LocalDateTime.class)), rs.getObject(5) == null ? null : instant(rs.getObject(5, LocalDateTime.class)),
                        rs.getString(6), rs.getString(7)), gate, account);
        if (rows.isEmpty() || rows.getFirst().post == null || rows.getFirst().level == null
                || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, account)) return null;
        return rows.getFirst();
    }

    /** The address a team member was invited with, or null (not in the team, or unreadable); inside a transaction. */
    String memberEmail(String account) {
        PostRow row = postRow(account);
        return row == null ? null : email(row.invitationId);
    }

    private MemberView shown(PersistentAdminService.AdminContext context, Actor actor, UUID accountId, PostRow row) {
        String target = accountId.toString();
        return named(List.of(new MemberView(accountId, email(row.invitationId), null, row.post.name(), row.level.name(), row.since, factorActive(target),
                lastSession(target), false, true, emailBudgetGrant(actor, target), row.pausedAt, row.pausedAt != null && resumable(actor, target, row.pausedBy),
                accesses(context, target, row.pausedAt != null)))).getFirst();
    }
    /** Whom the founder paused, nobody else resumes nor removes; nor a break the server did not write. */
    private boolean resumable(Actor actor, String account, String pausedBy) {
        return actor.superAdmin || MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PAUSE, account) && !FounderShield.holds(jdbc, gate, pausedBy);
    }

    /** The name each one wrote in their account, when the profiles can be read here. */
    private List<MemberView> named(List<MemberView> members) {
        if (admin.prospectors() == null || members.isEmpty()) return members;
        Map<UUID, String> names = admin.prospectors().names(members.stream().map(MemberView::accountId).toList());
        return members.stream().map(one -> new MemberView(one.accountId, one.email, names.get(one.accountId), one.post, one.level, one.since, one.secondFactorActive,
                one.lastAdminSessionAt, one.you, one.manageable, one.emailBudgetGrantId, one.pausedAt, one.resumable, one.accesses)).toList();
    }

    /** The accesses of a member for whoever may change them; null for the others, and for the accounts out of their reach. */
    private List<AccessView> accesses(PersistentAdminService.AdminContext context, String account, boolean paused) {
        if (!admin.mayGiveTo(context, UUID.fromString(account))) return null;
        if (paused) {
            PostRow row = postRow(account);
            return row == null ? List.of() : endedByBreak(account, row).stream().map(one -> new AccessView(UUID.fromString(one.id), one.function,
                    one.reason.startsWith(PersistentAdminService.POST_REASON))).sorted(java.util.Comparator.comparing(AccessView::function)).toList();
        }
        var held = admin.heldBy(account);
        if (held.isEmpty()) return List.of();
        List<Object> arguments = new ArrayList<>(List.of(gate));
        held.forEach(id -> arguments.add(id.toString()));
        return jdbc.query("SELECT id,admin_function,reason_code FROM admin_grant WHERE gate_hash=? AND id IN (" + String.join(",", java.util.Collections.nCopies(held.size(), "?"))
                + ")", (rs, n) -> new AccessView(UUID.fromString(rs.getString(1)), AdminFunction.valueOf(rs.getString(2)),
                        rs.getString(3).startsWith(PersistentAdminService.POST_REASON)), arguments.toArray()).stream()
                .sorted(java.util.Comparator.comparing(AccessView::function)).toList();
    }

    private record Ended(String id, AdminFunction function, String grantedBy, String reason) { }
    /** What the break of this member ended, exactly as the server wrote it; nothing when that list was touched by hand. */
    private List<Ended> endedByBreak(String account, PostRow row) {
        if (row.pausedGrants == null || row.pausedGrants.isEmpty() || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PAUSE, account)) return List.of();
        List<String> ids = List.of(row.pausedGrants.split(","));
        List<Object> arguments = new ArrayList<>(List.of(gate, account, BREAK));
        arguments.addAll(ids);
        var ended = jdbc.query("SELECT id,admin_function,granted_by,reason_code FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoke_reason=? AND id IN ("
                + String.join(",", java.util.Collections.nCopies(ids.size(), "?")) + ") ORDER BY granted_at,id",
                (rs, n) -> new Ended(rs.getString(1), AdminFunction.valueOf(rs.getString(2)), rs.getString(3), rs.getString(4)), arguments.toArray());
        var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.GRANT, ids);
        return ended.stream().filter(one -> genuine.contains(one.id)).toList();
    }

    private boolean open(String account) {
        Integer active = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", Integer.class, gate, account);
        return active != null && active > 0;
    }

    private record Grant(String id, AdminFunction function) { }
    /** The active grants that come from a post (never a grant given directly by the super administrator). */
    private List<Grant> postGrants(String account) {
        return jdbc.query("SELECT id,admin_function FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL AND LEFT(reason_code,5)=? FOR UPDATE",
                (rs, n) -> new Grant(rs.getString(1), AdminFunction.valueOf(rs.getString(2))), gate, account, PersistentAdminService.POST_REASON);
    }

    /**
     * Review 5 (M1): the other active grants, given directly by the super administrator (the super administrator's own
     * SUPER_ADMIN_ALL grants never belong to a member that may be removed).
     */
    private List<Grant> directGrants(String account) {
        return jdbc.query("SELECT id,admin_function FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL AND LEFT(reason_code,5)<>? FOR UPDATE",
                (rs, n) -> new Grant(rs.getString(1), AdminFunction.valueOf(rs.getString(2))), gate, account, PersistentAdminService.POST_REASON);
    }

    /** Review 5 (L7): the member's active EMAIL_BUDGET grant (the deputy's comes with his post, K106), for the super administrator only; null otherwise. */
    private UUID emailBudgetGrant(Actor actor, String account) {
        if (!actor.superAdmin) return null;
        List<String> ids = jdbc.query("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='EMAIL_BUDGET' AND revoked_at IS NULL "
                + "AND reason_code<>? ORDER BY granted_at DESC,id LIMIT 1",
                (rs, n) -> rs.getString(1), gate, account, PersistentAdminService.SUPER_ADMIN_ALL);
        return ids.isEmpty() ? null : UUID.fromString(ids.getFirst());
    }

    private void revokeGrant(String grantId, String actor, String reason, Instant now) {
        admin.endGrant(grantId, actor, reason, now);
    }

    /** A person whose post changes or ends no longer stands behind the invitations they sent. */
    private void cancelInvitationsBy(String inviter, String actor, Instant now) {
        for (String id : jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=? AND invited_by=? AND state='pending' FOR UPDATE",
                String.class, gate, inviter)) {
            jdbc.update("UPDATE admin_invitation SET state='cancelled',open_marker=NULL,closed_at=?,closed_by=? WHERE gate_hash=? AND id=?",
                    sql(now), actor, gate, id);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.INVITATION_CLOSED, id);
        }
    }

    private boolean inTeam(String account) {
        Integer post = jdbc.queryForObject("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND account_id=?", Integer.class, gate, account);
        return (post != null && post > 0) || !admin.functionsOf(account).isEmpty();
    }

    private boolean factorActive(String account) {
        Integer active = jdbc.queryForObject("SELECT COUNT(*) FROM admin_totp WHERE gate_hash=? AND account_id=? AND state='active'",
                Integer.class, gate, account);
        return active != null && active > 0;
    }

    private Instant lastSession(String account) {
        var last = jdbc.query("SELECT MAX(created_at) FROM admin_session WHERE gate_hash=? AND account_id=?",
                (rs, n) -> rs.getObject(1, LocalDateTime.class), gate, account);
        return last.isEmpty() || last.getFirst() == null ? null : instant(last.getFirst());
    }

    private List<Assignable> assignable(Actor actor) {
        List<Assignable> list = new ArrayList<>();
        for (StaffPost post : StaffPost.values()) {
            for (StaffPost.Level level : StaffPost.Level.values()) {
                if (actor.mayManage(post, level)) list.add(new Assignable(post.name(), level.name(), post.label()));
            }
        }
        return list;
    }

    private String email(String invitationId) {
        if (invitationId == null) return null;
        var rows = jdbc.query("SELECT email_cipher,key_id FROM admin_invitation WHERE gate_hash=? AND id=?",
                (rs, n) -> new Object[] { rs.getBytes(1), rs.getString(2) }, gate, invitationId);
        return rows.isEmpty() ? null : email(invitationId, (byte[]) rows.getFirst()[0], (String) rows.getFirst()[1]);
    }

    /** The address kept with the invitation, or null when it cannot be read (another key, for instance). */
    private String email(String invitationId, byte[] cipher, String keyId) {
        if (invitationId == null || cipher == null || !crypto.keyId().equals(keyId)) return null;
        try {
            byte[] plain = crypto.decrypt(cipher, aad(invitationId, keyId));
            try { return new String(plain, StandardCharsets.UTF_8); } finally { Arrays.fill(plain, (byte) 0); }
        } catch (RuntimeException unreadable) { return null; }
    }

    private byte[] aad(String invitationId, String keyId) { return AdminCrypto.aad("waka-admin-invitation-v1", gate, invitationId, keyId); }

    /** French, without any link or code: the person goes to the administration by themselves. */
    static String invitationText(StaffPost post, StaffPost.Level level) {
        if (post == StaffPost.PROSPECTEUR) {
            return "Bonjour,\n\nOuimoon te propose de devenir prospecteur : tu fais connaître Ouimoon autour de toi et tu inscris des chauffeurs "
                    + "et des clients avec ton propre code.\n\n"
                    + "Pour commencer, dans les 7 jours :\n"
                    + "1. Ouvre admin.ouimoon.com et connecte-toi avec ton compte Ouimoon : cette adresse e-mail et ton mot de passe (ou avec Google, "
                    + "si ton compte utilise Google avec cette même adresse).\n"
                    + "2. Si ton adresse n'est pas encore confirmée, touche « Confirmer mon adresse » : un code à 6 chiffres t'est "
                    + "envoyé par e-mail. Saisis-le avec ton mot de passe (le même ou un nouveau).\n"
                    + "3. Touche « Première connexion : afficher le QR code », scanne-le avec une application d'authentification "
                    + "(Google Authenticator par exemple), puis saisis les codes demandés.\n"
                    + "4. La page « Mes inscrits » s'ouvre : tu y trouves ton code, tes deux QR codes et les personnes inscrites grâce à toi.\n\n"
                    + "Bon à savoir : tant que tu es prospecteur, ton code de parrainage ne prend plus de nouvelle personne, ton code de prospecteur "
                    + "le remplace. Tes filleuls d'avant restent, avec leurs bonus.\n\n"
                    + "Ouimoon ne te demandera jamais ton mot de passe ni tes codes, ni par téléphone ni par message.\n\n"
                    + "Si tu ne t'attendais pas à ce message, ignore-le simplement.";
        }
        String role = post == StaffPost.SUPPLEANT ? post.label() : post.label() + (level == StaffPost.Level.CHEF ? ", responsable" : ", membre");
        return "Bonjour,\n\nTu es invité(e) à rejoindre l'équipe Ouimoon : " + role + ".\n\n"
                + "Pour accepter, dans les 7 jours :\n"
                + "1. Si tu n'as pas encore de compte Ouimoon, crée-le avec cette adresse e-mail, dans l'application Ouimoon ou sur ouimoon.com.\n"
                + "2. Ouvre admin.ouimoon.com et connecte-toi avec cette adresse e-mail et ton mot de passe (ou avec Google, "
                + "si ton compte utilise Google avec cette même adresse).\n"
                + "3. Si ton adresse n'est pas encore confirmée, touche « Confirmer mon adresse » : un code à 6 chiffres t'est "
                + "envoyé par e-mail. Saisis-le avec ton mot de passe (le même ou un nouveau).\n"
                + "4. Touche « Première connexion : afficher le QR code », scanne-le avec une application d'authentification "
                + "(Google Authenticator par exemple), puis saisis les codes demandés.\n\n"
                + "Ouimoon ne te demandera jamais ton mot de passe ni tes codes, ni par téléphone ni par message.\n\n"
                + "Si tu ne t'attendais pas à cette invitation, ignore simplement cet e-mail.";
    }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new AdminException(outcome.refusal);
        return outcome.value;
    }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "AdminTeam[REDACTED]"; }
}
