package com.waka.identity.admin;

import com.waka.identity.admission.PieceReviews;
import com.waka.mobility.voyage.PersistentVoyageService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * Founder, 16 December 2026 (« je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur ce qui
 * concerne leur travail »): the kinds of work somebody of the team is told about. Each says which function handles it, who
 * of those may not (his own file, his own money, what he decided himself), where it is handled, and its words: never a
 * name, a number or an amount.
 *
 * <p>{@code waiting}: what waits now, read from the same tables and conditions as the administration's own pages, as rows
 * (ref, since, a, b, c, extra); a, b, c are the accounts concerned, {@code extra} the post of somebody who arrived or the
 * author of an offer. {@link #WITHDRAWALS_STOPPED} alone is asked of the money guard, not of a table.
 */
enum StaffNoticeKind {
    DANGER(Subject.DANGER, AdminFunction.ASSISTANCE, "assistance", "Danger signalé", "dangers signalés",
            "SELECT id AS ref,updated_at AS since,client_account_id AS a,driver_account_id AS b FROM incident "
                    + "WHERE gate_hash=? AND state='open' AND category='safety' AND NOT " + StaffNoticeKind.ANSWERED),
    /**
     * K116 (31 December 2026): the return of something forgotten that waits for the assistance: its driver has not answered for
     * fifteen minutes, it went wrong, or the object is not handed over two hours after the payment, the time of the road added.
     */
    RETURN_WAITING(Subject.REPORTS, AdminFunction.ASSISTANCE, "assistance", "Retour d’un objet oublié à suivre", "retours d’objets oubliés à suivre",
            "SELECT id AS ref,changed_at AS since,client_account_id AS a,driver_account_id AS b FROM lost_item_return WHERE gate_hash=? AND (state='disputed' "
                    + "OR state='asked' AND asked_at<=? OR state IN ('paid','on_way','arrived') AND paid_at+INTERVAL COALESCE(trip_seconds,0) SECOND<=?)") {
        @Override Object[] values(String gate, Instant now) {
            return new Object[] { gate, sql(now.minus(com.waka.mobility.incident.LostItemReturns.ANSWER_WITHIN)),
                    sql(now.minus(com.waka.mobility.incident.LostItemReturns.HANDOVER_WITHIN)) };
        }
    },
    WITHDRAWALS_STOPPED(Subject.WITHDRAWALS, AdminFunction.FINANCE, "finance", "Retraits d’argent arrêtés", "arrêts des retraits d’argent", null),
    DRIVER_FILE(Subject.FILES, AdminFunction.ADMISSION, "applications", "Nouveau dossier de chauffeur à examiner",
            "dossiers de chauffeur à examiner",
            "SELECT id AS ref,submitted_at AS since,account_id AS a FROM driver_application WHERE gate_hash=? AND state='submitted'") {
        @Override boolean mayHandle(Member member, Waiting waiting) { return member.founder() || super.mayHandle(member, waiting); }
    },
    DRIVER_PIECE(Subject.PIECES, AdminFunction.ADMISSION, "applications", "Nouvelle pièce de chauffeur à examiner",
            "pièces de chauffeur à examiner", PieceReviews.FOR_NOTICES) {
        @Override boolean mayHandle(Member member, Waiting waiting) { return member.founder() || super.mayHandle(member, waiting); }
    },
    /** Not while the person's file waits too: its video is examined with it. */
    IDENTITY_VIDEO(Subject.PIECES, AdminFunction.ADMISSION, "applications", "Nouvelle vidéo d’identité à examiner",
            "vidéos d’identité à examiner",
            "SELECT v.id AS ref,v.created_at AS since,v.account_id AS a FROM identity_video v WHERE v.gate_hash=? AND v.state='received' "
                    + "AND v.current_marker=1 AND v.content_erased_at IS NULL AND v.erase_after IS NULL AND EXISTS (SELECT 1 FROM identity_account acc "
                    + "WHERE acc.gate_hash=v.gate_hash AND acc.id=v.account_id AND acc.status='ACTIVE') AND NOT EXISTS (SELECT 1 FROM driver_application f "
                    + "WHERE f.gate_hash=v.gate_hash AND f.account_id=v.account_id AND f.state='submitted')"),
    VEHICLE_CONDITION(Subject.PIECES, AdminFunction.ADMISSION, "applications", "État d’une voiture à vérifier", "états de voiture à vérifier",
            "SELECT c.id AS ref,c.declared_at AS since,c.account_id AS a FROM vehicle_condition c WHERE c.gate_hash=? AND c.state='pending' "
                    + "AND EXISTS (SELECT 1 FROM identity_account acc WHERE acc.gate_hash=c.gate_hash AND acc.id=c.account_id AND acc.status='ACTIVE') "
                    + "AND EXISTS (SELECT 1 FROM driver_application f WHERE f.gate_hash=c.gate_hash AND f.account_id=c.account_id "
                    + "AND f.state='approved' AND (f.serving_marker=1 OR f.open_marker=1))"),
    /**
     * K99 (founder, 26 December 2026: « Rappel au chauffeur et à l'équipe »): a paper of the car a driver works with expired
     * (it ends at midnight in Douala, 23:00 UTC). Nothing is blocked; the line ends when the new one is sent.
     */
    CAR_PAPER_EXPIRED(Subject.PIECES, AdminFunction.ADMISSION, "applications", "Papier de voiture expiré", "papiers de voiture expirés",
            "SELECT r.document_id AS ref,TIMESTAMP(d.valid_until,'23:00:00') AS since,r.account_id AS a FROM car_paper_reminder r "
                    + "JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id AND " + com.waka.identity.admission.CarPapers.TO_RENEW
                    + " WHERE r.gate_hash=? AND d.valid_until<? AND EXISTS (SELECT 1 FROM identity_account acc WHERE acc.gate_hash=r.gate_hash "
                    + "AND acc.id=r.account_id AND acc.status='ACTIVE') AND EXISTS (SELECT 1 FROM driver_application f WHERE f.gate_hash=r.gate_hash "
                    + "AND f.account_id=r.account_id AND f.state='approved' AND (f.serving_marker=1 OR f.open_marker=1))") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, LocalDate.ofInstant(now, StaffNotices.DOUALA) }; }
    },
    /** Decided by the founder, the deputy or the chief examiner, never by the examiner who asked. */
    DRIVER_REMOVAL(Subject.FILES, AdminFunction.ADMISSION, "applications", "Demande de retrait d’un chauffeur à décider",
            "demandes de retrait de chauffeur à décider",
            "SELECT id AS ref,requested_at AS since,driver_account_id AS a,requested_by AS b FROM driver_withdrawal WHERE gate_hash=? AND state='pending'") {
        @Override boolean suits(Member member) {
            return super.suits(member) && (member.founder() || member.post == StaffPost.SUPPLEANT
                    || member.post == StaffPost.EXAMINATEUR && member.level == StaffPost.Level.CHEF);
        }
    },
    REPORT(Subject.REPORTS, AdminFunction.ASSISTANCE, "assistance", "Nouveau signalement à traiter", "signalements à traiter",
            "SELECT id AS ref,updated_at AS since,client_account_id AS a,driver_account_id AS b FROM incident "
                    + "WHERE gate_hash=? AND category<>'payment' AND (state='contested' OR state='open' AND (category<>'safety' OR " + StaffNoticeKind.ANSWERED + "))"),
    PAYMENT_DISPUTE(Subject.DISPUTES, AdminFunction.ASSISTANCE, "assistance", "Litige de paiement à traiter", "litiges de paiement à traiter",
            "SELECT id AS ref,updated_at AS since,client_account_id AS a,driver_account_id AS b FROM incident "
                    + "WHERE gate_hash=? AND category='payment' AND state IN ('open','contested')"),
    /**
     * K118 (founder, 1 January 2027): a quarter of an hour after a ride, its client still does not say whether they arrived, and
     * gave a number. The line ends when somebody opens it, when the client answers or when the ride is settled. A colleague's
     * ride is left to the founder, who reads it in the list: nobody else may open their number.
     */
    SILENT_ARRIVAL(Subject.ARRIVALS, AdminFunction.ASSISTANCE, "assistance", "Un client ne répond pas après sa course : écris-lui",
            "clients ne répondent pas après leur course",
            "SELECT r.id AS ref,r.arrival_checked_at AS since,r.client_account_id AS a,r.driver_account_id AS b FROM ride_reservation r WHERE r.gate_hash=? AND "
                    + com.waka.mobility.ride.SilentArrivals.TO_WRITE_TO + " AND NOT " + com.waka.identity.admission.ContactNumbers.CLIENT_OF_THE_TEAM
                    + " AND EXISTS (SELECT 1 FROM contact_number n WHERE n.gate_hash=r.gate_hash AND n.account_id=r.client_account_id)"),
    VOYAGE_BLOCKED(Subject.VOYAGES, AdminFunction.ASSISTANCE, "assistance", "Embarquement bloqué sur un voyage", "embarquements bloqués",
            "SELECT id AS ref,departure_at AS since,driver_account_id AS a FROM voyage WHERE gate_hash=? AND state='published' "
                    + "AND boarding_failures>=" + PersistentVoyageService.MAX_BOARDING_FAILURES),
    VOYAGE_SEAT(Subject.VOYAGES, AdminFunction.ASSISTANCE, "assistance", "Place de voyage à régler", "places de voyage à régler",
            PersistentVoyageService.FOR_NOTICES) {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now.minus(PersistentVoyageService.UNSETTLED)) }; }
    },
    SUPPORT_MAIL(Subject.MAIL, AdminFunction.SUPPORT_MAIL, "supportMail", "Nouvel e-mail dans la boîte assistance", "e-mails sans réponse",
            "SELECT id AS ref,last_message_at AS since FROM support_mail_thread WHERE gate_hash=? AND last_direction='in'"),
    /** The same as the finances' « À traiter »: to check, or without an answer of the provider for an hour. */
    PAYMENT_CASE(Subject.PAYMENTS, AdminFunction.FINANCE, "finance", "Paiement ou retrait à régler", "paiements ou retraits à régler",
            "SELECT id AS ref,created_at AS since,account_id AS a FROM payment WHERE gate_hash=? AND (state='review' OR state='pending' AND created_at<=?) "
                    + "UNION ALL SELECT id,created_at,account_id FROM withdrawal WHERE gate_hash=? AND state IN ('pending','sent') AND created_at<=?") {
        @Override Object[] values(String gate, Instant now) {
            LocalDateTime hourAgo = sql(now.minus(Duration.ofHours(1)));
            return new Object[] { gate, hourAgo, gate, hourAgo };
        }
    },
    REFUND(Subject.REFUNDS, AdminFunction.FINANCE, "finance", "Remboursement à accorder ou à refuser", "remboursements à accorder ou à refuser",
            "SELECT id AS ref,decided_at AS since,client_account_id AS a,driver_account_id AS b,decided_by AS c FROM refund_request "
                    + "WHERE gate_hash=? AND state='pending'"),
    PROVIDER_GAP(Subject.GAPS, AdminFunction.FINANCE, "finance", "Écart avec SasPay à regarder", "écarts avec SasPay à regarder",
            "SELECT id AS ref,found_at AS since FROM provider_gap WHERE gate_hash=? AND closed_at IS NULL"),
    /**
     * K108 (founder, 30 December 2026: « une alerte sur les frais saspay ou d'un autre agrégateur de paiement dans le cas où ça
     * change »): the provider announces or takes other fees than those Ouimoon counts with. The line ends with the answer.
     */
    PROVIDER_RATES(Subject.FEES, AdminFunction.CONTROLS, "controls", "Des frais de paiement différents : à toi de valider", "changements de frais à valider",
            "SELECT id AS ref,found_at AS since FROM provider_rates_notice WHERE gate_hash=? AND state='open'"),
    OFFER_WAITING(Subject.OFFERS, AdminFunction.PROMOTION_APPROVAL, "promotions", "Une offre attend ton accord", "offres attendent ton accord",
            "SELECT id AS ref,created_at AS since,created_by AS a FROM promotion WHERE gate_hash=? AND kind<>'monthly' AND state='pending' AND ends_at>?") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now) }; }
    },
    /** K88 (founder, 22 December 2026): the budget of the month's offers, which the founder alone accepts. */
    MONTHLY_OFFER_WAITING(Subject.OFFERS, AdminFunction.DIRECTION, "promotions", "La remise du mois attend ton accord", "remises du mois attendent ton accord",
            "SELECT id AS ref,created_at AS since FROM promotion WHERE gate_hash=? AND kind='monthly' AND state='pending' AND ends_at>?") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now) }; }
        /** The page that decides it opens with the offers. */
        @Override boolean suits(Member member) {
            return member.founder() || super.suits(member) && (member.functions.contains(AdminFunction.PROMOTIONS)
                    || member.functions.contains(AdminFunction.PROMOTION_APPROVAL));
        }
    },
    OFFER_ACCEPTED(Subject.OFFERS, AdminFunction.PROMOTIONS, "promotions", "Une offre a été accordée", "offres accordées",
            "SELECT id AS ref,decided_at AS since,decided_by AS a,created_by AS extra FROM promotion WHERE gate_hash=? AND kind<>'monthly' "
                    + "AND state NOT IN ('pending','refused') AND decided_by<>created_by AND decided_at>?") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now.minus(NEWS)) }; }
        @Override boolean mayHandle(Member member, Waiting waiting) { return toAuthor(member, waiting); }
        @Override boolean news() { return true; }
    },
    OFFER_REFUSED(Subject.OFFERS, AdminFunction.PROMOTIONS, "promotions", "Une offre a été refusée", "offres refusées",
            "SELECT id AS ref,decided_at AS since,decided_by AS a,created_by AS extra FROM promotion WHERE gate_hash=? AND kind<>'monthly' "
                    + "AND state='refused' AND decided_by<>created_by AND decided_at>?") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now.minus(NEWS)) }; }
        @Override boolean mayHandle(Member member, Waiting waiting) { return toAuthor(member, waiting); }
        @Override boolean news() { return true; }
    },
    PRIVACY_REQUEST(Subject.PRIVACY, AdminFunction.PRIVACY, "privacy", "Demande sur des données personnelles à traiter",
            "demandes sur des données personnelles à traiter",
            "SELECT id AS ref,received_at AS since,account_id AS a FROM privacy_request WHERE gate_hash=? AND state='received'"),
    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): 80 % of a maps service's allowance of the UTC day is spent. Told
     * to the founder alone, who decides what more calls may cost; ends by itself the next day.
     */
    MAPS_NEAR(Subject.MAPS, AdminFunction.STATISTICS, "statistics", "Cartes : plafond du jour bientôt atteint",
            "plafonds de cartes bientôt atteints",
            "SELECT CONCAT(service,'-',day) AS ref,updated_at AS since FROM maps_allowance WHERE gate_hash=? AND day=? "
                    + "AND used*10>=daily_limit*8 AND used<daily_limit") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, LocalDate.ofInstant(now, ZoneOffset.UTC) }; }
        @Override boolean suits(Member member) { return member.founder(); }
    },
    /** The allowance is spent: no client gets a price from this service until 1:00 in Douala. */
    MAPS_SPENT(Subject.MAPS, AdminFunction.STATISTICS, "statistics", "Cartes : plafond du jour atteint, plus de prix pour les clients",
            "plafonds de cartes atteints",
            "SELECT CONCAT(service,'-',day) AS ref,updated_at AS since FROM maps_allowance WHERE gate_hash=? AND day=? AND used>=daily_limit") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, LocalDate.ofInstant(now, ZoneOffset.UTC) }; }
        @Override boolean suits(Member member) { return member.founder(); }
    },
    /** Told to those who see that post on the « Équipe » page (the founder, the deputy, human resources, the chief of that service). */
    TEAM_JOINED(Subject.TEAM, AdminFunction.TEAM, "team", "Une personne invitée est arrivée dans l’équipe",
            "personnes invitées arrivées dans l’équipe",
            "SELECT id AS ref,closed_at AS since,accepted_account AS a,post AS extra FROM admin_invitation WHERE gate_hash=? AND state='accepted' AND closed_at>?") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { gate, sql(now.minus(NEWS)) }; }
        @Override boolean mayHandle(Member member, Waiting waiting) {
            return super.mayHandle(member, waiting) && (member.founder() || StaffPost.seesWholeTeam(member.post)
                    || member.post != null && member.post.name().equals(waiting.extra));
        }
        @Override boolean news() { return true; }
    },
    /**
     * K105 (30 December 2026): the deputy gives and takes back accesses, a chief gives the mailbox. An access opens documents or
     * money: the founder learns of each one that he did not decide himself. Another post, or somebody taken out of the team,
     * moves several accesses at once: one line, read from the journal. Those of an accepted invitation are told as an arrival.
     */
    ACCESS_CHANGED(Subject.ACCESS, AdminFunction.HABILITATIONS, "grants", "Un accès ou un poste a été changé par quelqu’un d’autre que toi",
            "accès ou postes changés par quelqu’un d’autre que toi",
            "SELECT id AS ref,granted_at AS since,granted_by AS a FROM admin_grant WHERE gate_hash=? AND granted_at>? AND CHAR_LENGTH(granted_by)=36 "
                    + "AND LEFT(reason_code,5)<>'POST_' UNION ALL SELECT CONCAT(id,'-r'),revoked_at,revoked_by FROM admin_grant WHERE gate_hash=? "
                    + "AND revoked_at>? AND CHAR_LENGTH(revoked_by)=36 AND LEFT(revoke_reason,5)<>'TEAM_' UNION ALL "
                    + "SELECT CONVERT(CONCAT('p',e.id) USING ascii) COLLATE ascii_bin,e.occurred_at,CONVERT(e.actor_ref USING ascii) COLLATE ascii_bin "
                    + "FROM audit_event e WHERE e.occurred_at>? AND e.object_type='identity_account' AND e.event_type IN ('ADMIN_POST_CHANGED','ADMIN_TEAM_REMOVAL') "
                    + "AND EXISTS (SELECT 1 FROM admin_grant held WHERE held.gate_hash=? AND held.account_id=CONVERT(e.object_ref USING ascii) COLLATE ascii_bin)") {
        @Override Object[] values(String gate, Instant now) {
            return new Object[] { gate, sql(now.minus(NEWS)), gate, sql(now.minus(NEWS)), sql(now.minus(NEWS)), gate };
        }
        @Override boolean news() { return true; }
    },
    /**
     * K106 (30 December 2026): what the founder alone changed can be changed by somebody he gave the access to: prices, switches,
     * settings, maps, reserved decisions. He learns of each change he did not make himself, whatever
     * its result (an answer to the month's budget is ACCEPTED, REFUSED or STOPPED); the journal says which and by whom.
     */
    CONTROL_CHANGED(Subject.CONTROLS, AdminFunction.HABILITATIONS, "audit", "Un réglage ou un prix a été changé par quelqu’un d’autre que toi",
            "réglages ou prix changés par quelqu’un d’autre que toi",
            "SELECT CONVERT(CONCAT('c',e.id) USING ascii) COLLATE ascii_bin AS ref,e.occurred_at AS since,"
                    + "CONVERT(e.actor_ref USING ascii) COLLATE ascii_bin AS a FROM audit_event e WHERE e.occurred_at>? "
                    + "AND e.actor_scope IN ('CONTROLS','SETTINGS','MAPS','DIRECTION') AND e.event_type<>'ACCOUNT_DEVICE_SEARCH' "
                    + "AND EXISTS (SELECT 1 FROM admin_grant held WHERE held.gate_hash=? AND held.account_id=CONVERT(e.actor_ref USING ascii) COLLATE ascii_bin)") {
        @Override Object[] values(String gate, Instant now) { return new Object[] { sql(now.minus(NEWS)), gate }; }
        @Override boolean news() { return true; }
    };

    /** A piece of news (an answer, an arrival) waits for nobody: it stays in the list this long. */
    static final Duration NEWS = Duration.ofDays(7);

    /** One switch each, except the two urgent ones, which nobody turns off. */
    enum Subject {
        DANGER("Danger signalé", true), WITHDRAWALS("Retraits d’argent arrêtés", true),
        FILES("Dossiers de chauffeurs", false), PIECES("Pièces, vidéos et voitures à examiner", false),
        REPORTS("Signalements", false), DISPUTES("Litiges de paiement", false),
        ARRIVALS("Clients sans réponse après une course", false), VOYAGES("Voyages bloqués ou à régler", false),
        MAIL("E-mails de la boîte assistance", false), PAYMENTS("Paiements et retraits à régler", false),
        REFUNDS("Remboursements à accorder", false), GAPS("Écarts avec SasPay", false), FEES("Frais de SasPay", false), OFFERS("Offres", false),
        PRIVACY("Données personnelles", false), TEAM("Arrivées dans l’équipe", false), ACCESS("Accès et postes changés par d’autres", false),
        CONTROLS("Réglages et prix changés par d’autres", false), MAPS("Plafond des cartes", false),
        /** K114: everybody of the team; told by {@link TeamChat}, never a line of the bell. */
        MESSAGES("Messages de l’équipe", false);

        final String label;
        /** Arrives day and night, with one short sound (« Urgences jour et nuit », « Son pour les urgences »). */
        final boolean urgent;
        Subject(String label, boolean urgent) { this.label = label; this.urgent = urgent; }
        String code() { return name().toLowerCase(Locale.ROOT); }
        static Subject of(String code) {
            for (Subject subject : values()) if (subject.code().equals(code)) return subject;
            return null;
        }
    }

    /** Somebody of the team: the functions he really holds (sealed), and his sealed post. */
    record Member(String account, Set<AdminFunction> functions, StaffPost post, StaffPost.Level level) {
        boolean founder() { return functions.contains(AdminFunction.HABILITATIONS); }
        @Override public String toString() { return "Member[REDACTED]"; }
    }
    /** One thing that waits; {@code concerned}: the accounts that may not handle it. */
    record Waiting(String ref, List<String> concerned, String extra) {
        @Override public String toString() { return "Waiting[REDACTED]"; }
    }

    final Subject subject;
    final AdminFunction function;
    /** The page of the administration that handles it, under the name the administration gives it. */
    final String section;
    final String one, many, waiting;

    /**
     * SQL, of a line of {@code incident}: the assistance answered, and only a reply came since (31 December 2026). Open again, it
     * is ordinary work: « Urgence » pressed again is written as a contest, and is a danger as the first time.
     */
    static final String ANSWERED = "COALESCE((SELECT m.kind FROM incident_message m WHERE m.gate_hash=incident.gate_hash AND m.incident_id=incident.id "
            + "AND m.kind<>'reply' ORDER BY m.position DESC,m.created_at DESC,m.id LIMIT 1),'report')='decision'";

    StaffNoticeKind(Subject subject, AdminFunction function, String section, String one, String many, String waiting) {
        this.subject = subject;
        this.function = function;
        this.section = section;
        this.one = one;
        this.many = many;
        this.waiting = waiting;
    }

    /** The values of {@link #waiting}, in order. */
    Object[] values(String gate, Instant now) { return new Object[] { gate }; }
    boolean urgent() { return subject.urgent; }
    /** Nobody has to do anything: it is never shown as done. */
    boolean news() { return false; }
    /** Whether the person's functions and post of today open this kind at all; asked again at each reading and each sending. */
    boolean suits(Member member) { return member.functions.contains(function) || member.founder(); }
    /** Whether this person is told about this one. */
    boolean mayHandle(Member member, Waiting waiting) { return suits(member) && !waiting.concerned.contains(member.account); }

    /**
     * Who is told about this one, in this team. What concerns the founder as a driver waits for him alone ({@link FounderShield}):
     * nobody else could open it. The driver is always the first account concerned.
     */
    boolean tells(Member member, Waiting waiting, java.util.Collection<Member> team) {
        if (function == AdminFunction.ADMISSION && !waiting.concerned.isEmpty()
                && team.stream().anyMatch(one -> one.founder() && one.account.equals(waiting.concerned.getFirst()))) return member.founder();
        return mayHandle(member, waiting);
    }

    /** « Marketing : son offre accordée ou refusée », and the founder; never the one who decided. */
    boolean toAuthor(Member member, Waiting waiting) {
        return suits(member) && !waiting.concerned.contains(member.account) && (member.founder() || member.account.equals(waiting.extra));
    }

    /** « Nouveau signalement à traiter », « 3 signalements à traiter ». */
    String title(int count) { return count <= 1 ? one : count + " " + many; }
    /** After its number, when one notification says several kinds: « 2 dossiers, 1 signalement ». */
    String brief(int count) {
        String s = count > 1 ? "s" : "";
        return switch (this) {
            case DANGER -> "danger" + s;
            case RETURN_WAITING -> "retour" + s + " d’objet";
            case WITHDRAWALS_STOPPED -> "arrêt" + s + " des retraits";
            case DRIVER_FILE -> "dossier" + s + " de chauffeur";
            case DRIVER_PIECE -> "pièce" + s + " à examiner";
            case IDENTITY_VIDEO -> "vidéo" + s + " d’identité";
            case VEHICLE_CONDITION -> "voiture" + s + " à vérifier";
            case CAR_PAPER_EXPIRED -> "papier" + s + " de voiture expiré" + s;
            case DRIVER_REMOVAL -> "retrait" + s + " de chauffeur à décider";
            case REPORT -> "signalement" + s;
            case PAYMENT_DISPUTE -> "litige" + s + " de paiement";
            case SILENT_ARRIVAL -> "client" + s + " sans réponse";
            case VOYAGE_BLOCKED -> "voyage" + s + " bloqué" + s;
            case VOYAGE_SEAT -> "place" + s + " à régler";
            case SUPPORT_MAIL -> "e-mail" + s;
            case PAYMENT_CASE -> "paiement" + s + " à régler";
            case REFUND -> "remboursement" + s;
            case PROVIDER_GAP -> "écart" + s + " avec SasPay";
            case PROVIDER_RATES -> "changement" + s + " de frais";
            case OFFER_WAITING -> "offre" + s + " à accorder";
            case MONTHLY_OFFER_WAITING -> "remise" + s + " du mois à accorder";
            case OFFER_ACCEPTED -> "offre" + s + " accordée" + s;
            case OFFER_REFUSED -> "offre" + s + " refusée" + s;
            case PRIVACY_REQUEST -> "demande" + s + " sur des données personnelles";
            case TEAM_JOINED -> "arrivée" + s + " dans l’équipe";
            case ACCESS_CHANGED -> "accès changé" + s;
            case CONTROL_CHANGED -> "réglage" + s + " changé" + s;
            case MAPS_NEAR -> "plafond" + s + " de cartes bientôt atteint" + s;
            case MAPS_SPENT -> "plafond" + s + " de cartes atteint" + s;
        };
    }

    static StaffNoticeKind parse(String value) {
        for (StaffNoticeKind kind : values()) if (kind.name().equals(value)) return kind;
        return null;
    }
    static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
}
