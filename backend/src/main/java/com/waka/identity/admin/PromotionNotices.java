package com.waka.identity.admin;

import com.waka.finance.PromotionService;
import com.waka.finance.PromotionService.PromotionView;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.RateWindows;
import java.text.NumberFormat;
import java.time.Clock;
import java.time.Duration;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.Executor;
import java.util.concurrent.RejectedExecutionException;

/**
 * Founder, 16 December 2026 (« moi ou le chef des finance ou l'admin adjoint »): the e-mails of the launch offers that wait
 * for a second person. Those who may accept one are told it waits, never the person who created it; the super administrator
 * is told when somebody else accepted or refused it. The offer and the posts only: no name, no address. Sent after the
 * commit on their own threads; a reserve of {@value #PER_DAY} a day, outside the service's budget, so that creating and
 * withdrawing offers again and again floods nobody. An e-mail that does not leave changes nothing: the offer waits on the page.
 */
public final class PromotionNotices implements PromotionService.Notices {
    static final int PER_DAY = 40;
    private static final String WHERE = "\n\nAdministration Ouimoon, section « Offres ».";

    interface Mail { boolean send(String accountId, String subject, String text); }

    private final PersistentAdminService admin;
    private final Mail mail;
    private final Executor threads;
    private final RateWindows reserve;

    public PromotionNotices(PersistentAdminService admin, EmailAccounts emails, Clock clock, Executor threads) {
        this(admin, (account, subject, text) -> emails.sendReminder(UUID.fromString(account), subject, text, Map.of()), clock, threads);
        Objects.requireNonNull(emails);
    }

    PromotionNotices(PersistentAdminService admin, Mail mail, Clock clock, Executor threads) {
        this.admin = Objects.requireNonNull(admin);
        this.mail = Objects.requireNonNull(mail);
        this.threads = Objects.requireNonNull(threads);
        this.reserve = new RateWindows(clock::millis, new RateWindows.Window(PER_DAY, Duration.ofDays(1)));
    }

    @Override public void waiting(PromotionView offer, UUID creator) {
        send("admin_function IN ('HABILITATIONS','PROMOTION_APPROVAL')", List.of(creator.toString()), "Une offre attend ton accord",
                describe(offer) + "\n\nCréée par : " + post(offer.createdBy())
                + ".\n\nElle ne donne aucune réduction tant qu’une deuxième personne ne l’a pas accordée." + WHERE);
    }

    @Override public void decided(PromotionView offer, UUID creator, UUID decider) {
        boolean accepted = !"refused".equals(offer.state());
        send("admin_function='HABILITATIONS'", List.of(decider.toString()), accepted ? "Une offre a été accordée" : "Une offre a été refusée",
                describe(offer) + "\n\nCréée par : " + post(offer.createdBy()) + ".\n" + (accepted ? "Accordée par : " : "Refusée par : ")
                + post(offer.decidedBy()) + "." + (accepted ? "\n\nTu peux l’arrêter à tout moment." : "") + WHERE);
    }

    private void send(String holders, List<String> except, String subject, String text) {
        try {
            threads.execute(() -> {
                try {
                    for (String account : admin.jdbc().query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND " + holders
                            + " AND revoked_at IS NULL ORDER BY account_id", (rs, n) -> rs.getString(1), admin.gate())) {
                        if (except.contains(account)) continue;
                        RateWindows.Taken slot = reserve.take("promotions");
                        if (!slot.counted()) return;
                        if (!mail.send(account, subject, text)) reserve.release(slot);
                    }
                } catch (RuntimeException notSent) { /* the offer waits on the page */ }
            });
        } catch (RejectedExecutionException full) { /* the offer waits on the page */ }
    }

    static String describe(PromotionView offer) {
        String discount = "percent".equals(offer.discountKind())
                ? offer.discountValue() + " % de réduction, " + francs(offer.maxDiscountXaf()) + " au plus par course"
                : francs(offer.discountValue()) + " de réduction par course";
        return "« " + offer.label() + " » : " + discount + ", " + offer.ridesPerClient() + (offer.ridesPerClient() == 1 ? " course" : " courses")
                + " par client." + ("referred".equals(offer.kind()) ? " Pour ceux qui ont donné le code de leur parrain, sur leurs premières courses en ville." : "")
                + "\nBudget payé par Ouimoon : " + francs(offer.budgetXaf()) + " au plus.";
    }

    private static String francs(long amount) { return NumberFormat.getIntegerInstance(Locale.FRANCE).format(amount) + " F"; }
    private static String post(String label) { return label == null ? "un membre de l’équipe" : label; }

    @Override public String toString() { return "PromotionNotices[REDACTED]"; }
}
