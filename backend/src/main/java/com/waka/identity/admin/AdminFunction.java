package com.waka.identity.admin;

/**
 * Separate administrative functions (03.09 A01); one person may hold several, each checked separately.
 * PRIVACY (R12) handles requests about personal data, separately from ride assistance.
 * K42 (founder, 4 December 2026): TEAM manages the team within the limits of one's post (StaffPost); STATISTICS and
 * MEDIA open the marketing and design tools. HABILITATIONS is the super administrator's, who holds every function.
 * K43 (founder, 4 December 2026): PROMOTIONS creates, pauses and ends the launch offers paid by Ouimoon.
 * K48 (founder, 6 December 2026): EMAIL_BUDGET, « Budget d'e-mails », raises the service's e-mail budget for a chosen
 * time. Only the super administrator holds it or grants it to a member directly: no post carries it (see StaffPost).
 * Founder, 7 December 2026: CONNECTION_ZONES, « Connexions par ville », reads, in each town, the active drivers, the
 * active passengers and the inactive people (counts only, see ConnectionZones). Given like EMAIL_BUDGET: by the super administrator only, never by a post.
 * Founder, 13 December 2026: STATISTICS_RESET, « Remise à zéro des statistiques », counts a category of statistics again
 * from now, or gives its full figures back (StatisticsBaselines); nothing is deleted. By the super administrator only.
 * Founder, 13 December 2026: SUPPORT_MAIL, « Boîte assistance », reads and answers the e-mails of assistance@ouimoon.com
 * (SupportMailbox). No post carries it: the super administrator gives it to anyone in the team, and a chief of the customer
 * service who holds it gives it to the members of that service only; nobody else hands it on.
 * Founder, 16 December 2026 (« moi ou le chef des finance ou l'admin adjoint »): PROMOTION_APPROVAL, « Accord des offres »,
 * accepts or refuses a launch offer created by someone else, before it starts. Carried by the deputy and the chief of finances.
 * Founder, 30 December 2026 (K105): wherever a line above says « by the super administrator only », the deputy may also take the
 * access back from somebody, and give it when he holds it himself; never HABILITATIONS (PersistentAdminService.Giver).
 * Founder, 30 December 2026 (K106: « permet moi de pouvoir donner vraiment tout les acces mais donnes lui les acces deja »):
 * what he alone opened becomes an access he may give: CONTROLS « Interrupteurs et prix », LIVE_RIDES « Suivi des courses »,
 * SETTINGS « Réglages », MAPS « Cartes », FOUNDER_NOTES « Carnet du fondateur » and DIRECTION « Décisions réservées » (the
 * month's discount, the commercials, what a driver gives before sending, the search of a device, the examiner's account).
 * The deputy's post carries them all. HABILITATIONS is what makes the founder: his accesses, his account and his file stay
 * out of everybody's reach (« juste qu'il peut pas me toucher »), so it is never given.
 * Founder, 1 January 2027 (K119): PROSPECTION, « Mes inscrits », is the space of a prospector: his own code and the people who
 * came with it, nothing else. It comes with that post only: it is not an access of the office, so nobody gives it one by one,
 * no other post opens it, and neither the founder nor his deputy holds it ({@link #OFFICE}).
 */
public enum AdminFunction { ADMISSION, ASSISTANCE, FINANCE, AUDIT, HABILITATIONS, PRIVACY, TEAM, STATISTICS, MEDIA, PROMOTIONS,
    EMAIL_BUDGET, CONNECTION_ZONES, STATISTICS_RESET, SUPPORT_MAIL, PROMOTION_APPROVAL, CONTROLS, LIVE_RIDES, SETTINGS, MAPS,
    FOUNDER_NOTES, DIRECTION, PROSPECTION;

    /** Every access of the office: what the founder holds, and what can be given or put in a post. */
    public static final java.util.Set<AdminFunction> OFFICE = java.util.Collections.unmodifiableSet(java.util.EnumSet.complementOf(java.util.EnumSet.of(PROSPECTION)));

    /** Opened by HABILITATIONS alone before K106: the founder keeps them at every moment, also in a session already open. */
    private static final java.util.Set<AdminFunction> FOUNDERS = java.util.EnumSet.of(CONTROLS, LIVE_RIDES, SETTINGS, MAPS, FOUNDER_NOTES, DIRECTION);
    boolean founders() { return FOUNDERS.contains(this); }
}
