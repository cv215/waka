package com.waka.identity.admin;

import com.waka.identity.session.EmailAccounts;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

/**
 * Founder, 15 December 2026 (« il y'a vraiment un problème sur les retraits »): when the Mobile Money provider refuses
 * withdrawals, each super administrator (HABILITATIONS) reads it by e-mail within a minute, with the provider's reason
 * and what to do about it, then at most one summary an hour. A count and short codes only: no name, number or amount.
 * Kept in memory: a restart forgets the hour and what was not told yet, never any money (the person already has it back).
 */
public final class RefusedWithdrawalAlert {
    static final Duration EVERY = Duration.ofHours(1), RETRY = Duration.ofMinutes(5);
    /** Beyond this many different reasons at once, the others are counted together. */
    private static final int REASONS = 8;
    /** What the founder does about each reason SasPay documents (docs.saspay.me, payouts, read on 15 December 2026). */
    private static final Map<String, String> ADVICE = Map.of(
            "ip_not_whitelisted", "l’adresse de notre serveur n’est pas autorisée. Dans SasPay : Développeur, IP Whitelist.",
            "payout_not_enabled", "les retraits ne sont pas activés sur ton compte SasPay. Demande-le à leur service client. "
                    + "En attendant, l’application affiche « Retraits bientôt ouverts ». Quand ils confirment, fais un retrait de 2 000 F : "
                    + "dès qu’il part, l’annonce disparaît pour tout le monde.",
            "api_key_scope_forbidden", "la clé SasPay n’a pas le droit d’envoyer de l’argent. Il faut une clé « Encaissement et décaissement ».",
            "insufficient_balance", "le solde disponible chez SasPay ne suffit pas (administration, section « Argent »).",
            "wallet_frozen", "SasPay bloque ton compte. Contacte leur service client.",
            "no_route_available", "SasPay n’a pas de chemin ouvert vers cet opérateur. Contacte leur service client.",
            "failed_later", "SasPay avait accepté l’envoi, puis l’a annulé. Regarde l’opération dans SasPay.");

    /** What a round told: how many refusals, and whether the e-mail left. */
    public record Told(int refused, boolean sent) { }
    interface Mail { boolean send(String subject, String text); }

    private final Mail mail;
    private final Clock clock;
    private final Map<String, Integer> waiting = new LinkedHashMap<>();
    private Instant notBefore = Instant.EPOCH;
    private boolean triedAgain;

    public RefusedWithdrawalAlert(PersistentAdminService admin, EmailAccounts emails, Clock clock) {
        this((subject, text) -> {
            boolean sent = false;
            for (String account : admin.jdbc().query("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? "
                    + "AND admin_function='HABILITATIONS' AND revoked_at IS NULL ORDER BY account_id", (rs, n) -> rs.getString(1), admin.gate())) {
                if (emails.sendReminder(UUID.fromString(account), subject, text, Map.of())) sent = true;
            }
            admin.auditEvent(clock.instant().truncatedTo(ChronoUnit.MICROS), sent ? "WITHDRAWALS_REFUSED_TOLD" : "WITHDRAWALS_REFUSED_NOT_TOLD", null,
                    AdminFunction.HABILITATIONS.name(), "withdrawal", "REFUSED", "PROVIDER_REFUSED", null);
            return sent;
        }, clock);
        Objects.requireNonNull(admin);
        Objects.requireNonNull(emails);
    }

    RefusedWithdrawalAlert(Mail mail, Clock clock) {
        this.mail = Objects.requireNonNull(mail);
        this.clock = Objects.requireNonNull(clock);
    }

    /** Takes note of one refusal; called while the person waits, so it does nothing else. */
    public synchronized void refused(String code) {
        String reason = code == null ? "unknown" : code;
        if (!waiting.containsKey(reason) && waiting.size() >= REASONS) reason = "unknown";
        waiting.merge(reason, 1, Integer::sum);
    }

    /** Sends what waits when the last summary left an hour ago or more; one that could not leave is tried again 5 minutes later, then hourly. */
    public Told tell() {
        Map<String, Integer> told;
        synchronized (this) {
            if (waiting.isEmpty() || clock.instant().isBefore(notBefore)) return new Told(0, false);
            told = new LinkedHashMap<>(waiting);
        }
        int refused = told.values().stream().mapToInt(Integer::intValue).sum();
        boolean sent = false;
        try {
            sent = mail.send(refused == 1 ? "Un retrait n’a pas pu partir" : refused + " retraits n’ont pas pu partir", text(told, refused));
        } finally {
            synchronized (this) {
                notBefore = clock.instant().plus(sent || triedAgain ? EVERY : RETRY);
                triedAgain = !sent;
                if (sent) told.forEach((reason, count) -> waiting.computeIfPresent(reason, (r, now) -> now > count ? now - count : null));
            }
        }
        return new Told(refused, sent);
    }

    private static String text(Map<String, Integer> told, int refused) {
        StringBuilder text = new StringBuilder(refused == 1
                ? "SasPay n’a pas envoyé 1 retrait. L’argent a été rendu à la personne, frais compris."
                : "SasPay n’a pas envoyé " + refused + " retraits. L’argent a été rendu à chaque personne, frais compris.");
        told.forEach((reason, count) -> text.append("\n\n").append(count).append(" × ").append(reason).append(" : ")
                .append(ADVICE.getOrDefault(reason, "raison donnée par SasPay. Transmets-la à leur service client.")));
        return text.append("\n\nTant que la raison n’est pas réglée, les prochains retraits peuvent être refusés aussi.").toString();
    }

    @Override public String toString() { return "RefusedWithdrawalAlert[REDACTED]"; }
}
