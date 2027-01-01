package com.waka.identity.session;

import com.waka.finance.Ledger;
import com.waka.finance.WithdrawalMinimum;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Deleting an account (simulation of 5 December 2026, blocker B2; founder's decisions of the same day; procedure A05).
 * <ol>
 *   <li>Refused while something is under way (a ride, a voyage just before or after its departure, a payment or a
 *   withdrawal, a dispute of the payment of one of a driver's rides or seats), for a member of the team, while a pocket
 *   is below zero (a debt, settled first), and while a pocket can
 *   still be withdrawn (from {@link WithdrawalMinimum#beforeDeletionXaf}, fee included):
 *   that money is withdrawn first. A smaller balance cannot be withdrawn, so the person may give up that exact amount
 *   in writing; it then stays in the accounts under its own journal, and never more than the amount accepted.</li>
 *   <li>Closed at once: every session ends, a driver goes offline and their position is forgotten, phones stop receiving
 *   notifications, open voyage requests are cancelled. The account can no longer be used by anyone.</li>
 *   <li>Erased after {@link #DELAY}: no way to sign in remains (address, password, Google, number), nor the name,
 *   preferences or devices. Signing in again before that cancels the deletion, as at Uber.</li>
 * </ol>
 * Kept, without the person's name or contact: payments and accounting entries (A04, no executed movement is deleted), the
 * facts of rides and incidents, and the driver file, whose retention after closure is still to be decided (A04). The
 * register {@code account_deletion} lets a restored copy be erased again (A05, step 5).
 */
public final class AccountDeletions {
    public static final Duration DELAY = Duration.ofDays(30);
    /**
     * A voyage keeps an account open from its booking until two days after its departure (boarding, absence and
     * settlement happen around the departure); a payment waiting for the provider, for a day. A paid seat keeps its passenger's
     * account open until it is settled, however long: the assistance may still give him the money back (15 December 2026).
     */
    static final Duration VOYAGE_SETTLING = Duration.ofDays(2), PAYMENT_WAITING = Duration.ofDays(1);
    /** K61 and K114: what the team's notices and messages keep of one person, each line with its account. */
    private static final List<String> STAFF_NOTICES = List.of("staff_notice_recipient", "staff_notice_mute", "staff_push_device", "team_message_reader", "team_message_told");

    public enum Blocker {
        /** A member of the team: the founder removes their functions first. */
        STAFF,
        RIDE_IN_PROGRESS, VOYAGE_AHEAD, PAYMENT_IN_PROGRESS,
        /**
         * The account is the driver of a ride or voyage seat whose payment a party disputes, still under examination by
         * ASSISTANCE (open, or contested after a decision): its outcome may take a refund from his earnings, so he waits
         * for the decision (second review M-2, 6 December 2026). The driver only: a client who deletes during a dispute
         * gives it up. Once decided, a refund taken from him waits as PAYMENT_IN_PROGRESS, and a debt as DEBT_TO_SETTLE.
         */
        PAYMENT_DISPUTE_OPEN,
        /**
         * A pocket is below zero (earnings taken back for a refund after they were withdrawn, for instance): the debt is
         * settled first (a driver's next rides fill it), never erased with the account (review R2, 6 December 2026).
         */
        DEBT_TO_SETTLE,
        /** A pocket can still be withdrawn: {@link WithdrawalMinimum#beforeDeletionXaf} or more, fee included. */
        MONEY_TO_WITHDRAW,
        /** A deletion asked to an agent, while money is left: only the person can give it up. */
        MONEY_LEFT,
        /** Money is left and the person has not given up that exact amount (it changed since it was shown). */
        RENOUNCE_REQUIRED,
        /** A suspended account (DISABLED): an agent looks at why before anything is erased. */
        SUSPENDED
    }

    /** {@code withdrawFirstXaf}: a pocket that holds this much is withdrawn first, not given up. */
    public record Eligibility(long creditXaf, long earningsXaf, Blocker blocker, long withdrawFirstXaf) {
        /** A balance is left that cannot be withdrawn: the person must give it up to go on. */
        public boolean renounceNeeded() { return blocker == null && creditXaf + earningsXaf > 0; }
    }

    public record Closing(UUID deletionId, Instant dueAt) { }

    /**
     * A closure asked by e-mail (K46): {@code closing} when it is done now; {@code alreadyDueAt} when the account was
     * already closing; else {@code blocker} says what comes first, with the balance left; all empty when no such account.
     */
    public record Decision(Blocker blocker, long leftXaf, Closing closing, Instant alreadyDueAt) { }

    /** An account whose erasure waits: its register id and why (a blocker name, or MONEY_ADDED). */
    public record Postponed(UUID deletionId, String reason) { }

    public record Round(int erased, int postponed, int failed, List<Postponed> waiting) {
        public Round { waiting = List.copyOf(waiting); }
    }

    /** Tells the account's address, once the closure is committed. Must never throw. */
    interface Mailer { void closing(byte[] emailCipher, String emailMac, Instant dueAt); }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction;
    private final String gate;
    private final Mailer mailer;

    AccountDeletions(PersistentSessionService sessions, Mailer mailer) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = sessions.jdbcTemplate();
        this.transaction = sessions.transactionTemplate();
        this.gate = sessions.identityGateHash();
        this.mailer = mailer;
    }

    /**
     * K46: the small balance written in the code e-mail of a deletion asked by e-mail, which sending the code back gives
     * up: what is left when no pocket can be withdrawn, else 0. Reads the ledger only, inside a transaction.
     */
    public long renounceOffer(UUID accountId) {
        String account = accountId.toString();
        long credit = Ledger.balance(jdbc, gate, Ledger.account(account)), earnings = Ledger.balance(jdbc, gate, Ledger.earnings(account));
        if (Math.max(credit, earnings) >= WithdrawalMinimum.beforeDeletionXaf(jdbc, gate)) return 0;
        return Math.max(credit, 0) + Math.max(earnings, 0);
    }

    /** Inside a transaction, after the account row is locked. */
    Eligibility eligibility(String account, Instant now) {
        long credit = Ledger.balance(jdbc, gate, Ledger.account(account)), earnings = Ledger.balance(jdbc, gate, Ledger.earnings(account));
        long minimum = WithdrawalMinimum.beforeDeletionXaf(jdbc, gate);
        Blocker blocker = null;
        if (count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL", account) > 0
                || count("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND account_id=?", account) > 0) {
            blocker = Blocker.STAFF;
        } else if (count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
                // Its money still waits for « Es-tu bien arrivé ? » or for the assistance (16 December 2026).
                + "AND (state IN ('awaiting_payment','confirmed','driver_arrived','boarded') OR arrival_held=1)", account, account) > 0
                || count("SELECT COUNT(*) FROM ride_search WHERE gate_hash=? AND client_account_id=? AND state='searching' AND expires_at>?",
                        account, sql(now)) > 0
                // K116: money is kept for the return of something forgotten, on either side.
                || count(com.waka.mobility.incident.LostItemReturns.MONEY_KEPT, account, account) > 0) {
            blocker = Blocker.RIDE_IN_PROGRESS;
        } else if (count("SELECT COUNT(*) FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                + "WHERE r.gate_hash=? AND r.client_account_id=? AND (r.state='confirmed' OR r.state='boarded' AND r.ended_at IS NULL "
                + "OR r.state='awaiting_payment' AND v.departure_at>?)",
                account, sql(now.minus(VOYAGE_SETTLING))) > 0
                || count("SELECT COUNT(*) FROM voyage WHERE gate_hash=? AND driver_account_id=? AND state='published' AND departure_at>?",
                        account, sql(now.minus(VOYAGE_SETTLING))) > 0
                // A driver settles their passengers (boarded or absent): their earnings and the refunds depend on it.
                || count("SELECT COUNT(*) FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                        + "WHERE r.gate_hash=? AND v.driver_account_id=? AND (r.state='confirmed' OR r.state='boarded' AND r.ended_at IS NULL)", account) > 0) {
            blocker = Blocker.VOYAGE_AHEAD;
        } else if (count("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND account_id=? AND (state='review' OR (state='pending' AND created_at>?))",
                        account, sql(now.minus(PAYMENT_WAITING))) > 0
                || count("SELECT COUNT(*) FROM withdrawal WHERE gate_hash=? AND account_id=? AND state IN ('pending','sent')", account) > 0
                // E5: a refund waiting for FINANCE credits the client and, when the driver is at fault, takes from his earnings.
                || count("SELECT COUNT(*) FROM refund_request WHERE gate_hash=? AND state='pending' "
                        + "AND (client_account_id=? OR (driver_account_id=? AND fault='driver'))", account, account) > 0) {
            blocker = Blocker.PAYMENT_IN_PROGRESS;
        } else if (count("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND state IN ('open','contested') AND driver_account_id=? "
                + "AND category='payment'", account) > 0) {
            // Review M-2: the incident states are open, decided and contested (V22, unchanged by V51 and V52); a decision
            // ends the examination, a contest reopens it. Checked again at the erasure, like every blocker.
            blocker = Blocker.PAYMENT_DISPUTE_OPEN;
        } else if (credit < 0 || earnings < 0) {
            // A debt is never netted against the other pocket nor dropped by the erasure.
            blocker = Blocker.DEBT_TO_SETTLE;
        } else if (credit >= minimum || earnings >= minimum) {
            blocker = Blocker.MONEY_TO_WITHDRAW;
        }
        return new Eligibility(Math.max(credit, 0), Math.max(earnings, 0), blocker, minimum);
    }

    /**
     * Inside a transaction, the account row locked and found ACTIVE and eligible. {@code renouncedXaf}: the exact balance
     * the person gave up in writing (0 when none); the erasure never takes more.
     */
    Closing close(String account, Instant now, long renouncedXaf, String origin) {
        if (renouncedXaf < 0) throw new IllegalArgumentException("RENOUNCED");
        Instant at = now.truncatedTo(ChronoUnit.MICROS), due = at.plus(DELAY);
        var contact = jdbc.query("SELECT email_cipher,email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'",
                (rs, n) -> new Object[] { rs.getBytes(1), rs.getString(2) }, gate, account);
        if (contact.isEmpty()) throw new IllegalStateException("ACCOUNT_NOT_ACTIVE");
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=? AND status='ACTIVE'", sql(due), gate, account);
        sessions.endAllSessions(UUID.fromString(account), at);
        // Nobody sees the driver any more, and their last position is forgotten.
        jdbc.update("UPDATE driver_presence SET online=0,position_cipher=NULL,position_at=NULL,updated_at=? WHERE gate_hash=? AND account_id=?",
                sql(at), gate, account);
        jdbc.update("DELETE FROM driver_alert_area WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE FROM push_device WHERE gate_hash=? AND account_id=?", gate, account);
        // Founder, 7 December 2026: the person's town of connection goes with the closing (the anonymous counts by day
        // stay: they lead to nobody).
        jdbc.update("DELETE FROM connection_city WHERE gate_hash=? AND account_id=?", gate, account);
        // Founder, 18 December 2026 (« Oui, le type seulement »): the kinds of device the person opened Ouimoon on.
        jdbc.update("DELETE FROM account_device WHERE gate_hash=? AND account_id=?", gate, account);
        // K116: the returns nobody paid are over, with where the driver was and where the client wanted the object.
        com.waka.mobility.incident.LostItemReturns.closeAccountLocked(jdbc, gate, account, sql(at));
        // K82 (21 December 2026): where the person was when asking for help; the alert itself stays with the assistance.
        jdbc.update("UPDATE emergency_alert a JOIN incident i ON i.gate_hash=a.gate_hash AND i.id=a.incident_id SET a.position_cipher=NULL,a.key_id=NULL,"
                + "a.position_at=NULL,a.position_erased_at=? WHERE a.gate_hash=? AND i.reporter_account_id=? AND a.position_cipher IS NOT NULL", sql(at), gate, account);
        // Founder, 13 December 2026: the intercity routes the person looked for go with the closing too; and since
        // 14 December 2026 (« Oui, corrige-les ») everything the activity notifications kept of the person: the ones
        // received and opened, and today's mark that counts a turn-off once (the counts by kind keep no person).
        for (String table : List.of("voyage_route_interest", "activity_notification_sent", "activity_optout_day", "driver_file_reminder", "car_paper_reminder",
                "contact_number", "filing_city", "driver_order_notice")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=? AND account_id=?", gate, account);
        }
        // K92 (24 December 2026): how the person heard about Ouimoon.
        jdbc.update("DELETE FROM account_welcome WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE FROM sponsor_question WHERE gate_hash=? AND account_id=?", gate, account);
        // K119: the prospecting code of this account counts nobody any more, and its name goes; the people counted stay.
        jdbc.update("UPDATE commercial SET active=0,name_cipher='',updated_at=? WHERE gate_hash=? AND account_id=?", sql(at), gate, account);
        // K88 (founder, 22 December 2026): the agreement to « Mes offres sur mesure » goes, and the month's offer is over.
        jdbc.update("DELETE FROM personal_offer_consent WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("UPDATE monthly_offer SET withdrawn_at=? WHERE gate_hash=? AND account_id=? AND withdrawn_at IS NULL", sql(at), gate, account);
        // K61 (founder, 16 December 2026): what a member of the team was told about the work, and the phones it was told on.
        for (String table : STAFF_NOTICES) jdbc.update("DELETE FROM " + table + " WHERE gate_hash=? AND account_id=?", gate, account);
        // Identity video (founder, 6 December 2026; security review of 7 December, point 3): its content goes at the
        // closing, by the next hourly sweep and unseen until then; a video never examined leaves the examiners' list. The
        // decisions stay. A person who comes back films again if their video had not been accepted.
        jdbc.update("UPDATE identity_video SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND account_id=? AND state='received' "
                + "AND current_marker=1", sql(at), gate, account);
        jdbc.update("UPDATE identity_video SET erase_after=? WHERE gate_hash=? AND account_id=? AND content_erased_at IS NULL", sql(at), gate, account);
        jdbc.update("UPDATE voyage_request SET state='cancelled',updated_at=? WHERE gate_hash=? AND client_account_id=? AND state='open'",
                sql(at), gate, account);
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO account_deletion (gate_hash,id,account_id,origin,state,renounce_accepted,renounced_xaf,requested_at,due_at) "
                + "VALUES (?,?,?,?,'closing',?,?,?,?)", gate, id.toString(), account, origin, renouncedXaf > 0 ? 1 : 0, renouncedXaf, sql(at), sql(due));
        audit(at, "ACCOUNT_CLOSING", "APP".equals(origin) ? account : null, "APP".equals(origin) ? "SELF" : "PRIVACY", account, origin, "CLOSING", id);
        byte[] cipher = (byte[]) contact.getFirst()[0];
        String mac = (String) contact.getFirst()[1];
        if (mailer != null && cipher != null && TransactionSynchronizationManager.isSynchronizationActive()) {
            sessions.afterTurn(() -> mailer.closing(cipher, mac, due));
        }
        return new Closing(id, due);
    }

    /**
     * A deletion asked to the PRIVACY agents and closed « completed » (A06): the same closure, inside the agent's
     * transaction, unless something is under way, money is left (only the person can give it up) or the account is
     * suspended. Null when the
     * account is closed, or was already closed or erased.
     */
    public Blocker closeOnRequest(UUID accountId, Instant now) {
        String account = accountId.toString();
        var status = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
        if (status.isEmpty()) return null;
        if ("DISABLED".equals(status.getFirst())) return Blocker.SUSPENDED;
        if (!"ACTIVE".equals(status.getFirst())) return null;
        Eligibility check = eligibility(account, now);
        if (check.blocker() != null) return check.blocker();
        if (check.creditXaf() + check.earningsXaf() > 0) return Blocker.MONEY_LEFT;
        close(account, now, 0, "PRIVACY");
        return null;
    }

    /**
     * Founder's decision of 5 December 2026 (« Code envoyé au compte »): the person asked by e-mail and proved the address
     * with the code it received. Inside the PRIVACY agent's transaction, the same rules as in the app: what is under way
     * comes first, and a balance left is given up only at the exact amount, written by the person.
     */
    public Decision closeOnEmailRequest(UUID accountId, Instant now, long renounceXaf) {
        String account = accountId.toString();
        // The same order as the erasure: the person's privacy requests, then the account.
        jdbc.query("SELECT id FROM privacy_request WHERE gate_hash=? AND account_id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
        var rows = jdbc.query("SELECT status,deletion_due_at FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2, LocalDateTime.class) }, gate, account);
        if (rows.isEmpty()) return new Decision(null, 0, null, null);
        String status = (String) rows.getFirst()[0];
        if ("CLOSING".equals(status)) return new Decision(null, 0, null, ((LocalDateTime) rows.getFirst()[1]).toInstant(ZoneOffset.UTC));
        if ("DISABLED".equals(status)) return new Decision(Blocker.SUSPENDED, 0, null, null);
        if (!"ACTIVE".equals(status)) return new Decision(null, 0, null, null);
        Eligibility check = eligibility(account, now);
        long left = check.creditXaf() + check.earningsXaf();
        if (check.blocker() != null) return new Decision(check.blocker(), left, null, null);
        if (renounceXaf != left) return new Decision(Blocker.RENOUNCE_REQUIRED, left, null, null);
        return new Decision(null, left, close(account, now, left, "EMAIL"), null);
    }

    /** Inside the sign-in transaction: signing in again during the delay cancels the deletion. */
    static void reopen(JdbcTemplate jdbc, String gate, UUID accountId, Instant now) {
        int changed = jdbc.update("UPDATE identity_account SET status='ACTIVE',deletion_due_at=NULL WHERE gate_hash=? AND id=? AND status='CLOSING'",
                gate, accountId.toString());
        if (changed > 0) {
            Instant at = now.truncatedTo(ChronoUnit.MICROS);
            jdbc.update("UPDATE account_deletion SET state='cancelled',settled_at=? WHERE gate_hash=? AND account_id=? AND state='closing'",
                    sql(at), gate, accountId.toString());
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                    + "VALUES (?,?,?,?,?,?,?,?,?)", sql(at), "ACCOUNT_DELETION_CANCELLED", accountId.toString(), "SELF", "identity_account",
                    accountId.toString(), "SIGNED_IN_AGAIN", "ACTIVE", null);
        }
    }

    /**
     * Erases the accounts whose delay is over, one transaction each. An account where something came up meanwhile, or
     * money that the person did not give up (MONEY_ADDED: more than the amount accepted), is postponed and named in the
     * round, which the operations log shows, so that an agent looks at it. An account that fails is counted and left for
     * the next round; it never stops the others.
     */
    public Round eraseDue(int limit) {
        if (limit < 1 || limit > 500) throw new IllegalArgumentException("LIMIT");
        Instant now = sessions.currentTime().truncatedTo(ChronoUnit.MICROS);
        var due = jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND status='CLOSING' AND deletion_due_at<=? ORDER BY deletion_due_at LIMIT ?",
                (rs, n) -> rs.getString(1), gate, sql(now), limit);
        int erased = 0, failed = 0;
        var waiting = new java.util.ArrayList<Postponed>();
        for (String account : due) {
            try {
                Object done = transaction.execute(tx -> erase(account, now));
                if (Boolean.TRUE.equals(done)) erased++; else if (done instanceof Postponed later) waiting.add(later);
            } catch (RuntimeException failure) {
                failed++;
            }
        }
        return new Round(erased, waiting.size(), failed, waiting);
    }

    /** True erased, a {@link Postponed} when it must wait, null nothing to do (cancelled meanwhile). */
    private Object erase(String account, Instant now) {
        // The requests by e-mail and the privacy requests of the person first, then the account: the order of an agent
        // handling them, so the two never wait for each other (second review of 5 December 2026).
        jdbc.query("SELECT id FROM privacy_email_deletion WHERE gate_hash=? AND account_id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
        jdbc.query("SELECT id FROM privacy_request WHERE gate_hash=? AND account_id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
        var rows = jdbc.query("SELECT status,deletion_due_at,email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2, LocalDateTime.class), rs.getString(3) }, gate, account);
        if (rows.isEmpty() || !"CLOSING".equals(rows.getFirst()[0])
                || ((LocalDateTime) rows.getFirst()[1]).toInstant(ZoneOffset.UTC).isAfter(now)) return null;
        String emailMac = (String) rows.getFirst()[2];
        var deletion = jdbc.query("SELECT id,renounced_xaf FROM account_deletion WHERE gate_hash=? AND account_id=? AND state='closing' FOR UPDATE",
                (rs, n) -> new Object[] { rs.getString(1), rs.getLong(2) }, gate, account);
        if (deletion.isEmpty()) return new Postponed(null, "NO_REGISTER");
        String deletionId = (String) deletion.getFirst()[0];
        long accepted = (Long) deletion.getFirst()[1];
        Eligibility check = eligibility(account, now);
        long left = check.creditXaf() + check.earningsXaf();
        // The last blocker looked at. What the person gave up in writing stays given up when the founder lowers the minimum
        // meanwhile (K104): the promised date holds, and money that came since still waits below.
        boolean givenUp = check.blocker() == Blocker.MONEY_TO_WITHDRAW && left <= accepted;
        if (check.blocker() != null && !givenUp) return new Postponed(UUID.fromString(deletionId), check.blocker().name());
        // A payment still waiting at the operator, however old: its money could reach the account after the erasure. After
        // an hour it is also among the finance cases, where an agent settles it.
        if (count("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND account_id=? AND state='pending'", account) > 0) {
            return new Postponed(UUID.fromString(deletionId), "PAYMENT_PENDING");
        }
        // Money that came after the closure (a late payment, a refund): never given up without the person.
        if (left > accepted) return new Postponed(UUID.fromString(deletionId), "MONEY_ADDED");

        // The small balance given up stays in the accounts, under its own journal.
        Ledger.post(jdbc, gate, "renounced:" + deletionId, now, List.of(
                new Ledger.Line(Ledger.account(account), Ledger.REVENUE, check.creditXaf()),
                new Ledger.Line(Ledger.earnings(account), Ledger.REVENUE, check.earningsXaf())));
        jdbc.update("UPDATE identity_account SET status='DELETED',deleted_at=?,deletion_due_at=NULL,phone_lookup_mac=NULL,phone_verified_at=NULL,"
                + "google_lookup_mac=NULL,google_linked_at=NULL,email_lookup_mac=NULL,email_cipher=NULL,email_key_id=NULL,email_verified_at=NULL,email_changed_at=NULL,"
                + "password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?", sql(now), gate, account);
        // Founder, 6 December 2026: the identity videos still kept are erased by their next hourly sweep; the decision stays.
        jdbc.update("UPDATE identity_video SET erase_after=? WHERE gate_hash=? AND account_id=? AND content_erased_at IS NULL", sql(now), gate, account);
        jdbc.update("DELETE FROM identity_profile_command WHERE gate_hash=? AND account_id=?", gate, account);
        // Road reports (10 December 2026): a vote ties an account to a place and a time; the report itself stays anonymous.
        jdbc.update("DELETE FROM road_report_vote WHERE gate_hash=? AND account_id=?", gate, account);
        // The condition of the driver's car (11 December 2026): declarations and decisions go with the account.
        jdbc.update("DELETE FROM vehicle_condition WHERE gate_hash=? AND account_id=?", gate, account);
        // The pieces he sent after his approval (16 December 2026): what waited, and the decisions about them.
        jdbc.update("DELETE FROM driver_piece_review WHERE gate_hash=? AND account_id=?", gate, account);
        // The voyage seats an examiner set for his car (11 December 2026) go with it too.
        jdbc.update("DELETE FROM voyage_vehicle_seats WHERE gate_hash=? AND account_id=?", gate, account);
        // The nickname a driver called him by (12 December 2026) goes with it.
        jdbc.update("DELETE FROM identity_nickname WHERE gate_hash=? AND account_id=?", gate, account);
        // How the person heard about Ouimoon (K92), already gone at the closing. The commercial's count stays, like the decisions: it leads to no name.
        jdbc.update("DELETE FROM account_welcome WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE FROM sponsor_question WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE FROM identity_profile WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE FROM identity_email_code WHERE gate_hash=? AND account_id=?", gate, account);
        if (emailMac != null) {
            jdbc.update("DELETE FROM identity_email_code WHERE gate_hash=? AND email_mac=?", gate, emailMac);
            jdbc.update("DELETE FROM identity_password_failure WHERE gate_hash=? AND email_mac=?", gate, emailMac);
        }
        jdbc.update("UPDATE identity_session_recovery r JOIN identity_session s ON s.id=r.session_id AND s.gate_hash=r.gate_hash "
                + "SET r.token_cipher=NULL WHERE r.gate_hash=? AND s.account_id=?", gate, account);
        // K88: what the person was offered each month goes too; the discounts themselves stay in the accounts.
        for (String table : List.of("personal_offer_consent", "monthly_offer")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=? AND account_id=?", gate, account);
        }
        // Founder, 13 December 2026: the activity notifications received (the counts by kind lose them) and the routes looked
        // for; 14 December 2026: today's turn-off mark too. Nothing of the notifications is left that leads to the person.
        for (String table : List.of("push_device", "notification_preference", "driver_alert_setting", "driver_alert_area", "driver_presence",
                "connection_city", "account_device", "activity_notification_sent", "voyage_route_interest", "activity_optout_day", "driver_file_reminder", "car_paper_reminder",
                "contact_number", "filing_city", "driver_order_notice")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=? AND account_id=?", gate, account);
        }
        for (String table : STAFF_NOTICES) jdbc.update("DELETE FROM " + table + " WHERE gate_hash=? AND account_id=?", gate, account);
        jdbc.update("DELETE m FROM voyage_request_match m JOIN voyage_request r ON r.gate_hash=m.gate_hash AND r.id=m.request_id "
                + "WHERE m.gate_hash=? AND r.client_account_id=?", gate, account);
        jdbc.update("DELETE FROM voyage_request WHERE gate_hash=? AND client_account_id=?", gate, account);
        // The free text of the person's requests about their data; the request itself stays as proof of handling.
        jdbc.update("UPDATE privacy_request SET details_cipher=NULL WHERE gate_hash=? AND account_id=?", gate, account);
        // A request by e-mail kept the keyed hash of the address: it goes too (the closed privacy request is the proof).
        jdbc.update("DELETE FROM privacy_email_deletion WHERE gate_hash=? AND account_id=?", gate, account);
        if (emailMac != null) jdbc.update("DELETE FROM privacy_email_deletion WHERE gate_hash=? AND email_mac=?", gate, emailMac);
        jdbc.update("UPDATE account_deletion SET state='erased',settled_at=?,renounced_xaf=? WHERE gate_hash=? AND id=?",
                sql(now), left, gate, deletionId);
        audit(now, "ACCOUNT_ERASED", null, "SYSTEM", account, "DELAY_OVER", "ERASED", UUID.fromString(deletionId));
        return true;
    }

    private void audit(Instant at, String event, String actor, String scope, String account, String reason, String outcome, UUID deletionId) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                + "VALUES (?,?,?,?,?,?,?,?,?)", sql(at), event, actor, scope, "identity_account", account, reason, outcome, deletionId.toString());
    }

    private long count(String sql, Object... args) {
        Object[] all = new Object[args.length + 1];
        all[0] = gate;
        System.arraycopy(args, 0, all, 1, args.length);
        Long value = jdbc.queryForObject(sql, Long.class, all);
        return value == null ? 0 : value;
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "AccountDeletions[REDACTED]"; }
}
