package com.waka.identity.admin;

import java.util.EnumSet;
import java.util.Set;

/**
 * K42 (founder, 4 December 2026): the posts of the Ouimoon team. A post gives a fixed set of functions; a chief also
 * receives TEAM to recruit members of their own service. Who may give which post is decided here, on the server only.
 * Founder, 30 December 2026: besides the posts, the deputy gives and takes back accesses one by one, those he holds, to
 * anyone but the founder and himself (PersistentAdminService.Giver); the posts below keep their own rules.
 */
public enum StaffPost {
    SUPPLEANT("Administrateur suppléant", EnumSet.of(AdminFunction.ADMISSION, AdminFunction.ASSISTANCE, AdminFunction.PRIVACY,
            AdminFunction.AUDIT, AdminFunction.TEAM, AdminFunction.STATISTICS, AdminFunction.MEDIA)),
    EXAMINATEUR("Examinateur", EnumSet.of(AdminFunction.ADMISSION)),
    SERVICE_CLIENT("Service client", EnumSet.of(AdminFunction.ASSISTANCE)),
    FINANCES("Finances", EnumSet.of(AdminFunction.FINANCE)),
    RH("Ressources humaines", EnumSet.of(AdminFunction.TEAM)),
    MARKETING("Marketing", EnumSet.of(AdminFunction.STATISTICS, AdminFunction.PROMOTIONS)),
    PUBLICITAIRE("Publicité", EnumSet.of(AdminFunction.STATISTICS, AdminFunction.MEDIA)),
    DESIGNER("Design", EnumSet.of(AdminFunction.MEDIA)),
    GRAPHISTE("Graphisme", EnumSet.of(AdminFunction.MEDIA)),
    AUDITEUR("Audit", EnumSet.of(AdminFunction.AUDIT));

    public enum Level { CHEF, MEMBRE }

    private final String label;
    private final Set<AdminFunction> functions;
    StaffPost(String label, Set<AdminFunction> functions) { this.label = label; this.functions = functions; }

    public String label() { return label; }

    /** The deputy has a single level; every other post exists as chief or member. */
    public boolean accepts(Level level) { return this != SUPPLEANT || level == Level.CHEF; }

    public Set<AdminFunction> functions(Level level) {
        EnumSet<AdminFunction> all = EnumSet.copyOf(functions);
        if (level == Level.CHEF) all.add(AdminFunction.TEAM);
        // Founder, 16 December 2026: a launch offer waits for him, the chief of finances or the deputy; never the marketing.
        if (level == Level.CHEF && (this == FINANCES || this == SUPPLEANT)) all.add(AdminFunction.PROMOTION_APPROVAL);
        // Never through a post: the super administrator's function stays the founder's alone, and the e-mail budget is
        // given by him only, member by member (founder, 6 December 2026), so no chief or deputy can hand it on.
        all.remove(AdminFunction.HABILITATIONS);
        all.remove(AdminFunction.EMAIL_BUDGET);
        // Founder, 7 December 2026: where people connect, even counted by zone, is given by the super administrator only.
        all.remove(AdminFunction.CONNECTION_ZONES);
        // Founder, 13 December 2026: the reset of the statistics is entrusted by him only, member by member.
        all.remove(AdminFunction.STATISTICS_RESET);
        // Founder, 13 December 2026: the assistance mailbox is given person by person (SupportMailbox), never by a post.
        all.remove(AdminFunction.SUPPORT_MAIL);
        return all;
    }

    /** Deputy, finances and audit are given by the super administrator only. */
    public boolean superAdminOnly() { return this == SUPPLEANT || this == FINANCES || this == AUDITEUR; }

    /**
     * May an actor holding {@code actorPost}/{@code actorLevel} (null for none) give, change or remove {@code post} at
     * {@code level}? The super administrator is checked before this and may do everything.
     */
    public static boolean mayManage(StaffPost actorPost, Level actorLevel, StaffPost post, Level level) {
        if (actorPost == null || actorLevel == null || post == null || level == null || !post.accepts(level)) return false;
        if (post.superAdminOnly()) return false;
        // Founder, 5 December 2026 (« Vous, puis le chef examinateur »): examiners read identity papers and licences.
        // The chief examiner is appointed by the super administrator only; members by him or by a chief examiner.
        // Neither human resources nor the deputy appoint, move or remove an examiner.
        if (post == EXAMINATEUR) return actorPost == EXAMINATEUR && actorLevel == Level.CHEF && level == Level.MEMBRE;
        return switch (actorPost) {
            case SUPPLEANT -> true;
            case RH -> actorLevel == Level.CHEF ? !(post == RH && level == Level.CHEF) : level == Level.MEMBRE && post != RH;
            default -> actorLevel == Level.CHEF && post == actorPost && level == Level.MEMBRE;
        };
    }

    /** Sees the whole team (others see their own service only). */
    public static boolean seesWholeTeam(StaffPost actorPost) { return actorPost == SUPPLEANT || actorPost == RH; }

    public static StaffPost parse(String value) {
        for (StaffPost post : values()) if (post.name().equals(value)) return post;
        return null;
    }
    public static Level parseLevel(String value) {
        for (Level level : Level.values()) if (level.name().equals(value)) return level;
        return null;
    }
}
