package com.waka.mobility.incident;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.finance.Ledger;
import com.waka.finance.PromotionService;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.referrals.ReferralBonuses;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.Normalizer;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeSet;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R12 incidents (A23-A25, A39) on a voyage seat or, since E1 (5 December 2026), on a city ride. Only its client and its
 * driver declare, read and answer; neither sees the other's identity. ASSISTANCE decides with a reason code; a party may
 * contest, which reopens the examination. Texts are encrypted.
 *
 * <p>E5 (founder, 5 December 2026): a problem report is quick (any category but payment), a payment dispute is
 * deliberately harder (finished ride or boarded seat, 48 h, a detailed account, an acknowledgement, 3 per 30 days). The
 * decision « refund_review » names an amount and who is at fault and creates a pending refund request: no money moves
 * then. FINANCE credits the client (from the driver's earnings up to his share when he is at fault, Ouimoon for the rest)
 * or refuses; the agent who credits is never the one who decided nor a party.
 *
 * <p>Second review (6 December 2026): only a payment dispute leads to a refund (REFUND_NOT_ALLOWED otherwise), and a
 * reporter may hold one payment dispute and one problem report on the same reservation. No refund is decided or credited
 * while the client's account, or the account of a driver at fault, is not ACTIVE. A refund decided is bounded by what the
 * client paid, less what went back and what the other incidents of the reservation still ask FINANCE, and never more
 * than the client's payment put in the reservation's hold. SUPERSEDED is a reason only the server writes.
 *
 * <p>Lock order, as payments and account deletion: the accounts (ascending id), then the incident, its refund request
 * and the reservation (for a voyage seat, the voyage first, as the voyage service does).
 */
public final class PersistentIncidentService {
    public static final Set<String> CATEGORIES = Set.of("no_show_dispute", "safety", "behaviour", "payment", "vehicle", "lost_item",
            "delay", "cash_request", "other");
    /**
     * Founder, 12 December 2026 (« Assistance seule »): a report of these categories is read by its reporter and the
     * assistance only; the other party of the reservation never sees it, its messages or its decision.
     */
    public static final Set<String> CONFIDENTIAL = Set.of("cash_request", "safety");
    /**
     * SQL: the incident is the caller's own, or of a category the other party may see, and not something lost or found by the
     * very person the caller reported for a danger on that trip ({@link #hidden}). Binds the caller twice.
     */
    private static final String VISIBLE = " AND (reporter_account_id=? OR category NOT IN ('cash_request','safety') AND NOT (category='lost_item' AND EXISTS ("
            + "SELECT 1 FROM incident d WHERE d.gate_hash=incident.gate_hash AND d.reporter_account_id=? AND d.category='safety' "
            + "AND (d.ride_reservation_id=incident.ride_reservation_id OR d.voyage_reservation_id=incident.voyage_reservation_id))))";
    public static final Set<String> DECISIONS = Set.of("no_action", "refund_review", "driver_warning", "account_review");
    public static final Set<String> RESERVATION_KINDS = Set.of("voyage", "ride");
    /** What was left in the car, in one word of this list (K116): the only thing the driver reads of it, never the words written. */
    public static final Set<String> LOST_OBJECTS = Set.of("phone", "bag", "wallet", "keys", "papers", "clothes", "other");
    public static final Set<String> FAULTS = Set.of("driver", "none");
    public static final Set<String> REFUND_STATES = Set.of("pending", "approved", "rejected");
    public static final int MAX_TEXT = 1000;
    /** Review 7, H1 (6 December 2026): a text's UTF-8 bytes, with its 1 000 code points (TEXT_TOO_LONG beyond either). */
    public static final int MAX_TEXT_BYTES = 2_000;
    /**
     * Review 7, H1: the text of all an incident's messages, every author, in UTF-8 bytes. A text typed past it is refused
     * (MESSAGE_LIMIT_REACHED): a party's report or reply, ASSISTANCE's decision text, FINANCE's reason for a refusal.
     * Never refused: a contest (a party may always contest a decision; each needs one) and the fixed sentences the
     * server writes for FINANCE. ASSISTANCE can still decide without a text, FINANCE refuse without a reason.
     */
    public static final int MAX_INCIDENT_TEXT_BYTES = 32_000;
    /**
     * Review 8 (L-1, 6 December 2026): the 32 000 bytes are shared out, so that one author who fills his part never
     * silences the others: the client's report and replies, the driver's, and the team's (ASSISTANCE's decision texts
     * with FINANCE's refusals) each have their own. Together they make {@link #MAX_INCIDENT_TEXT_BYTES}. A contest and
     * FINANCE's fixed sentences count in none: never refused, they stay bounded by {@link #MAX_DECISIONS}.
     */
    public static final int PARTY_TEXT_BYTES = 12_000, TEAM_TEXT_BYTES = 8_000;
    /**
     * Review 7, H1: ASSISTANCE's decisions in one incident; each contest and each refund request needs one. Founder,
     * 6 December 2026 (review 8, M-1, « 20e décision définitive »): the last of them is final, as any decision the agent
     * marks final: after it, no contest, reply or decision (DECISION_FINAL), so an incident never stays contested with
     * no decision left to answer it.
     */
    public static final int MAX_DECISIONS = 20;
    /** A stored text's cipher: the UTF-8 text between 12 bytes of nonce and 16 of tag (ProfileCrypto, AES-GCM). */
    static final int CIPHER_OVERHEAD = 28;
    /** E5: the account of a payment dispute, in characters, spaces at either end not counted. */
    public static final int MIN_DISPUTE_TEXT = 30;
    public static final long MAX_REFUND_XAF = 999_999_999L;
    /** The reason the server writes on a waiting request replaced by a new decision; never typed by an agent. */
    public static final String SUPERSEDED = "SUPERSEDED";
    /**
     * A voyage seat's payment may be disputed 48 hours after boarding. A city ride's deadline is its own, frozen when it
     * finished ({@code ride_reservation.dispute_until}, see {@link DisputeWindow}): founder, 6 December 2026.
     */
    static final Duration REPORT_WINDOW = Duration.ofDays(30), DISPUTE_WINDOW = DisputeWindow.VOYAGE;
    static final Duration REPORTS_PERIOD = Duration.ofHours(24), DISPUTES_PERIOD = Duration.ofDays(30);
    static final int REPORTS_PER_PERIOD = 10, DISPUTES_PER_PERIOD = 3;
    /** Second review L-5 (6 December 2026): the messages a party writes in one incident, its report included. */
    public static final int MAX_PARTY_MESSAGES = 20;
    private static final Set<String> RIDE_PAID = Set.of("confirmed", "driver_arrived", "boarded", "finished", "client_absent");
    private static final Set<String> RIDE_ENDED = Set.of("finished", "client_absent", "cancelled_by_client", "cancelled_by_driver", "expired");
    private static final Set<String> VOYAGE_PAID = Set.of("confirmed", "boarded", "no_show");
    private static final Set<String> VOYAGE_ENDED = Set.of("boarded", "no_show", "cancelled_by_client", "cancelled_by_driver");

    public record Message(String kind, String authorRole, String decision, String reasonCode, String text, Instant at) {
        @Override public String toString() { return "IncidentMessage[REDACTED]"; }
    }
    /**
     * {@code viewerRole} is client, driver or assistance. {@code existing}: for a party, whether this report found their
     * incident already open (absent for ASSISTANCE). {@code paidXaf} and {@code alreadyRefundedXaf}: for ASSISTANCE only,
     * what the client paid and what was already given back, which bound a refund. {@code decisionDueAt} (founder,
     * 6 December 2026, « Alertes, puis toi »): for a payment dispute, 24 hours after its creation, when it must be decided;
     * null for any other kind. Always written. {@code decisionFinal} (review 8, M-1): true once the incident is closed by
     * a final decision (its state is then decided); absent otherwise, so the answers read before stay the same.
     * {@code unseenByOther}: for ASSISTANCE only, true when the other party neither reads this report nor hears of it, because
     * they reported a danger on that trip; absent otherwise.
     */
    public record IncidentView(UUID incidentId, UUID reservationId, String category, String state, long version,
            String viewerRole, Instant createdAt, List<Message> messages, boolean idempotentReplay, String reservationKind,
            @JsonInclude(JsonInclude.Include.ALWAYS) Instant decisionDueAt,
            @JsonInclude(JsonInclude.Include.NON_NULL) Boolean existing,
            @JsonInclude(JsonInclude.Include.NON_NULL) Long paidXaf,
            @JsonInclude(JsonInclude.Include.NON_NULL) Long alreadyRefundedXaf,
            @JsonInclude(JsonInclude.Include.NON_NULL) Boolean decisionFinal,
            @JsonInclude(JsonInclude.Include.NON_NULL) Boolean unseenByOther) {
        @Override public String toString() { return "IncidentView[REDACTED]"; }
    }
    /**
     * A refund request as FINANCE sees it: amounts, codes and references, never a name or a phone number.
     * {@code driverShareXaf} is what may still be taken from the driver's earnings for this reservation.
     * {@code settledReasonCode}: null except on a rejected request, why it was refused (FINANCE's code, or SUPERSEDED when
     * a new decision replaced it). {@code decisionDueAt}: when its payment dispute must be decided, 24 hours after the
     * dispute's creation (a refund always answers a payment dispute); always written.
     */
    public record RefundItem(UUID refundId, UUID incidentId, String reservationKind, UUID reservationId, long amountXaf, String fault,
            String state, Instant decidedAt, String decidedReasonCode, long paidXaf, long alreadyRefundedXaf, long driverShareXaf,
            long version, String settledReasonCode, @JsonInclude(JsonInclude.Include.ALWAYS) Instant decisionDueAt) { }
    /** The answer to a credit or a refusal: what was taken from the driver and from Ouimoon (0 for a refusal). */
    public record RefundOutcome(UUID refundId, String state, long amountXaf, long driverTakenXaf, long revenueTakenXaf, long version,
            boolean idempotentReplay) { }

    private record Out<T>(T value, IncidentException.Code refusal, long retryAfter) {
        Out(T value, IncidentException.Code refusal) { this(value, refusal, 0); }
    }
    private record Row(String id, String kind, String reservation, String reporter, String client, String driver, String category,
            String state, long version, Instant createdAt, boolean decisionFinal) { }
    /**
     * {@code disputeUntil}: a finished city ride's own deadline for a payment dispute (null for a seat). {@code waiting}: its
     * money is still held, the client having been asked whether they arrived (founder, 16 December 2026).
     */
    private record Reservation(String kind, String id, String client, String driver, String state, Instant endedAt, Instant boardedAt,
            long priceXaf, Long refundXaf, long driverXaf, Instant disputeUntil, boolean waiting) {
        /** Paid by the client (a cancellation before payment ends with no refund at all). */
        boolean paid() {
            return ("ride".equals(kind) ? RIDE_PAID : VOYAGE_PAID).contains(state) || (state.startsWith("cancelled") && refundXaf != null);
        }
        /** Over for good: nothing can change what was paid, refunded or earned on it any more. */
        boolean ended() { return ("ride".equals(kind) ? RIDE_ENDED : VOYAGE_ENDED).contains(state); }
        long paidXaf() { return paid() ? priceXaf : 0; }
        /** The driver's earnings from it: a ride once finished, a seat as settled (90 % at boarding). */
        long driverShareXaf() { return "ride".equals(kind) ? ("finished".equals(state) ? driverXaf : 0) : driverXaf; }
    }
    private record Amounts(long paidXaf, long refundedXaf, long driverShareLeftXaf) {
        long refundableXaf() { return Math.max(0, paidXaf - refundedXaf); }
    }
    private record Refund(String id, String incident, String kind, String reservation, String client, String driver, long amount,
            String fault, String state, long version, String decidedBy) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto crypto;
    private final Clock clock;
    private final String gate;

    public PersistentIncidentService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            ProfileCrypto crypto, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(Objects.requireNonNull(clock))) {
            throw new IllegalArgumentException("INCIDENT_DEPENDENCIES_MISMATCH");
        }
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("INCIDENT_SESSION_KEY_REUSE");
        this.clock = clock;
        gate = sessions.identityGateHash();
    }

    /** A voyage seat, as before E1. */
    public IncidentView report(char[] token, String client, UUID key, UUID reservationId, String category, String text) {
        return report(token, client, key, "voyage", reservationId, category, text, null);
    }

    /**
     * A23: one incident per reservation, reporter and class (a payment dispute, a danger, something lost, or a problem of
     * any other category: V52, V128); a new report of that class with another key finds the existing one
     * ({@code existing}). {@code acknowledged}: required (true) for a payment dispute, ignored otherwise. A payment dispute
     * is refused once a payment dispute of the reservation is closed by a final decision (PAYMENT_DECISION_FINAL, founder,
     * 6 December 2026), whoever asks; the reporter's own dispute is still found.
     */
    public IncidentView report(char[] token, String client, UUID key, String reservationKind, UUID reservationId, String category,
            String text, Boolean acknowledged) {
        return report(token, client, key, reservationKind, reservationId, category, text, acknowledged, null);
    }

    /** {@code object}: one of {@link #LOST_OBJECTS}, with a « lost_item » report only; null from an older app. */
    public IncidentView report(char[] token, String client, UUID key, String reservationKind, UUID reservationId, String category,
            String text, Boolean acknowledged, String object) {
        String body = text(text);
        var lost = new java.util.concurrent.atomic.AtomicReference<Runnable>();
        if (key == null || reservationId == null || !RESERVATION_KINDS.contains(reservationKind) || !CATEGORIES.contains(category)
                || object != null && !("lost_item".equals(category) && LOST_OBJECTS.contains(object))) {
            throw invalid();
        }
        IncidentView reported = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            // The reporter's account row serializes their reports: the limits below are counted under it.
            lockAccount(actor);
            String request = crypto.requestMac(actor, "incident-report-v1", key.toString());
            String payload = reportPayload(actor, reservationKind, reservationId, category, body, acknowledged, object);
            var previous = jdbc.query("SELECT id,payload_mac FROM incident WHERE gate_hash=? AND request_mac=?",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!same(previous.getFirst()[1], payload)) return new Out<IncidentView>(null, IncidentException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Out<>(partyView(row(previous.getFirst()[0]), actor, true, false), null);
            }
            Reservation reservation = reservation(reservationKind, reservationId.toString(), true);
            if (reservation == null || !(actor.equals(reservation.client) || actor.equals(reservation.driver))) {
                return new Out<IncidentView>(null, IncidentException.Code.NOT_FOUND);
            }
            // Review R1 (6 December 2026): a payment dispute and a problem report of the same person may coexist (V52).
            var existing = jdbc.query("SELECT id FROM incident WHERE gate_hash=? AND " + column(reservationKind) + "=? AND reporter_account_id=? "
                    + "AND report_class=?", (rs, n) -> rs.getString(1), gate, reservationId.toString(), actor, reportClass(category));
            if (!existing.isEmpty()) return new Out<>(partyView(row(existing.getFirst()), actor, true, true), null);
            // Founder, 6 December 2026 (« Plus d'argent, le reste oui »): once a payment dispute of this reservation is
            // closed by a final decision, nobody disputes its payment again; every other report stays possible.
            if ("payment".equals(category) && paymentFinal(reservationKind, reservation.id, null)) {
                return new Out<IncidentView>(null, IncidentException.Code.PAYMENT_DECISION_FINAL);
            }
            // Review 7, L2: the time is read again once the ride's row is held. A report that waited for the referral
            // payout (which holds that row while it pays) finds the deadline over, instead of being admitted after it.
            Instant read = clock.instant();
            Instant now = micros(read.isAfter(session.serverTime()) ? read : session.serverTime());
            Out<IncidentView> refused = admissible(reservation, actor, category, body, acknowledged, now);
            if (refused != null) return refused;
            String id = UUID.randomUUID().toString();
            String role = actor.equals(reservation.client) ? "client" : "driver";
            jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,ride_reservation_id,reporter_account_id,reporter_role,"
                    + "client_account_id,driver_account_id,category,lost_object,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?,'open',1,1,?,?,?,?)",
                    gate, id, reservationKind, "voyage".equals(reservationKind) ? reservation.id : null, "ride".equals(reservationKind) ? reservation.id : null,
                    actor, role, reservation.client, reservation.driver, category, object, request, payload, sql(now), sql(now));
            addMessage(id, actor, role, "report", null, null, body, request, payload, null, now);
            boolean toDriver = "client".equals(role);
            String other = toDriver ? reservation.driver : reservation.client;
            if ("lost_item".equals(category) && !toldDanger(reservationKind, reservation.id, other)) lost.set(() -> answers.lostItem(UUID.fromString(other), toDriver));
            // K116: something left in the car of a finished city ride may come back at once; a danger between the two ends it.
            if ("lost_item".equals(category) && toDriver && "ride".equals(reservationKind) && "finished".equals(reservation.state)) {
                returns.declaredLocked(id, reservationKind, reservation.id, reservation.client, reservation.driver, now);
            }
            if ("safety".equals(category)) returns.dangerLocked(reservation.client, reservation.driver, now);
            return new Out<>(partyView(row(id), actor, false, false), null);
        }));
        // Founder, 31 December 2026: the two no longer reach each other, so the report itself reaches the other one, at once.
        if (lost.get() != null) tell(lost.get());
        return reported;
    }

    /**
     * K86 (founder, 22 December 2026: « que tout ce qui est sur l'application ait de vrais rôles »): the app promises that the
     * assistance answers; who tells the person that it did, once the decision is kept. Never for the same request sent again.
     */
    public interface AnswerAlerts {
        /** The author of the report has an answer to read. */
        default void reportAnswered(UUID reporter) { }
        /** The other party of the ride or voyage, only when the report is one they may read. */
        default void reportDecided(UUID otherParty) { }
        /** Something was left in the car, or found there: the other party, at once. Never what it is. */
        default void lostItem(UUID otherParty, boolean toDriver) { }
        default void refundGranted(UUID client, long refundXaf) { }
        default void refundRefused(UUID client) { }
        /** What was taken back from the driver at fault. */
        default void shareTakenBack(UUID driver, long takenXaf) { }
    }
    private volatile AnswerAlerts answers = new AnswerAlerts() { };
    public void useAnswerAlerts(AnswerAlerts alerts) { answers = Objects.requireNonNull(alerts); }

    /** The paid return of something forgotten (K116, {@link LostItemReturns}), inside the transaction that keeps the report. */
    interface Returns {
        /** The client left something in the car of this trip: its driver is asked whether he found it. */
        default void declaredLocked(String incident, String kind, String reservation, String client, String driver, Instant now) { }
        /** One of the two reported a danger: nobody comes back to the other, for this trip or another one. */
        default void dangerLocked(String client, String driver, Instant now) { }
    }
    private volatile Returns returns = new Returns() { };
    void useReturns(Returns returns) { this.returns = Objects.requireNonNull(returns); }

    /** Shares out, inside the caller's transaction, the money of a ride that waited for its client's answer. */
    @FunctionalInterface public interface HeldRides { void settleHeldLocked(String rideId, Instant now); }
    private volatile HeldRides heldRides;
    public void useHeldRides(HeldRides rides) { this.heldRides = rides; }

    /**
     * Founder, 16 December 2026 (« Demander au client »): the client of a ride answered « non » to « Es-tu bien arrivé ? ».
     * Written as their payment dispute, with the distance the server measured, inside the ride service's transaction, the
     * client's account and the ride's row locked. The server asked: no text to type, no acknowledgement, and neither the
     * ten reports a day nor the three disputes a month refuse it ({@link #wait}). Called once per ride, when the client has
     * no payment dispute on it yet. Not {@code answered} (31 December 2026): nobody replied in time and the
     * client's phone was elsewhere, {@code clientMetres} from the arrival; the assistance gets the same dispute, and the
     * driver reads it without that distance ({@link #HER_PHONE}). Its first sentence is how the administration and the app know
     * that the client wrote nothing (models.dart, incident_forms.dart): change them together. Null, and
     * nothing written, once a final decision has closed the payment of this ride.
     */
    public UUID notArrivedLocked(String rideId, String client, String driver, Integer metres, Integer clientMetres, boolean answered, Instant now) {
        if (paymentFinal("ride", rideId, null)) return null;
        String id = UUID.randomUUID().toString(), request = arrivalNo(client, rideId);
        String body = (answered ? "À la question « Es-tu bien arrivé ? », le client a répondu non. "
                : "Le client n’a pas répondu à la question « Es-tu bien arrivé ? ». " + HER_PHONE
                + com.waka.notifications.DriverAlerts.far(Objects.requireNonNull(clientMetres)) + THERE) + (metres == null
                ? "La position du chauffeur n’était pas connue quand il a terminé la course."
                : "Le chauffeur a terminé la course à " + com.waka.notifications.DriverAlerts.far(metres) + " de l’arrivée.")
                + " L’argent de la course reste bloqué jusqu’à la décision de l’assistance.";
        String payload = reportPayload(client, "ride", UUID.fromString(rideId), "payment", body, true, null);
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,"
                + "client_account_id,driver_account_id,category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                + "VALUES (?,?,'ride',?,?,'client',?,?,'payment','open',1,1,?,?,?,?)",
                gate, id, rideId, client, client, driver, request, payload, sql(now), sql(now));
        addMessage(id, client, "client", "report", null, null, body, request, payload, null, now);
        return UUID.fromString(id);
    }

    /** Around the distance of the client's phone in the sentence above: for the client themself and the assistance only. */
    private static final String HER_PHONE = "Son téléphone était à ", THERE = " de l’arrivée. ";
    private static String withoutHerPhone(String sentence) {
        int from = sentence.indexOf(HER_PHONE), to = from < 0 ? -1 : sentence.indexOf(THERE, from);
        return to < 0 ? sentence : sentence.substring(0, from) + sentence.substring(to + THERE.length());
    }

    private String arrivalNo(String client, String rideId) { return crypto.requestMac(client, "arrival-no-v1", rideId); }

    /**
     * K82 (21 December 2026): an emergency alert ({@link EmergencyAlerts}), written inside its transaction, the account of
     * the person who asks for help locked. A danger report with a fixed sentence: neither the ten reports a day nor the
     * window of the reports refuse it ({@link EmergencyAlerts} has its own), and the other party never learns of it.
     */
    String alertLocked(String kind, String reservation, String actor, String role, String client, String driver, String body, String request,
            String payload, Instant now) {
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,ride_reservation_id,reporter_account_id,reporter_role,"
                + "client_account_id,driver_account_id,category,emergency,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                + "VALUES (?,?,?,?,?,?,?,?,?,'safety',1,'open',1,1,?,?,?,?)", gate, id, kind, "voyage".equals(kind) ? reservation : null,
                "ride".equals(kind) ? reservation : null, actor, role, client, driver, request, payload, sql(now), sql(now));
        addMessage(id, actor, role, "report", null, null, body, request, payload, null, now);
        returns.dangerLocked(client, driver, now);
        return id;
    }

    /**
     * An alert the assistance has answered once, {@code i} being the incident: it no longer holds the money of the trip, even
     * open again. One touch of « Urgence », by mistake or on purpose, must not keep the driver's share for ever; a real
     * complaint is an ordinary report, which stays possible beside it and holds the money as before.
     */
    public static final String ANSWERED_EMERGENCY = "(i.emergency=1 AND EXISTS (SELECT 1 FROM incident_message m "
            + "WHERE m.gate_hash=i.gate_hash AND m.incident_id=i.id AND m.kind='decision'))";

    /**
     * The same person asks for help again. Still waiting for its answer: the version moves, so an agent about to decide reads it
     * again. Already answered, even for good, or open again by a mere reply since: a new danger is not closed by an old answer,
     * the alert is open and rings again. False, and nothing written, once {@link #MAX_DECISIONS} answers were given.
     */
    boolean alertAgainLocked(UUID incidentId, String actor, String body, Instant now) {
        Row incident = lockedRow(incidentId);
        String last = jdbc.queryForObject("SELECT kind FROM incident_message WHERE gate_hash=? AND incident_id=? AND kind<>'reply' "
                + "ORDER BY position DESC,created_at DESC,id LIMIT 1", String.class, gate, incident.id);
        if ("open".equals(incident.state) && !"decision".equals(last)) {
            jdbc.update("UPDATE incident SET version=version+1,updated_at=? WHERE gate_hash=? AND id=?", sql(now), gate, incident.id);
            return true;
        }
        Integer decisions = jdbc.queryForObject("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id=? AND kind='decision'",
                Integer.class, gate, incident.id);
        if (decisions != null && decisions >= MAX_DECISIONS) return false;
        String again = crypto.requestMac(actor, "emergency-again-v1", incident.id + "|" + decisions);
        addMessage(incident.id, actor, actor.equals(incident.client) ? "client" : "driver", "contest", null, null, body, again, again, null, now);
        jdbc.update("UPDATE incident SET state='open',decision_final=0,version=version+1,updated_at=? WHERE gate_hash=? AND id=?", sql(now), gate, incident.id);
        // The team was told of the first one: its line ends here, so that the next round rings again even within the same minute.
        endNotice("DANGER", incident.id, now);
        return true;
    }
    /** What the team was told of this incident is over: what follows is told anew at the next round. */
    private void endNotice(String kind, String incident, Instant now) {
        jdbc.update("UPDATE staff_notice SET open_marker=NULL,ended_at=GREATEST(created_at,?) WHERE gate_hash=? AND kind=? AND subject_ref=? AND open_marker=1",
                sql(now), gate, kind, incident);
    }

    /** The caller's incidents as client or driver, newest first. */
    public List<IncidentView> mine(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            return new Out<>(jdbc.query("SELECT id FROM incident WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?)" + VISIBLE
                    + " ORDER BY updated_at DESC,id LIMIT 50", (rs, n) -> rs.getString(1), gate, actor, actor, actor, actor).stream().map(id -> partyView(row(id), actor, false, false)).toList(), null);
        }));
    }

    /**
     * A25: kind reply or contest; contest only after a decision, and it reopens the examination. A party writes at most
     * {@value #MAX_PARTY_MESSAGES} messages in an incident, its report included (MESSAGE_LIMIT_REACHED); a repeated
     * request still finds its message. A contest is never refused by that limit (coordinator, 6 December 2026): it needs
     * a decision each time, so it is already bounded, and a party must always be able to contest a decision that is not
     * final. Review 8, M-1: once an incident is closed by a final decision, a reply or a contest is refused
     * (DECISION_FINAL); the party may write to the support by e-mail.
     *
     * <p>Founder, 31 December 2026: the assistance is the only way left between the two, so a reply written after its answer
     * brings the incident back to it (open), and a reply that follows somebody else's words tells the team again. A payment
     * dispute stays as it is: its state holds money, and only a contest asks for another decision.
     */
    public IncidentView message(char[] token, String client, UUID key, UUID incidentId, String kind, String text) {
        String body = text(text);
        if (key == null || incidentId == null || !("reply".equals(kind) || "contest".equals(kind))) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "incident-message-v1", key.toString());
            String payload = crypto.requestMac(actor, "incident-message-payload-v1", incidentId + "|" + kind + "|" + body);
            var previous = jdbc.query("SELECT incident_id,payload_mac FROM incident_message WHERE gate_hash=? AND request_mac=?",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!same(previous.getFirst()[1], payload)) return new Out<IncidentView>(null, IncidentException.Code.IDEMPOTENCY_KEY_REUSED);
                Row replayed = row(previous.getFirst()[0]);
                if (hidden(replayed, actor)) return new Out<IncidentView>(null, IncidentException.Code.NOT_FOUND);
                return new Out<>(partyView(replayed, actor, true, false), null);
            }
            Row incident = lockedRow(incidentId);
            if (incident == null || !(actor.equals(incident.client) || actor.equals(incident.driver)) || hidden(incident, actor)) {
                return new Out<IncidentView>(null, IncidentException.Code.NOT_FOUND);
            }
            if (incident.decisionFinal) return new Out<IncidentView>(null, IncidentException.Code.DECISION_FINAL);
            if ("contest".equals(kind) && !"decided".equals(incident.state)) return new Out<IncidentView>(null, IncidentException.Code.NOT_DECIDED);
            // Review L-5: counted under the incident's lock; ASSISTANCE and FINANCE write without limit.
            Integer written = jdbc.queryForObject("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id=? AND author_account_id=? "
                    + "AND author_role IN ('client','driver')", Integer.class, gate, incident.id, actor);
            if (!"contest".equals(kind) && written != null && written >= MAX_PARTY_MESSAGES) return new Out<IncidentView>(null, IncidentException.Code.MESSAGE_LIMIT_REACHED);
            String role = actor.equals(incident.client) ? "client" : "driver";
            // Review 7, H1 and review 8, L-1: a reply within its author's share of the text; a contest is never refused.
            if (!"contest".equals(kind) && overBudget(incident.id, role, body)) return new Out<IncidentView>(null, IncidentException.Code.MESSAGE_LIMIT_REACHED);
            Instant now = micros(session.serverTime());
            boolean payment = "payment".equals(incident.category);
            if (!payment && !actor.equals(jdbc.queryForObject("SELECT author_account_id FROM incident_message WHERE gate_hash=? AND incident_id=? "
                    + "ORDER BY position DESC,created_at DESC,id LIMIT 1", String.class, gate, incident.id))) endNotice("REPORT", incident.id, now);
            addMessage(incident.id, actor, role, kind, null, null, body, request, payload, null, now);
            jdbc.update("UPDATE incident SET state=?,version=version+1,updated_at=? WHERE gate_hash=? AND id=?",
                    "contest".equals(kind) ? "contested" : payment ? incident.state : "contested".equals(incident.state) ? "contested" : "open", sql(now), gate, incident.id);
            return new Out<>(partyView(row(incident.id), actor, false, false), null);
        }));
    }

    // ---- ASSISTANCE (A39) ----

    /**
     * Open and contested incidents first, oldest first; never those where the agent is a party. K82: an emergency alert
     * nobody answered yet comes before everything else, so that the hundred lines given can never leave it out.
     */
    public List<IncidentView> queue(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            return new Out<>(jdbc.query("SELECT id FROM incident WHERE gate_hash=? AND client_account_id<>? AND driver_account_id<>? "
                    + "ORDER BY emergency=1 AND state='open' DESC,state='decided',updated_at,id LIMIT 100", (rs, n) -> rs.getString(1), gate, agent, agent)
                    .stream().map(id -> adminView(row(id), false)).toList(), null);
        }, code -> new Out<List<IncidentView>>(null, refused(code))));
    }

    /** A39 without a refund, as before E5. */
    public IncidentView decide(char[] token, String client, char[] adminToken, UUID key, UUID incidentId, long expectedVersion,
            String decision, String reasonCode, String text) {
        return decide(token, client, adminToken, key, incidentId, expectedVersion, decision, reasonCode, text, null, null, false);
    }

    /** A39 with a refund, as before review 8: never marked final (the twentieth decision still is). */
    public IncidentView decide(char[] token, String client, char[] adminToken, UUID key, UUID incidentId, long expectedVersion,
            String decision, String reasonCode, String text, Long refundXaf, String fault) {
        return decide(token, client, adminToken, key, incidentId, expectedVersion, decision, reasonCode, text, refundXaf, fault, false);
    }

    /**
     * A39: a reasoned decision on the version read; the text is optional and read by both parties. « refund_review »
     * (and only it, and only on a payment dispute) names {@code refundXaf}, at most what the client paid less what was
     * already given back and what the other incidents of the reservation still ask, and {@code fault} (driver or none);
     * it creates a pending refund request, no money moves. Any new decision replaces a request of this incident still
     * waiting for FINANCE. {@code reasonCode} is never SUPERSEDED (the server's own).
     *
     * <p>{@code definitive} (founder, 6 December 2026, review 8, M-1): the agent closes the incident with this decision,
     * at any decision, under the same rights as any other (ASSISTANCE, never on an incident where they are a party).
     * The {@value #MAX_DECISIONS}th decision is final whatever is asked. A final decision is written to the audit journal
     * (INCIDENT_CLOSED_FINAL, BY_AGENT or MAX_DECISIONS); after it, a contest, a reply or a decision is refused
     * (DECISION_FINAL). FINANCE still settles the refund request a final decision created. Founder, 6 December 2026
     * (« Plus d'argent, le reste oui »): a final decision on a payment dispute closes the other payment disputes of the
     * reservation already decided, and the next decision of one still open is final (PAYMENT_FINAL in the journal) and
     * is never « refund_review » (PAYMENT_DECISION_FINAL, nothing is written).
     */
    public IncidentView decide(char[] token, String client, char[] adminToken, UUID key, UUID incidentId, long expectedVersion,
            String decision, String reasonCode, String text, Long refundXaf, String fault, boolean definitive) {
        String body = text == null ? null : text(text);
        boolean refund = "refund_review".equals(decision);
        if (key == null || incidentId == null || expectedVersion < 1 || !DECISIONS.contains(decision) || !reason(reasonCode)
                || refund != (refundXaf != null) || refund != (fault != null)
                || (refund && (refundXaf < 1 || refundXaf > MAX_REFUND_XAF || !FAULTS.contains(fault)))) {
            throw invalid();
        }
        if (SUPERSEDED.equals(reasonCode)) throw new IncidentException(IncidentException.Code.REASON_RESERVED);
        var kept = new java.util.concurrent.atomic.AtomicReference<Row>();
        var alone = new java.util.concurrent.atomic.AtomicBoolean();
        IncidentView view = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            String request = crypto.requestMac(agent, "incident-decision-v1", key.toString());
            String fields = incidentId + "|" + expectedVersion + "|" + decision + "|" + reasonCode + "|" + (body == null ? "" : body);
            String asked = refund ? crypto.requestMac(agent, "incident-decision-payload-v2", refundXaf + "|" + fault + "|" + fields)
                    : crypto.requestMac(agent, "incident-decision-payload-v1", fields);
            // Review 8, M-1: a decision marked final has its own fingerprint (the same key sent without the mark, or with
            // it, is another request); a decision without the mark keeps the one it always had.
            String payload = definitive ? crypto.requestMac(agent, "incident-decision-final-v1", asked) : asked;
            var previous = jdbc.query("SELECT incident_id,payload_mac FROM incident_message WHERE gate_hash=? AND request_mac=?",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!same(previous.getFirst()[1], payload)) return new Out<IncidentView>(null, IncidentException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Out<>(adminView(row(previous.getFirst()[0]), true), null);
            }
            // A refund: the client's account, and the driver's when he is at fault, before the incident (as FINANCE locks them).
            Map<String, String> statuses = Map.of();
            if (refund) {
                var parties = jdbc.query("SELECT client_account_id,driver_account_id FROM incident WHERE gate_hash=? AND id=?",
                        (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, incidentId.toString());
                if (!parties.isEmpty()) {
                    statuses = lockAccounts("driver".equals(fault) ? List.of(parties.getFirst()[0], parties.getFirst()[1]) : List.of(parties.getFirst()[0]));
                }
            }
            Row incident = lockedRow(incidentId);
            if (incident == null) return new Out<IncidentView>(null, IncidentException.Code.NOT_FOUND);
            if (agent.equals(incident.client) || agent.equals(incident.driver)) return new Out<IncidentView>(null, IncidentException.Code.CONFLICT_OF_INTEREST);
            // A closed incident says so before any version check: reading it again would not change the answer.
            if (incident.decisionFinal) return new Out<IncidentView>(null, IncidentException.Code.DECISION_FINAL);
            if (incident.version != expectedVersion) return new Out<IncidentView>(null, IncidentException.Code.VERSION_CONFLICT);
            // Review 7, H1: at most MAX_DECISIONS decisions, the last one final (review 8, M-1), and a decision text within
            // the team's share of the incident's text.
            Integer counted = jdbc.queryForObject("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id=? AND kind='decision'",
                    Integer.class, gate, incident.id);
            int decisions = counted == null ? 0 : counted;
            if (decisions >= MAX_DECISIONS) return new Out<IncidentView>(null, IncidentException.Code.DECISION_FINAL);
            if (overBudget(incident.id, "assistance", body)) return new Out<IncidentView>(null, IncidentException.Code.MESSAGE_LIMIT_REACHED);
            // Founder, 6 December 2026 (« Plus d'argent, le reste oui »): once the payment of this reservation has a final
            // decision, the decision of another payment dispute on it is its last one, and it gives no money back.
            boolean paymentClosed = "payment".equals(incident.category) && paymentFinal(incident.kind, incident.reservation, incident.id);
            boolean closes = definitive || decisions + 1 >= MAX_DECISIONS || paymentClosed;
            if (refund) {
                // Review R1 (6 December 2026): a refund answers a payment dispute, never a problem report.
                if (!"payment".equals(incident.category)) return new Out<IncidentView>(null, IncidentException.Code.REFUND_NOT_ALLOWED);
                if (paymentClosed) return new Out<IncidentView>(null, IncidentException.Code.PAYMENT_DECISION_FINAL);
                // Review R2: never to a closed or suspended account, never from a driver who is no longer active.
                IncidentException.Code inactive = inactive(statuses, incident.client, "driver".equals(fault) ? incident.driver : null);
                if (inactive != null) return new Out<IncidentView>(null, inactive);
                // This incident's waiting request (replaced below), then the reservation, in FINANCE's order.
                jdbc.queryForList("SELECT id FROM refund_request WHERE gate_hash=? AND incident_id=? AND state='pending' FOR UPDATE",
                        String.class, gate, incident.id);
                // An ended reservation cannot be refunded again by a later cancellation: the bound below stays true.
                Reservation reservation = reservation(incident.kind, incident.reservation, true);
                // A finished ride whose money waits for this very decision may be refunded: FINANCE shares it out first.
                if (!reservation.waiting && !over(reservation)) return new Out<IncidentView>(null, IncidentException.Code.RESERVATION_NOT_ENDED);
                // Review R3: what the other incidents of this reservation still ask FINANCE is not available either.
                if (refundXaf > amounts(reservation).refundableXaf() - waitingXaf(reservation, incident.id)) {
                    return new Out<IncidentView>(null, IncidentException.Code.REFUND_TOO_HIGH);
                }
            }
            Instant now = micros(session.serverTime());
            String adminSession = context.adminSessionId().toString();
            supersede(incident.id, agent, adminSession, now);
            String message = addMessage(incident.id, agent, "assistance", "decision", decision, reasonCode, body, request, payload, null, now);
            if (refund) {
                String refundId = UUID.randomUUID().toString();
                jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,voyage_reservation_id,ride_reservation_id,"
                        + "client_account_id,driver_account_id,amount_xaf,fault,state,pending_marker,version,decision_message_id,decided_by,"
                        + "decided_reason_code,decided_at) VALUES (?,?,?,?,?,?,?,?,?,?,'pending',1,1,?,?,?,?)",
                        gate, refundId, incident.id, incident.kind, "voyage".equals(incident.kind) ? incident.reservation : null,
                        "ride".equals(incident.kind) ? incident.reservation : null, incident.client, incident.driver, refundXaf, fault,
                        message, agent, reasonCode, sql(now));
                com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.REFUND, refundId);
                audit(now, "REFUND_REQUESTED", agent, "ASSISTANCE", refundId, reasonCode, "FAULT_" + fault.toUpperCase(), adminSession);
            }
            jdbc.update("UPDATE incident SET state='decided',decision_final=?,version=version+1,updated_at=? WHERE gate_hash=? AND id=?",
                    closes ? 1 : 0, sql(now), gate, incident.id);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), "INCIDENT_DECIDED", agent, "ASSISTANCE", "incident", incident.id, reasonCode, decision.toUpperCase(), adminSession);
            if (closes) {
                // Review 8, M-1: who closed it, why, and whether the agent chose it, the twentieth decision did, or the
                // payment of the reservation was already closed.
                closedFinal(now, agent, incident.id, reasonCode,
                        definitive ? "BY_AGENT" : decisions + 1 >= MAX_DECISIONS ? "MAX_DECISIONS" : "PAYMENT_FINAL", adminSession);
                if ("payment".equals(incident.category)) closeOtherPayments(incident, agent, reasonCode, adminSession, now);
            }
            kept.set(incident);
            alone.set(hidden(incident, other(incident)));
            return new Out<>(adminView(row(incident.id), false), null);
        }, code -> new Out<IncidentView>(null, refused(code))));
        // K86: outside the transaction, and never for the same decision sent again.
        Row decided = kept.get();
        if (decided != null) {
            tell(() -> answers.reportAnswered(UUID.fromString(decided.reporter)));
            if (!alone.get()) tell(() -> answers.reportDecided(UUID.fromString(other(decided))));
        }
        return view;
    }

    /** A phone that cannot be told never undoes a decision: the person reads it in the app all the same. */
    private static void tell(Runnable alert) {
        try { alert.run(); } catch (RuntimeException untold) { /* read in « Activité » */ }
    }

    // ---- FINANCE (E5) ----

    /** Pending requests oldest first, decided ones latest first; never those where the agent is a party. */
    public List<RefundItem> refunds(char[] token, String client, char[] adminToken, String state) {
        if (!REFUND_STATES.contains(state)) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) -> {
            String agent = context.accountId().toString();
            var ids = jdbc.queryForList("SELECT id FROM refund_request WHERE gate_hash=? AND state=? AND client_account_id<>? AND driver_account_id<>? "
                    + ("pending".equals(state) ? "ORDER BY decided_at,id" : "ORDER BY settled_at DESC,id") + " LIMIT 200", String.class, gate, state, agent, agent);
            return new Out<>(ids.stream().map(this::item).toList(), null);
        }, code -> new Out<List<RefundItem>>(null, refused(code))));
    }

    /** Credits the client in one ledger journal, which a repeat cannot post twice; the bound is checked again first. */
    public RefundOutcome approve(char[] token, String client, char[] adminToken, UUID key, UUID refundId, long expectedVersion) {
        if (key == null || refundId == null || expectedVersion < 1) throw invalid();
        var settled = new java.util.concurrent.atomic.AtomicReference<Refund>();
        RefundOutcome outcome = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) ->
                settle(session.serverTime(), context, key, refundId, expectedVersion, true, null, null, settled),
                code -> new Out<RefundOutcome>(null, refused(code))));
        Refund refund = settled.get();
        if (refund != null) {
            tell(() -> answers.refundGranted(UUID.fromString(refund.client), outcome.amountXaf()));
            if (outcome.driverTakenXaf() > 0) tell(() -> answers.shareTakenBack(UUID.fromString(refund.driver), outcome.driverTakenXaf()));
        }
        return outcome;
    }

    /** Refuses with a reason code (never SUPERSEDED); the text, when given, follows the sentence both parties read. */
    public RefundOutcome reject(char[] token, String client, char[] adminToken, UUID key, UUID refundId, long expectedVersion,
            String reasonCode, String text) {
        String body = text == null ? null : text(text);
        if (key == null || refundId == null || expectedVersion < 1 || !reason(reasonCode)) throw invalid();
        if (SUPERSEDED.equals(reasonCode)) throw new IncidentException(IncidentException.Code.REASON_RESERVED);
        var settled = new java.util.concurrent.atomic.AtomicReference<Refund>();
        RefundOutcome outcome = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.FINANCE, (session, context) ->
                settle(session.serverTime(), context, key, refundId, expectedVersion, false, reasonCode, body, settled),
                code -> new Out<RefundOutcome>(null, refused(code))));
        Refund refund = settled.get();
        if (refund != null) tell(() -> answers.refundRefused(UUID.fromString(refund.client)));
        return outcome;
    }

    private Out<RefundOutcome> settle(Instant serverTime, PersistentAdminService.AdminContext context, UUID key, UUID refundId,
            long expectedVersion, boolean approve, String reasonCode, String body,
            java.util.concurrent.atomic.AtomicReference<Refund> settled) {
        String agent = context.accountId().toString();
        String request = crypto.requestMac(agent, "refund-settlement-v1", key.toString());
        String payload = crypto.requestMac(agent, "refund-settlement-payload-v1", refundId + "|" + (approve ? "approve" : "reject") + "|"
                + expectedVersion + "|" + (reasonCode == null ? "" : reasonCode) + "|" + (body == null ? "" : body));
        Out<RefundOutcome> replay = replay(request, payload);
        if (replay != null) return replay;
        var parties = jdbc.query("SELECT incident_id,client_account_id,driver_account_id,fault,reservation_kind,ride_reservation_id FROM refund_request WHERE gate_hash=? AND id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5), rs.getString(6) },
                gate, refundId.toString());
        if (parties.isEmpty()) return new Out<RefundOutcome>(null, IncidentException.Code.NOT_FOUND);
        // Accounts first, in one order (as payments and account deletion lock them), then incident, request, reservation.
        // A ride whose money still waits is shared out first, which moves the driver's account whoever is at fault.
        boolean waiting = approve && "ride".equals(parties.getFirst()[4]) && reservation("ride", parties.getFirst()[5], false).waiting;
        Map<String, String> statuses = lockAccounts(waiting || "driver".equals(parties.getFirst()[3])
                ? List.of(parties.getFirst()[1], parties.getFirst()[2]) : List.of(parties.getFirst()[1]));
        // Then the referrers owed a bonus on a ride and their bonuses, after its referees (ReferralBonuses' lock order): a
        // full refund cancels a held bonus and takes back a paid one.
        List<ReferralBonuses.Bonus> bonuses = approve && "ride".equals(parties.getFirst()[4])
                ? ReferralBonuses.bonusesLocked(jdbc, gate, parties.getFirst()[5]) : List.of();
        lockedRow(UUID.fromString(parties.getFirst()[0]));
        Refund refund = lockedRefund(refundId.toString());
        replay = replay(request, payload);
        if (replay != null) return replay;
        // Separation of duties: never the assistance agent who decided, never a party.
        if (agent.equals(refund.decidedBy) || agent.equals(refund.client) || agent.equals(refund.driver)) {
            return new Out<RefundOutcome>(null, IncidentException.Code.CONFLICT_OF_INTEREST);
        }
        if (!"pending".equals(refund.state)) return new Out<RefundOutcome>(null, IncidentException.Code.ALREADY_DECIDED);
        if (refund.version != expectedVersion) return new Out<RefundOutcome>(null, IncidentException.Code.VERSION_CONFLICT);
        // Review 7, H1: FINANCE's reason counts in the incident's text budget; a refusal without one is never refused.
        String refusal = approve ? null : "Remboursement refusé par la finance." + (body == null ? "" : " " + body);
        if (body != null && overBudget(refund.incident, "finance", refusal)) return new Out<RefundOutcome>(null, IncidentException.Code.MESSAGE_LIMIT_REACHED);
        Instant now = micros(serverTime);
        String adminSession = context.adminSessionId().toString();
        long driverTaken = 0, revenueTaken = 0;
        if (approve) {
            // Review R2 (6 December 2026): no credit to a closed or suspended account, nothing taken from an inactive driver.
            IncidentException.Code inactive = inactive(statuses, refund.client, "driver".equals(refund.fault) ? refund.driver : null);
            if (inactive != null) return new Out<RefundOutcome>(null, inactive);
            // A request the assistance did not make, or changed by hand since: it can only be refused.
            if (!com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.REFUND, refund.id)) {
                return new Out<RefundOutcome>(null, IncidentException.Code.NOT_FOUND);
            }
            Reservation reservation = reservation(refund.kind, refund.reservation, true);
            if (reservation.waiting) {
                // Founder, 16 December 2026: the money waited for this decision. Shared out as at any ride's end, then taken
                // back below, in this one transaction: nobody can withdraw it in between, and a refusal leaves it waiting.
                if (refund.amount > amounts(reservation).refundableXaf()) return new Out<RefundOutcome>(null, IncidentException.Code.REFUND_TOO_HIGH);
                Objects.requireNonNull(heldRides, "HELD_RIDES_MISSING").settleHeldLocked(refund.reservation, now);
                bonuses = ReferralBonuses.bonusesLocked(jdbc, gate, refund.reservation);
                reservation = reservation(refund.kind, refund.reservation, true);
                // Never half of it: a refusal returned from here on would keep the share paid and the request pending.
                if (!over(reservation) || refund.amount > amounts(reservation).refundableXaf()) throw new IllegalStateException("HELD_RIDE_NOT_SHARED");
            }
            if (!over(reservation)) return new Out<RefundOutcome>(null, IncidentException.Code.RESERVATION_NOT_ENDED);
            // Another refund on this reservation may have been credited since the decision.
            Amounts amounts = amounts(reservation);
            if (refund.amount > amounts.refundableXaf()) return new Out<RefundOutcome>(null, IncidentException.Code.REFUND_TOO_HIGH);
            driverTaken = "driver".equals(refund.fault) ? Math.min(refund.amount, amounts.driverShareLeftXaf) : 0;
            revenueTaken = refund.amount - driverTaken;
            // The driver's earnings may go below zero: his next rides fill the hole, and withdrawals refuse a negative balance.
            // Under the name of the reservation, so that what it already gave back is read in the ledger. The refunds credited
            // before 16 December 2026 had their own number only: one of them never counts twice.
            if (!Ledger.lines(jdbc, gate, "refund:" + refund.id).isEmpty() || !Ledger.post(jdbc, gate, refunds(reservation) + refund.id, now, List.of(
                    new Ledger.Line(Ledger.earnings(refund.driver), Ledger.account(refund.client), driverTaken),
                    new Ledger.Line(Ledger.REVENUE, Ledger.account(refund.client), revenueTaken)))) {
                throw new IllegalStateException("REFUND_JOURNAL_EXISTS");
            }
            // Founder, 6 December 2026 (« Reprendre si tout remboursé »): once everything the client paid for this ride has
            // been given back, its referral bonuses still held are cancelled and those already paid go back to Ouimoon,
            // within what each referrer's earnings hold; a partial refund changes nothing. One journal per ride, so two
            // approvals reaching the full price together take them back once. What could not be taken back is Ouimoon's
            // loss, written to the audit journal with its amount. No bonus on a seat.
            if ("ride".equals(refund.kind) && amounts.paidXaf() > 0 && amounts.refundedXaf() + refund.amount >= amounts.paidXaf()) {
                for (var back : ReferralBonuses.fullRefund(jdbc, gate, refund.reservation, bonuses, now)) {
                    if (back.unrecoveredXaf() == 0) continue;
                    jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                            sql(now), "REFERRAL_TAKE_BACK_SHORT", agent, "FINANCE", "referral_bonus", back.bonusId(),
                            "UNRECOVERED_" + back.unrecoveredXaf() + "_XAF", "LOSS", adminSession);
                }
            }
        }
        jdbc.update("UPDATE refund_request SET state=?,pending_marker=NULL,version=version+1,settled_by=?,settled_at=?,settled_reason_code=?,"
                + "settle_request_mac=?,settle_payload_mac=?,driver_taken_xaf=?,revenue_taken_xaf=? WHERE gate_hash=? AND id=? AND state='pending'",
                approve ? "approved" : "rejected", agent, sql(now), approve ? null : reasonCode, request, payload,
                approve ? driverTaken : null, approve ? revenueTaken : null, gate, refund.id);
        if (approve) {
            financeMessage(refund, agent, "refund_granted", null, "client",
                    "Remboursement accordé : " + francs(refund.amount) + " F ajoutés à ton crédit Ouimoon.", payload, now);
            if (driverTaken > 0) {
                financeMessage(refund, agent, "refund_charged", null, "driver",
                        francs(driverTaken) + " F repris sur tes gains pour ce litige.", payload, now);
            }
        } else {
            financeMessage(refund, agent, "refund_refused", reasonCode, null, refusal, payload, now);
        }
        jdbc.update("UPDATE incident SET version=version+1,updated_at=? WHERE gate_hash=? AND id=?", sql(now), gate, refund.incident);
        audit(now, approve ? "REFUND_APPROVED" : "REFUND_REJECTED", agent, "FINANCE", refund.id,
                approve ? "FAULT_" + refund.fault.toUpperCase() : reasonCode, approve ? "APPROVED" : "REJECTED", adminSession);
        settled.set(refund);
        return new Out<>(outcome(refund.id, false), null);
    }

    private Out<RefundOutcome> replay(String request, String payload) {
        var previous = jdbc.query("SELECT id,settle_payload_mac FROM refund_request WHERE gate_hash=? AND settle_request_mac=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
        if (previous.isEmpty()) return null;
        if (!same(previous.getFirst()[1], payload)) return new Out<RefundOutcome>(null, IncidentException.Code.IDEMPOTENCY_KEY_REUSED);
        return new Out<>(outcome(previous.getFirst()[0], true), null);
    }

    /** A request still waiting is replaced by the new decision on its incident (the incident row is locked). */
    private void supersede(String incident, String agent, String adminSession, Instant now) {
        for (String id : jdbc.queryForList("SELECT id FROM refund_request WHERE gate_hash=? AND incident_id=? AND state='pending' FOR UPDATE",
                String.class, gate, incident)) {
            jdbc.update("UPDATE refund_request SET state='rejected',pending_marker=NULL,version=version+1,settled_by=?,settled_at=?,"
                    + "settled_reason_code=? WHERE gate_hash=? AND id=? AND state='pending'", agent, sql(now), SUPERSEDED, gate, id);
            audit(now, "REFUND_SUPERSEDED", agent, "ASSISTANCE", id, SUPERSEDED, "REJECTED", adminSession);
        }
    }

    private void financeMessage(Refund refund, String agent, String kind, String reasonCode, String audience, String text, String payload,
            Instant now) {
        addMessage(refund.incident, agent, "finance", kind, null, reasonCode, text,
                crypto.requestMac(agent, "refund-message-v1", refund.id + "|" + kind), payload, audience, now);
    }

    private RefundItem item(String id) {
        Refund refund = jdbc.query("SELECT * FROM refund_request WHERE gate_hash=? AND id=?", (rs, n) -> refund(rs), gate, id).getFirst();
        var decided = jdbc.queryForMap("SELECT decided_at,decided_reason_code,settled_reason_code FROM refund_request WHERE gate_hash=? AND id=?",
                gate, id);
        Amounts amounts = amounts(reservation(refund.kind, refund.reservation, false));
        Row incident = row(refund.incident);
        return new RefundItem(UUID.fromString(refund.id), UUID.fromString(refund.incident), refund.kind, UUID.fromString(refund.reservation),
                refund.amount, refund.fault, refund.state, instant((LocalDateTime) decided.get("decided_at")),
                (String) decided.get("decided_reason_code"), amounts.paidXaf, Math.min(amounts.refundedXaf, amounts.paidXaf),
                amounts.driverShareLeftXaf, refund.version,
                // Only a rejected request has one (the table's check): FINANCE's reason, or SUPERSEDED.
                "rejected".equals(refund.state) ? (String) decided.get("settled_reason_code") : null, decisionDue(incident));
    }
    private RefundOutcome outcome(String id, boolean replay) {
        return jdbc.query("SELECT state,amount_xaf,driver_taken_xaf,revenue_taken_xaf,version FROM refund_request WHERE gate_hash=? AND id=?",
                (rs, n) -> new RefundOutcome(UUID.fromString(id), rs.getString(1), rs.getLong(2), rs.getLong(3), rs.getLong(4), rs.getLong(5), replay),
                gate, id).getFirst();
    }
    private Refund lockedRefund(String id) {
        return jdbc.query("SELECT * FROM refund_request WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> refund(rs), gate, id).getFirst();
    }
    private static Refund refund(java.sql.ResultSet rs) throws java.sql.SQLException {
        String kind = rs.getString("reservation_kind");
        return new Refund(rs.getString("id"), rs.getString("incident_id"), kind, rs.getString(column(kind)), rs.getString("client_account_id"),
                rs.getString("driver_account_id"), rs.getLong("amount_xaf"), rs.getString("fault"), rs.getString("state"), rs.getLong("version"),
                rs.getString("decided_by"));
    }

    // ---- Reservations and amounts ----

    /**
     * Problem reports from payment to 30 days after the end; payment disputes under their own rules. Null when allowed.
     * A finished city ride is disputed until its own deadline included (its end plus the window in force when it ended,
     * founder, 6 December 2026), a boarded seat until 48 hours after its driver was paid.
     */
    private Out<IncidentView> admissible(Reservation r, String actor, String category, String body, Boolean acknowledged, Instant now) {
        if ("payment".equals(category)) {
            Instant start = "ride".equals(r.kind) ? ("finished".equals(r.state) ? r.endedAt : null)
                    // Audit of 21 December 2026: declared absent, he may contest the 30 % kept, for as long as a seat counted as travelled.
                    // Founder, 22 December 2026: as long as his money waits, then 48 hours once it is paid.
                    : "boarded".equals(r.state) ? r.endedAt == null ? now :  r.endedAt : "no_show".equals(r.state) ? r.endedAt : null;
            if (start == null) return new Out<>(null, IncidentException.Code.NOT_DISPUTABLE);
            // A ride finished before the setting has none stored: 48 hours after its end, as then (V56 also wrote them).
            Instant deadline = "ride".equals(r.kind) && r.disputeUntil != null ? r.disputeUntil : start.plus(DISPUTE_WINDOW);
            if (now.isAfter(deadline)) return new Out<>(null, IncidentException.Code.DISPUTE_WINDOW_CLOSED);
            if (body.codePointCount(0, body.length()) < MIN_DISPUTE_TEXT) return new Out<>(null, IncidentException.Code.TEXT_TOO_SHORT);
            if (!Boolean.TRUE.equals(acknowledged)) return new Out<>(null, IncidentException.Code.ACKNOWLEDGEMENT_REQUIRED);
            long wait = wait(actor, true, DISPUTES_PERIOD, DISPUTES_PER_PERIOD, now);
            if (wait > 0) return new Out<>(null, IncidentException.Code.TOO_MANY_DISPUTES, wait);
        } else {
            if (!r.paid()) return new Out<>(null, IncidentException.Code.NOT_REPORTABLE);
            if (r.endedAt != null && now.isAfter(r.endedAt.plus(REPORT_WINDOW))) return new Out<>(null, IncidentException.Code.REPORT_WINDOW_CLOSED);
        }
        long wait = wait(actor, false, REPORTS_PERIOD, REPORTS_PER_PERIOD, now);
        if (wait > 0) return new Out<>(null, IncidentException.Code.TOO_MANY_REPORTS, wait);
        return null;
    }

    /** Whole seconds until one more report fits in the rolling period (the oldest counted one leaves it), or 0. */
    private long wait(String actor, boolean payments, Duration period, int limit, Instant now) {
        // A « no » to the server's own question (16 December 2026), or no answer to it (31 December 2026), is not one of them.
        List<Instant> times = jdbc.query("SELECT created_at FROM incident WHERE gate_hash=? AND reporter_account_id=? AND created_at>? AND emergency=0 "
                + "AND NOT EXISTS (SELECT 1 FROM ride_reservation r WHERE r.gate_hash=incident.gate_hash AND r.id=incident.ride_reservation_id "
                + "AND (r.arrival_answer='no' OR r.arrival_referred_at IS NOT NULL) AND incident.category='payment' AND incident.reporter_role='client')"
                + (payments ? " AND category='payment'" : "") + " ORDER BY created_at",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(period)));
        if (times.size() < limit) return 0;
        long millis = Duration.between(now, times.get(times.size() - limit).plus(period)).toMillis();
        return Math.max(1, (millis + 999) / 1000);
    }

    /** {@code lock}: the reservation row (a voyage seat after its voyage, as the voyage service locks them). */
    private Reservation reservation(String kind, String id, boolean lock) {
        if ("ride".equals(kind)) {
            var rows = jdbc.query("SELECT client_account_id,driver_account_id,state,ended_at,boarded_at,price_xaf-discount_xaf,refund_xaf,driver_xaf,"
                    + "dispute_until,arrival_held FROM ride_reservation WHERE gate_hash=? AND id=?" + (lock ? " FOR UPDATE" : ""),
                    (rs, n) -> new Reservation("ride", id, rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)),
                            instant(rs.getObject(5, LocalDateTime.class)), rs.getLong(6), rs.getObject(7, Long.class), rs.getLong(8),
                            instant(rs.getObject(9, LocalDateTime.class)), rs.getInt(10) == 1), gate, id);
            return rows.isEmpty() ? null : rows.getFirst();
        }
        var voyage = jdbc.queryForList("SELECT voyage_id FROM voyage_reservation WHERE gate_hash=? AND id=?", String.class, gate, id);
        if (voyage.isEmpty()) return null;
        if (lock) jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, voyage.getFirst());
        var rows = jdbc.query("SELECT r.client_account_id,v.driver_account_id,r.state,r.ended_at,r.boarded_at,r.total_xaf,r.refund_xaf,r.driver_xaf "
                + "FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id WHERE r.gate_hash=? AND r.id=?"
                + (lock ? " FOR UPDATE OF r" : ""),
                (rs, n) -> {
                    Long driver = rs.getObject(8, Long.class);
                    return new Reservation("voyage", id, rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)),
                            instant(rs.getObject(5, LocalDateTime.class)), rs.getLong(6), rs.getObject(7, Long.class), driver == null ? 0 : driver, null, false);
                }, gate, id);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /**
     * What the client paid, what went back (cancellation refund and credited refunds), and the driver's share still
     * takeable. Review R4 (6 December 2026): what the client paid is never counted above what his payment put in the
     * reservation's hold in the ledger (a launch offer's part comes from Ouimoon's promotion account, not from him; a
     * reservation never paid through the ledger counts 0). Founder, 16 December 2026: the same for what already went back
     * and for the driver's share; the rows of the requests can be changed or erased by somebody who holds the database,
     * the ledger cannot. The greater of the two counts, so a row changed by hand only ever makes a refund smaller.
     */
    private Amounts amounts(Reservation r) {
        var sums = jdbc.queryForMap("SELECT COALESCE(SUM(amount_xaf),0) AS amount,COALESCE(SUM(driver_taken_xaf),0) AS taken FROM refund_request "
                + "WHERE gate_hash=? AND " + column(r.kind) + "=? AND state='approved'", gate, r.id);
        String client = Ledger.account(r.client), driver = Ledger.earnings(r.driver), hold = Ledger.hold(r.kind, r.id);
        var refunded = new ArrayList<>(Ledger.linesUnder(jdbc, gate, refunds(r)));
        for (String old : jdbc.queryForList("SELECT id FROM refund_request WHERE gate_hash=? AND " + column(r.kind) + "=?", String.class, gate, r.id)) {
            refunded.addAll(Ledger.lines(jdbc, gate, "refund:" + old));
        }
        long credited = Math.max(((Number) sums.get("amount")).longValue(), sum(refunded, line -> client.equals(line.credit())));
        long taken = Math.max(((Number) sums.get("taken")).longValue(), sum(refunded, line -> driver.equals(line.debit())));
        var released = new ArrayList<>(Ledger.lines(jdbc, gate, "release:" + hold));
        // What the driver of a seat received at boarding (founder, 22 December 2026) is part of his share.
        released.addAll(Ledger.lines(jdbc, gate, Ledger.advance(hold)));
        long cancelled = Math.max(r.refundXaf == null ? 0 : r.refundXaf, sum(released, line -> client.equals(line.credit())));
        long earned = released.isEmpty() ? r.driverShareXaf() : Math.min(r.driverShareXaf(), sum(released, line -> driver.equals(line.credit())));
        long paid = Math.min(r.paidXaf(), Ledger.entered(jdbc, gate, hold, PromotionService.ACCOUNT));
        return new Amounts(paid, cancelled + credited, Math.max(0, earned - taken));
    }
    /**
     * Ended, and its money shared out: every real end empties the hold in the same transaction. A row marked ended by hand
     * still holds what was paid, which a cancellation would give back a second time after a refund.
     */
    private boolean over(Reservation r) { return r.ended() && Ledger.held(jdbc, gate, Ledger.hold(r.kind, r.id)) <= 0; }
    /** The beginning of the names of this reservation's refunds in the ledger. */
    private static String refunds(Reservation r) { return "refund:" + r.kind + ":" + r.id + ":"; }
    private static long sum(List<Ledger.Line> lines, java.util.function.Predicate<Ledger.Line> which) {
        return lines.stream().filter(which).mapToLong(Ledger.Line::amountXaf).sum();
    }

    /** Review R3: what the other incidents of this reservation still ask FINANCE to credit. */
    private long waitingXaf(Reservation r, String exceptIncident) {
        Long waiting = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM refund_request WHERE gate_hash=? AND " + column(r.kind)
                + "=? AND state='pending' AND incident_id<>?", Long.class, gate, r.id, exceptIncident);
        return waiting == null ? 0 : waiting;
    }

    // ---- Messages and views ----

    /** Returns the message id. {@code audience}: null when both parties read it, else client or driver only. */
    private String addMessage(String incident, String author, String role, String kind, String decision, String reason, String text,
            String request, String payload, String audience, Instant now) {
        String id = UUID.randomUUID().toString();
        byte[] cipher = text == null ? null : crypto.encrypt(text.getBytes(StandardCharsets.UTF_8), aad(incident, id, crypto.keyId()));
        // The incident row is locked by every caller, so positions are numbered one after the other.
        Integer position = jdbc.queryForObject("SELECT COUNT(*) FROM incident_message WHERE gate_hash=? AND incident_id=?", Integer.class, gate, incident);
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,text_cipher,request_mac,payload_mac,created_at,position,audience) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                gate, id, incident, author, role, kind, decision, reason, crypto.keyId(), cipher,
                "report".equals(kind) ? firstMessage(author, request) : request, payload, sql(now),
                position == null ? 0 : position + 1, audience);
        return id;
    }
    private String firstMessage(String author, String request) { return crypto.requestMac(author, "incident-report-message-v1", request); }
    /**
     * Review 8 (L-1): the UTF-8 bytes of the texts typed by [role]'s side, read from their ciphers (the incident row is
     * locked): the client's or the driver's report and replies, or the team's decisions and refusals together. A contest
     * and FINANCE's fixed sentences are not counted.
     */
    private long typedBytes(String incident, boolean party, String role) {
        String typed = "SELECT COALESCE(SUM(LENGTH(text_cipher)-" + CIPHER_OVERHEAD + "),0) FROM incident_message WHERE gate_hash=? "
                + "AND incident_id=? AND text_cipher IS NOT NULL AND kind IN ('report','reply','decision','refund_refused') AND ";
        Long bytes = party ? jdbc.queryForObject(typed + "author_role=?", Long.class, gate, incident, role)
                : jdbc.queryForObject(typed + "author_role IN ('assistance','finance')", Long.class, gate, incident);
        return bytes == null ? 0 : bytes;
    }
    /** Whether this text would take [role]'s side past its share of the incident's text (no text never does). */
    private boolean overBudget(String incident, String role, String text) {
        boolean party = "client".equals(role) || "driver".equals(role);
        return text != null && typedBytes(incident, party, role) + text.getBytes(StandardCharsets.UTF_8).length
                > (party ? PARTY_TEXT_BYTES : TEAM_TEXT_BYTES);
    }
    private Row row(String id) {
        return jdbc.query("SELECT * FROM incident WHERE gate_hash=? AND id=?", (rs, n) -> {
            String kind = rs.getString("reservation_kind");
            return new Row(rs.getString("id"), kind, rs.getString(column(kind)), rs.getString("reporter_account_id"),
                    rs.getString("client_account_id"), rs.getString("driver_account_id"), rs.getString("category"), rs.getString("state"),
                    rs.getLong("version"), rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC),
                    rs.getBoolean("decision_final"));
        }, gate, id).getFirst();
    }
    private Row lockedRow(UUID id) {
        var ids = jdbc.query("SELECT id FROM incident WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, id.toString());
        return ids.isEmpty() ? null : row(ids.getFirst());
    }
    /**
     * True when the caller is the other party of a confidential report (founder, 12 December 2026), or reported the author for
     * a danger on that trip: « Objet trouvé ? » would be one more way to reach the person who asked for help (31 December 2026).
     * A complaint about them stays readable: they must be able to answer it.
     */
    private boolean hidden(Row r, String actor) {
        return !actor.equals(r.reporter) && (CONFIDENTIAL.contains(r.category) || "lost_item".equals(r.category) && toldDanger(r.kind, r.reservation, actor));
    }
    private boolean toldDanger(String kind, String reservation, String account) {
        Integer dangers = jdbc.queryForObject("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND " + column(kind) + "=? AND reporter_account_id=? AND category='safety'",
                Integer.class, gate, reservation, account);
        return dangers != null && dangers > 0;
    }
    private static String other(Row r) { return r.reporter.equals(r.client) ? r.driver : r.client; }
    /** A party sees roles only (client, driver, assistance, finance), never account identifiers, and the messages meant for them. */
    private IncidentView partyView(Row r, String viewer, boolean replay, boolean existing) {
        String role = viewer.equals(r.client) ? "client" : "driver";
        return new IncidentView(UUID.fromString(r.id), UUID.fromString(r.reservation), r.category, r.state, r.version, role,
                r.createdAt, messages(r, role), replay, r.kind, decisionDue(r), existing, null, null, finalFlag(r), null);
    }
    /** ASSISTANCE reads every message, and what the client paid and got back, which bound a refund. */
    private IncidentView adminView(Row r, boolean replay) {
        Amounts amounts = amounts(reservation(r.kind, r.reservation, false));
        return new IncidentView(UUID.fromString(r.id), UUID.fromString(r.reservation), r.category, r.state, r.version, "assistance",
                r.createdAt, messages(r, null), replay, r.kind, decisionDue(r), null, amounts.paidXaf, Math.min(amounts.refundedXaf, amounts.paidXaf),
                finalFlag(r), "lost_item".equals(r.category) && hidden(r, other(r)) ? Boolean.TRUE : null);
    }
    /** Review 8, M-1: written only when true. */
    private static Boolean finalFlag(Row r) { return r.decisionFinal ? Boolean.TRUE : null; }
    /** A payment dispute is decided within 24 hours of its creation; other kinds have no such time. */
    private static Instant decisionDue(Row r) {
        return "payment".equals(r.category) ? DisputeWindow.decisionDue(r.createdAt) : null;
    }
    /** What a party reads in place of the other one's words. */
    static final String FOR_THE_ASSISTANCE = "[texte réservé à l’assistance]";
    /**
     * {@code audience}: a party, or null for the assistance. Founder, 31 December 2026 (« les deux parties ne peuvent plus se
     * contacter »): each one writes to the assistance alone, or the follow-up of a report would be a second conversation. The
     * other one sees that something was written, not what; both read the team, and the sentence Ouimoon writes itself when the
     * client says that they did not arrive, or says nothing (then the driver reads it without the place of their phone).
     */
    private List<Message> messages(Row r, String audience) {
        String ours = audience != null && "ride".equals(r.kind) ? firstMessage(r.client, arrivalNo(r.client, r.reservation)) : null;
        List<Message> messages = new ArrayList<>(jdbc.query("SELECT id,author_role,kind,decision,reason_code,key_id,text_cipher,created_at,audience,request_mac FROM incident_message "
                + "WHERE gate_hash=? AND incident_id=? ORDER BY position,created_at,id", (rs, n) -> {
                    String only = rs.getString("audience");
                    if (audience != null && only != null && !only.equals(audience)) return null;
                    String author = rs.getString("author_role");
                    boolean theirs = audience != null && !audience.equals(author) && Set.of("client", "driver").contains(author)
                            && (ours == null || !ours.equals(rs.getString("request_mac")));
                    boolean toDriver = "driver".equals(audience) && ours != null && ours.equals(rs.getString("request_mac"));
                    byte[] cipher = theirs ? null : rs.getBytes("text_cipher");
                    String text = theirs ? FOR_THE_ASSISTANCE : null;
                    if (cipher != null) {
                        if (!crypto.keyId().equals(rs.getString("key_id"))) throw new IncidentException(IncidentException.Code.SERVICE_UNAVAILABLE);
                        text = new String(crypto.decrypt(cipher, aad(r.id, rs.getString("id"), rs.getString("key_id"))), StandardCharsets.UTF_8);
                        if (toDriver) text = withoutHerPhone(text);
                    }
                    return new Message(rs.getString("kind"), author, rs.getString("decision"), rs.getString("reason_code"),
                            text, rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC));
                }, gate, r.id));
        messages.removeIf(Objects::isNull);
        return List.copyOf(messages);
    }

    // ---- Helpers ----

    /**
     * 1 to 1 000 characters and at most 2 000 UTF-8 bytes (review 7, H1: TEXT_TOO_LONG beyond either), line breaks
     * allowed, no hidden control or format character.
     */
    static String text(String input) {
        if (input == null) throw invalid();
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip();
        if (text.isEmpty()) throw invalid();
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i), type = Character.getType(point);
            if ((type == Character.CONTROL && point != '\n') || type == Character.FORMAT || type == Character.SURROGATE
                    || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR) throw invalid();
            i += Character.charCount(point);
        }
        if (text.codePointCount(0, text.length()) > MAX_TEXT || text.getBytes(StandardCharsets.UTF_8).length > MAX_TEXT_BYTES) {
            throw new IncidentException(IncidentException.Code.TEXT_TOO_LONG);
        }
        return text;
    }
    /** Whole francs grouped by three with a space, as the apps write them: 12 500. */
    static String francs(long amount) {
        String digits = Long.toString(amount);
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (digits.length() - i) % 3 == 0) out.append(' ');
            out.append(digits.charAt(i));
        }
        return out.toString();
    }
    /** Before E1 a report named a voyage seat and no acknowledgement: its fingerprint stays the same for those. */
    private String reportPayload(String actor, String kind, UUID reservation, String category, String body, Boolean acknowledged, String object) {
        if (object != null) {
            return crypto.requestMac(actor, "incident-report-payload-v3", kind + "|" + reservation + "|" + category + "|" + acknowledged + "|" + object + "|" + body);
        }
        if ("voyage".equals(kind) && acknowledged == null) {
            return crypto.requestMac(actor, "incident-report-payload-v1", reservation + "|" + category + "|" + body);
        }
        return crypto.requestMac(actor, "incident-report-payload-v2", kind + "|" + reservation + "|" + category + "|" + acknowledged + "|" + body);
    }
    private void lockAccount(String account) {
        jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
    }
    /** Locks each account once, in ascending id order (as payments and account deletion do); gives their statuses. */
    private Map<String, String> lockAccounts(List<String> accounts) {
        Map<String, String> statuses = new HashMap<>();
        for (String account : new TreeSet<>(accounts)) {
            var status = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, account);
            statuses.put(account, status.isEmpty() ? null : status.getFirst());
        }
        return statuses;
    }
    /** Review R2: the paying client must be ACTIVE, and so must the driver when a refund is taken from him. */
    private static IncidentException.Code inactive(Map<String, String> statuses, String client, String driverAtFault) {
        if (!"ACTIVE".equals(statuses.get(client))) return IncidentException.Code.ACCOUNT_NOT_ACTIVE;
        if (driverAtFault != null && !"ACTIVE".equals(statuses.get(driverAtFault))) return IncidentException.Code.DRIVER_NOT_ACTIVE;
        return null;
    }
    /**
     * Founder, 6 December 2026 (« Plus d'argent, le reste oui »): whether a payment dispute of this reservation, other
     * than {@code except}, is closed by a final decision. Its payment is then settled for good: no new payment dispute,
     * whoever asks (PAYMENT_DECISION_FINAL), and the other payment disputes on it end with their last decision.
     */
    private boolean paymentFinal(String kind, String reservation, String except) {
        Integer closed = except == null
                ? jdbc.queryForObject("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND " + column(kind) + "=? AND category='payment' "
                        + "AND decision_final=1", Integer.class, gate, reservation)
                : jdbc.queryForObject("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND " + column(kind) + "=? AND category='payment' "
                        + "AND decision_final=1 AND id<>?", Integer.class, gate, reservation, except);
        return closed != null && closed > 0;
    }
    /**
     * A payment dispute closed by a final decision closes the other payment disputes of its reservation already decided
     * (the other party's), so that none of them can be contested; one still open or contested gets its last decision
     * next ({@link #paymentFinal}). FINANCE still settles what they asked. Each closing is written to the audit journal.
     */
    private void closeOtherPayments(Row incident, String agent, String reasonCode, String adminSession, Instant now) {
        for (String other : jdbc.queryForList("SELECT id FROM incident WHERE gate_hash=? AND " + column(incident.kind) + "=? "
                + "AND category='payment' AND id<>? AND state='decided' AND decision_final=0 ORDER BY id FOR UPDATE",
                String.class, gate, incident.reservation, incident.id)) {
            jdbc.update("UPDATE incident SET decision_final=1,version=version+1,updated_at=? WHERE gate_hash=? AND id=?", sql(now), gate, other);
            closedFinal(now, agent, other, reasonCode, "PAYMENT_FINAL", adminSession);
        }
    }
    private void closedFinal(Instant now, String agent, String incident, String reasonCode, String outcome, String adminSession) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), "INCIDENT_CLOSED_FINAL", agent, "ASSISTANCE", "incident", incident, reasonCode, outcome, adminSession);
    }
    /** The class of an incident, one per reservation and reporter (V52): a payment dispute, or any other problem. */
    static String reportClass(String category) {
        return switch (category) { case "payment" -> "payment"; case "safety" -> "danger"; case "lost_item" -> "lost"; default -> "other"; };
    }
    private void audit(Instant now, String event, String agent, String scope, String refund, String reason, String outcome, String adminSession) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, agent, scope, "refund_request", refund, reason, outcome, adminSession);
    }
    private static String column(String kind) { return "ride".equals(kind) ? "ride_reservation_id" : "voyage_reservation_id"; }
    private static boolean reason(String code) { return code != null && code.matches("[A-Z][A-Z0-9_]{2,47}"); }
    private byte[] aad(String incident, String message, String keyId) {
        return ProfileCrypto.aad("waka-incident-message-v1", gate, incident, message, keyId);
    }
    private static boolean same(String a, String b) {
        return MessageDigest.isEqual(a.getBytes(StandardCharsets.US_ASCII), b.getBytes(StandardCharsets.US_ASCII));
    }
    private static IncidentException invalid() { return new IncidentException(IncidentException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new IncidentException(out.refusal, out.retryAfter);
        return out.value;
    }
    private static IncidentException.Code refused(AdminException.Code code) {
        return switch (code) {
            case NOT_AUTHORIZED -> IncidentException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> IncidentException.Code.INVALID_ADMIN_SESSION;
            default -> IncidentException.Code.SERVICE_UNAVAILABLE;
        };
    }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "PersistentIncidentService[REDACTED]"; }
}
