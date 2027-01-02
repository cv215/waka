package com.waka.referrals;

import com.waka.identity.admin.Prospectors;
import com.waka.identity.session.PersistentSessionService;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R05 / A34: each account gets one shareable code; an account may attach at most one referrer, once,
 * on one level, never itself. Neither the code nor the answers reveal who owns a code. A linkage
 * creates no bonus: bonuses are owed at the end of paid city rides and paid the next day at 04:00 in Douala ({@link ReferralBonuses}).
 * Correction after attachment is an assistance matter, not a self-service change.
 * R12 (delegated decisions): only before any completed paid service, never mutual, at most five unrecognized
 * codes per 24 hours. Construct explicitly; not assembled by default.
 */
public final class PersistentReferralService {
    /** No 0/O or 1/I, so a code read aloud or copied by hand stays unambiguous. */
    public static final String ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    public static final Pattern CODE = Pattern.compile("[" + ALPHABET + "]{8}");
    /** R12: unrecognized codes allowed per account over a sliding window. */
    public static final int MAX_FAILED_ATTEMPTS = 5;
    public static final java.time.Duration ATTEMPT_WINDOW = java.time.Duration.ofHours(24);
    /**
     * {@code bonusesXaf}/{@code bonusCount}: the referral bonuses this account received as a referrer (R03/R05), paid less
     * what was taken back, and the number of rides whose bonus he still keeps a part of (review 7, L6); nothing about the
     * referees, their trips or places.
     * Founder, 6 December 2026: {@code pendingXaf}, the bonuses still held for him of the rides ended before today's
     * Douala midnight (« ses paiements en attente sont visibles tous ensemble à partir de 00 h »); {@code nextPayoutAt},
     * the next 04:00 in Douala, when a day's bonuses are paid all together (« Tout le jour versé à 4 h »);
     * {@code validationHours}, the payment-dispute window in force (1 to 4 hours) after which a ride's bonus is acquired.
     * Nothing per ride.
     * K119: {@code replaced}, the account is a prospector's: this code takes nobody new, its prospecting code does; the people
     * it already has stay, with their bonuses.
     */
    public record ReferralView(String referralCode, boolean referrerAttached, Instant attachedAt, long bonusesXaf, int bonusCount,
            long pendingXaf, Instant nextPayoutAt, int validationHours,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Boolean replaced) {
        /** For an app of before K119, which refuses a field it does not know. */
        public ReferralView before() {
            return new ReferralView(referralCode, referrerAttached, attachedAt, bonusesXaf, bonusCount, pendingXaf, nextPayoutAt, validationHours, null);
        }
        public ReferralView(String referralCode, boolean referrerAttached, Instant attachedAt, long bonusesXaf, int bonusCount,
                long pendingXaf, Instant nextPayoutAt, int validationHours) {
            this(referralCode, referrerAttached, attachedAt, bonusesXaf, bonusCount, pendingXaf, nextPayoutAt, validationHours, false);
        }
    }
    public record LinkageView(Instant attachedAt, boolean created) { }
    private record Outcome<T>(T value, ReferralException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final SecureRandom random;
    private final String gate;

    public PersistentReferralService(PersistentSessionService sessions, JdbcTemplate jdbc, SecureRandom random, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.random = Objects.requireNonNull(random);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(Objects.requireNonNull(clock))) {
            throw new IllegalArgumentException("REFERRAL_DEPENDENCIES_MISMATCH");
        }
        gate = sessions.identityGateHash();
    }

    /** The account's own code (assigned on first reading) and whether a referrer is attached. */
    public ReferralView mine(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String code = ownCode(actor, session.serverTime().truncatedTo(ChronoUnit.MICROS));
            if (code == null) return new Outcome<ReferralView>(null, ReferralException.Code.SERVICE_UNAVAILABLE);
            var link = jdbc.query("SELECT linked_at FROM referral_link WHERE gate_hash=? AND account_id=?",
                    (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor);
            var received = ReferralBonuses.received(jdbc, gate, actor);
            Instant now = session.serverTime();
            return new Outcome<>(new ReferralView(code, !link.isEmpty(), link.isEmpty() ? null : link.getFirst(),
                    received.bonusesXaf(), received.bonusCount(), ReferralBonuses.pending(jdbc, gate, actor, now),
                    ReferralBonuses.nextPayout(now), com.waka.mobility.incident.DisputeWindow.hours(jdbc, gate),
                    Prospectors.inPost(jdbc, gate, actor)), null);
        }));
    }

    /** What the app may answer to « Un code de parrainage ? »: no code, or later. */
    public static final java.util.Set<String> INVITATION_ANSWERS = java.util.Set.of("NONE", "LATER");

    /**
     * K109 (founder, 30 December 2026). {@code open}: a sponsor's code can still be given, exactly as {@link #attach} would
     * accept it: none kept yet, and no paid service begun or finished. {@code ask}: open, and never answered.
     */
    public record InvitationView(boolean open, boolean ask) { }

    public InvitationView invitation(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> new Outcome<>(invitation(session.accountId().toString()), null)));
    }

    /**
     * « Je n'ai pas de code », or « Plus tard » at the first ride: not asked again, while the tab stays. The first answer
     * stays. « Plus tard » at the sign-up is not sent: the question then comes back by itself at the first ride.
     */
    public InvitationView answerInvitation(char[] token, String client, String answer) {
        if (answer == null || !INVITATION_ANSWERS.contains(answer)) throw new ReferralException(ReferralException.Code.INVALID_REQUEST);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            jdbc.update("INSERT INTO sponsor_question (gate_hash,account_id,answer,answered_at) VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE answer=answer",
                    gate, actor, answer, sql(session.serverTime().truncatedTo(ChronoUnit.MICROS)));
            return new Outcome<>(invitation(actor), null);
        }));
    }

    private InvitationView invitation(String actor) {
        boolean open = count("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND account_id=?", actor) == 0 && !prospected(actor)
                && ReferralBonuses.firstService(jdbc, gate, actor) == null && !serviceUnderway(jdbc, gate, actor);
        return new InvitationView(open, open && count("SELECT COUNT(*) FROM sponsor_question WHERE gate_hash=? AND account_id=?", actor) == 0);
    }

    /**
     * K117 (founder, 31 December 2026). {@code discountXaf} less on each of {@code rides} first rides in town for somebody who
     * gives their sponsor's code, while the team runs that offer; all null otherwise. {@code invite}: it runs, this account
     * finished a first ride without trouble and sponsors nobody yet, so it is time to offer it its own link.
     */
    public record AdvantageView(Integer discountXaf, Integer rides, Instant endsAt, boolean invite) { }

    public AdvantageView advantage(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            var offer = com.waka.finance.PromotionService.referred(jdbc, gate, session.serverTime().truncatedTo(ChronoUnit.MICROS));
            if (offer == null) return new Outcome<>(new AdvantageView(null, null, null, false), null);
            // A ride that went well: its arrival is settled, and the client reported nothing on it.
            boolean invite = count("SELECT COUNT(*) FROM ride_reservation r WHERE r.gate_hash=? AND r.client_account_id=? AND r.state='finished' "
                    + "AND r.arrival_held IS NULL AND (r.arrival_answer IS NULL OR r.arrival_answer='yes') AND NOT EXISTS (SELECT 1 FROM incident i "
                    + "WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND i.reporter_account_id=r.client_account_id)", actor) > 0
                    && count("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND referrer_account_id=?", actor) == 0
                    && !Prospectors.inPost(jdbc, gate, actor);
            return new Outcome<>(new AdvantageView(offer.discountXaf(), offer.rides(), offer.endsAt(), invite), null);
        }));
    }

    /** K119: somebody who came with a prospector's code has no sponsor, unless the founder gives one ({@code GivenSponsors}). */
    private boolean prospected(String actor) { return count("SELECT COUNT(*) FROM commercial_link WHERE gate_hash=? AND account_id=?", actor) > 0; }

    private int count(String sql, String actor) {
        Integer n = jdbc.queryForObject(sql, Integer.class, gate, actor);
        return n == null ? 0 : n;
    }

    /**
     * Attaches the owner of {@code referralCode} as referrer. The same code again finds the same
     * attachment (200); another code once attached is refused. Unknown codes and inactive owners get
     * the same answer, so a code's existence is not confirmed to strangers.
     */
    public LinkageView attach(char[] token, String client, String referralCode) {
        if (referralCode == null || !CODE.matcher(referralCode).matches()) throw new ReferralException(ReferralException.Code.INVALID_REQUEST);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            // Lock order (see ReferralBonuses): the referee's own account first, so a ride of his cannot be settled while
            // his referrer is being attached; the referrer's account only at the end, once every refusal is ruled out.
            jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, actor);
            // R12: at most five unrecognized codes over 24 hours; the lock is checked before any lookup.
            Integer failures = jdbc.queryForObject("SELECT COUNT(*) FROM referral_attempt WHERE gate_hash=? AND account_id=? AND attempted_at>?",
                    Integer.class, gate, actor, sql(now.minus(ATTEMPT_WINDOW)));
            if (failures != null && failures >= MAX_FAILED_ATTEMPTS) return new Outcome<LinkageView>(null, ReferralException.Code.TOO_MANY_ATTEMPTS);
            var owners = jdbc.query("SELECT c.account_id FROM referral_code c JOIN identity_account a ON a.gate_hash=c.gate_hash AND a.id=c.account_id "
                    + "WHERE c.gate_hash=? AND c.code=? AND a.status='ACTIVE'", (rs, n) -> rs.getString(1), gate, referralCode);
            var existing = jdbc.query("SELECT referrer_account_id,linked_at FROM referral_link WHERE gate_hash=? AND account_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)) }, gate, actor);
            if (owners.isEmpty()) return notRecognized(actor, now);
            String referrer = owners.getFirst();
            // K119: a prospector's own code takes nobody; the person is told nothing more than for an unknown one.
            if (existing.isEmpty() && !referrer.equals(actor) && Prospectors.inPost(jdbc, gate, referrer)) return notRecognized(actor, now);
            if (referrer.equals(actor)) return new Outcome<LinkageView>(null, ReferralException.Code.SELF_REFERRAL);
            if (!existing.isEmpty()) {
                return referrer.equals(existing.getFirst()[0]) ? new Outcome<>(new LinkageView((Instant) existing.getFirst()[1], false), null)
                        : new Outcome<LinkageView>(null, ReferralException.Code.REFERRER_ALREADY_SET);
            }
            // K119: the prospector's code took the place of a sponsor's.
            if (prospected(actor)) return new Outcome<LinkageView>(null, ReferralException.Code.REFERRER_ALREADY_SET);
            // R12: no mutual referral; the would-be referrer must not already be this account's referee.
            Integer mutual = jdbc.queryForObject("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND account_id=? AND referrer_account_id=?",
                    Integer.class, gate, referrer, actor);
            if (mutual != null && mutual > 0) return new Outcome<LinkageView>(null, ReferralException.Code.MUTUAL_REFERRAL);
            // R12: only before any completed paid service, as client or driver: a finished city ride or a boarded voyage.
            if (ReferralBonuses.firstService(jdbc, gate, actor) != null) return new Outcome<LinkageView>(null, ReferralException.Code.WINDOW_CLOSED);
            // Team choice (6 December 2026): nor during a paid service not yet over, whose end would pay the new referrer.
            if (serviceUnderway(jdbc, gate, actor)) return new Outcome<LinkageView>(null, ReferralException.Code.WINDOW_CLOSED);
            // The referrer's row last; he may have closed since the lookup: then the same answer as an unknown code.
            var status = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, referrer);
            if (status.isEmpty() || !"ACTIVE".equals(status.getFirst())) return notRecognized(actor, now);
            jdbc.update("INSERT INTO referral_link (gate_hash,account_id,referrer_account_id,linked_at,source) VALUES (?,?,?,?,'self_service')",
                    gate, actor, referrer, sql(now));
            com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.REFERRER, actor);
            return new Outcome<>(new LinkageView(now, true), null);
        }));
    }

    private Outcome<LinkageView> notRecognized(String actor, Instant now) {
        jdbc.update("INSERT INTO referral_attempt (gate_hash,id,account_id,attempted_at) VALUES (?,?,?,?)",
                gate, UUID.randomUUID().toString(), actor, sql(now));
        return new Outcome<>(null, ReferralException.Code.CODE_NOT_RECOGNIZED);
    }

    /**
     * Whether the account takes part in a paid service not yet over: a city ride paid and not finished (confirmed,
     * driver arrived, boarded, or over while its money waits for « Es-tu bien arrivé ? »), as client or driver, or a paid voyage seat not yet boarded, as client or as its driver.
     */
    public static boolean serviceUnderway(JdbcTemplate jdbc, String gate, String account) {
        Integer n = jdbc.queryForObject("SELECT (SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
                + "AND (state IN ('confirmed','driver_arrived','boarded') OR arrival_held=1)) + (SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=? "
                + "AND client_account_id=? AND state='confirmed') + (SELECT COUNT(*) FROM voyage_reservation r JOIN voyage v "
                + "ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id WHERE r.gate_hash=? AND v.driver_account_id=? AND r.state='confirmed')",
                Integer.class, gate, account, account, gate, account, gate, account);
        return n != null && n > 0;
    }

    /** Assigns a fresh random code once; a collision simply draws again. */
    private String ownCode(String actor, Instant now) {
        var rows = jdbc.query("SELECT code FROM referral_code WHERE gate_hash=? AND account_id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, actor);
        if (!rows.isEmpty()) return rows.getFirst();
        for (int attempt = 0; attempt < 5; attempt++) {
            String candidate = draw();
            Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM referral_code WHERE gate_hash=? AND code=?", Integer.class, gate, candidate);
            if (taken != null && taken == 0) {
                jdbc.update("INSERT INTO referral_code (gate_hash,account_id,code,created_at) VALUES (?,?,?,?)", gate, actor, candidate, sql(now));
                return candidate;
            }
        }
        return null;
    }
    String draw() {
        var code = new StringBuilder(8);
        for (int i = 0; i < 8; i++) code.append(ALPHABET.charAt(random.nextInt(ALPHABET.length())));
        return code.toString();
    }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new ReferralException(outcome.refusal);
        return outcome.value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "PersistentReferralService[REDACTED]"; }
}
