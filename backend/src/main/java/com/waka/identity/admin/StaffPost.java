package com.waka.identity.admin;

import java.util.EnumSet;
import java.util.Set;

/**
 * K42 (founder, 4 December 2026): the posts of the Ouimoon team. A post gives a fixed set of functions; a chief also
 * receives TEAM to recruit members of their own service. Who may give which post is decided here, on the server only.
 * Founder, 30 December 2026: besides the posts, the deputy gives and takes back accesses one by one, those he holds, to
 * anyone but the founder and himself (PersistentAdminService.Giver); the posts below keep their own rules.
 * Founder, 1 January 2027 (K119: « chaque poste à mon bon vouloir »): what is written here is what a post opens at the start. He
 * may change it; what it opens today is read by {@link PersistentAdminService#postFunctions}, never here.
 */
public enum StaffPost {
    /** K106 (founder, 30 December 2026: « donnes lui les acces deja »): every access there is or will be, but the founder's own. */
    SUPPLEANT("Administrateur suppléant", EnumSet.complementOf(EnumSet.of(AdminFunction.HABILITATIONS, AdminFunction.PROSPECTION))),
    EXAMINATEUR("Examinateur", EnumSet.of(AdminFunction.ADMISSION)),
    SERVICE_CLIENT("Service client", EnumSet.of(AdminFunction.ASSISTANCE)),
    FINANCES("Finances", EnumSet.of(AdminFunction.FINANCE)),
    RH("Ressources humaines", EnumSet.of(AdminFunction.TEAM)),
    MARKETING("Marketing", EnumSet.of(AdminFunction.STATISTICS, AdminFunction.PROMOTIONS)),
    PUBLICITAIRE("Publicité", EnumSet.of(AdminFunction.STATISTICS, AdminFunction.MEDIA)),
    DESIGNER("Design", EnumSet.of(AdminFunction.MEDIA)),
    GRAPHISTE("Graphisme", EnumSet.of(AdminFunction.MEDIA)),
    AUDITEUR("Audit", EnumSet.of(AdminFunction.AUDIT)),
    /** K119: signs people up in the street; needs a Ouimoon account first, has a code, and sees only the people who came with it. */
    PROSPECTEUR("Prospecteur", EnumSet.of(AdminFunction.PROSPECTION));

    public enum Level { CHEF, MEMBRE }

    private final String label;
    private final Set<AdminFunction> functions;
    StaffPost(String label, Set<AdminFunction> functions) { this.label = label; this.functions = functions; }

    public String label() { return label; }

    /** The deputy and the prospector have a single level; every other post exists as chief or member. */
    public boolean accepts(Level level) { return level != (this == SUPPLEANT ? Level.MEMBRE : this == PROSPECTEUR ? Level.CHEF : null); }

    /** What a post may open: every access of the office but the founder's own; the prospector's also has his space, always. */
    public Set<AdminFunction> possible() {
        EnumSet<AdminFunction> all = EnumSet.copyOf(AdminFunction.OFFICE);
        all.remove(AdminFunction.HABILITATIONS);
        if (this == PROSPECTEUR) all.add(AdminFunction.PROSPECTION);
        return all;
    }

    public Set<AdminFunction> functions(Level level) {
        EnumSet<AdminFunction> all = EnumSet.copyOf(functions);
        // Never through a post: what makes the founder is his alone.
        all.remove(AdminFunction.HABILITATIONS);
        if (this == SUPPLEANT) return all;
        if (level == Level.CHEF) all.add(AdminFunction.TEAM);
        // Founder, 16 December 2026: a launch offer waits for him, the chief of finances or the deputy; never the marketing.
        if (level == Level.CHEF && this == FINANCES) all.add(AdminFunction.PROMOTION_APPROVAL);
        // What follows is given person by person, on « Accès des agents »; of the posts, only the deputy's carries it.
        // The e-mail budget (founder, 6 December 2026).
        all.remove(AdminFunction.EMAIL_BUDGET);
        // Founder, 7 December 2026: where people connect, even counted by zone.
        all.remove(AdminFunction.CONNECTION_ZONES);
        // Founder, 13 December 2026: the reset of the statistics.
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
        // K119: naming a prospector gives a code that counts people; the founder's and his deputy's, never human resources'.
        if (post == PROSPECTEUR) return actorPost == SUPPLEANT;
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
