package com.waka.finance;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * K88 (founder, 22 December 2026: « en fonction de leur bilan d'activité sur le mois, leur proposer une offre sur mesure qui est
 * adaptée à leur utilisation », then « Bilan et offre, avec accord »): « Mes offres sur mesure ».
 *
 * Off for everybody at first. Without the person's agreement nothing is read, computed nor offered. Nothing new is collected: the
 * month is read in the rides the account already keeps, and neither a place nor an hour enters the calculation.
 *
 * On the first day of the month, from {@link #READY} in Douala, each person who agreed may get at most {@link #SHARE_PERCENT} %
 * of what they earned Ouimoon in the month just over: the commission really received, less the referral bonuses, the discounts
 * Ouimoon already paid and SasPay's fee. A ride refunded or still reported counts for nothing. The whole waits for the founder,
 * who accepts the budget of the month or refuses it; nobody else does. Accepted, it is one of Ouimoon's offers
 * ({@link PromotionService}, kind « monthly »): same budget, same reservation by ride, same seals. The amount and the number of
 * rides of each person are sealed on their own row: one written or changed by hand gives nothing.
 */
public class MonthlyOffers {
    /** The most a person's offer may be worth, of what they earned Ouimoon in the month. */
    public static final int SHARE_PERCENT = 20;
    /** On each ride, this part of the person's usual price, rounded to {@link #STEP_XAF}. */
    static final int USUAL_PERCENT = 25;
    static final int STEP_XAF = 50, MAX_RIDES = 10, MAX_DISCOUNT_XAF = 50_000, MIN_BUDGET_XAF = 1000;
    /** The payment disputes of the last evening are over then (4 hours at most, K49). */
    static final LocalTime READY = LocalTime.of(6, 0);
    static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    /** The wording the person agrees to; changed with it, so that what was agreed stays known. */
    static final String NOTICE = "2026-12-22";
    /** Nobody of the team made this offer: the server did. */
    static final String SERVER = new UUID(0, 0).toString();
    private static final int PAGE = 200, MONTHS_SHOWN = 12;
    /** A ride being accepted at this very moment is written by then. */
    private static final long SETTLED_SECONDS = 3600;
    private static final Set<String> DECISIONS = Set.of("accept", "refuse", "stop");

    /** One month of one person: finished rides and voyages boarded; what they paid, refunds deducted; what Ouimoon paid for them. */
    public record Month(String month, int rides, int voyages, long spentXaf, long savedXaf, String favorite) { }
    public record Offer(long discountXaf, int rides, int ridesLeft, Instant endsAt) { }
    /** {@code months}: this month then the one before; empty without the agreement. {@code nextAt}: the next calculation. */
    public record View(boolean active, Instant since, List<Month> months, Offer offer, Instant nextAt) { }
    /** One month for the team: totals only, never a person. {@code offeredXaf}: the most this month may still cost. */
    public record Campaign(String month, String basedOn, UUID id, String state, int people, int offers, int rides, long earnedXaf, int sharePercent,
            long offeredXaf, long largestXaf, long spentXaf, int uses, Instant endsAt, Instant computedAt, Instant decidedAt, boolean mayDecide) { }
    public record Overview(int agreed, Instant nextAt, List<Campaign> months) { }
    /** {@code done}: this call made the month's calculation. */
    public record Prepared(boolean done, int offers, long offeredXaf) { }

    record Share(long discountXaf, int rides) {
        long worthXaf() { return discountXaf * rides; }
    }
    /** What a person earned Ouimoon in the month, and what their rides cost without any discount. */
    record Earned(String account, long earnedXaf, long pricesXaf, int rides) {
        @Override public String toString() { return "Earned[REDACTED]"; }
    }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction;
    private final String gate, provider;

    /** {@code provider}: the one whose fee is taken off each ride. */
    public MonthlyOffers(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, PlatformTransactionManager manager, String provider) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("MONTHLY_OFFER_MISMATCH");
        this.transaction = new TransactionTemplate(Objects.requireNonNull(manager));
        this.gate = sessions.identityGateHash();
        this.provider = Objects.requireNonNull(provider);
    }

    // ---- The passenger ----

    public View mine(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> view(session.accountId().toString(), micros(session.serverTime())));
    }

    /**
     * « Mes offres sur mesure » on or off, for the caller only. The same answer again changes nothing. Off, an offer that waits
     * is withdrawn for good; a ride already accepted at the lower price keeps it.
     */
    public View agree(char[] token, String client, boolean on) {
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            if (on) {
                jdbc.update("INSERT INTO personal_offer_consent (gate_hash,account_id,active,notice,agreed_at) VALUES (?,?,1,?,?) ON DUPLICATE KEY UPDATE "
                        + "agreed_at=IF(active=1,agreed_at,VALUES(agreed_at)),notice=IF(active=1,notice,VALUES(notice)),stopped_at=NULL,active=1",
                        gate, actor, NOTICE, sql(now));
            } else {
                jdbc.update("UPDATE personal_offer_consent SET active=0,stopped_at=GREATEST(?,agreed_at) WHERE gate_hash=? AND account_id=? AND active=1",
                        sql(now), gate, actor);
                jdbc.update("UPDATE monthly_offer SET withdrawn_at=? WHERE gate_hash=? AND account_id=? AND withdrawn_at IS NULL", sql(now), gate, actor);
            }
            return view(actor, now);
        });
    }

    private View view(String account, Instant now) {
        LocalDate month = month(now);
        Instant next = calculation(now.isBefore(calculation(month)) ? month : month.plusMonths(1));
        var since = jdbc.query("SELECT agreed_at FROM personal_offer_consent WHERE gate_hash=? AND account_id=? AND active=1",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, account);
        if (since.isEmpty()) return new View(false, null, List.of(), null, next);
        var own = PromotionService.monthly(jdbc, gate, account, now);
        Offer offer = own == null || own.ridesLeft() < 1 ? null : new Offer(own.discountXaf(), own.rides(), own.ridesLeft(), own.endsAt());
        return new View(true, since.getFirst(), List.of(summary(account, month), summary(account, month.minusMonths(1))), offer, next);
    }

    /** One month of the caller, from the rides and the seats the account keeps. */
    private Month summary(String account, LocalDate month) {
        LocalDateTime from = sql(start(month)), to = sql(start(month.plusMonths(1)));
        long[] city = jdbc.queryForObject("SELECT COUNT(*),COALESCE(SUM(r.mode='vip'),0),COALESCE(SUM(r.price_xaf-r.discount_xaf),0),"
                + "COALESCE(SUM(IF(EXISTS (SELECT 1 FROM refund_request f WHERE f.gate_hash=r.gate_hash AND f.ride_reservation_id=r.id AND f.state='approved'),0,r.discount_xaf)),0),"
                + "COALESCE(SUM((SELECT COALESCE(SUM(f.amount_xaf),0) FROM refund_request f WHERE f.gate_hash=r.gate_hash AND f.ride_reservation_id=r.id "
                + "AND f.state='approved')),0) FROM ride_reservation r WHERE r.gate_hash=? AND r.client_account_id=? AND r.state='finished' AND r.ended_at>=? AND r.ended_at<?",
                (rs, n) -> new long[] { rs.getLong(1), rs.getLong(2), rs.getLong(3), rs.getLong(4), rs.getLong(5) }, gate, account, from, to);
        long[] between = jdbc.queryForObject("SELECT COUNT(*),COALESCE(SUM(v.total_xaf-COALESCE(v.refund_xaf,0)),0),COALESCE(SUM((SELECT COALESCE(SUM(f.amount_xaf),0) "
                + "FROM refund_request f WHERE f.gate_hash=v.gate_hash AND f.voyage_reservation_id=v.id AND f.state='approved')),0) FROM voyage_reservation v "
                + "WHERE v.gate_hash=? AND v.client_account_id=? AND v.state='boarded' AND v.boarded_at>=? AND v.boarded_at<?",
                (rs, n) -> new long[] { rs.getLong(1), rs.getLong(2), rs.getLong(3) }, gate, account, from, to);
        long vip = city[1], shared = city[0] - city[1];
        return new Month(name(month), (int) city[0], (int) between[0], Math.max(0, city[2] - city[4]) + Math.max(0, between[1] - between[2]), city[3],
                city[0] == 0 ? null : vip > shared ? "vip" : "shared");
    }

    // ---- The calculation ----

    /** What a ride earned Ouimoon: the commission received, less the bonuses, the discount it paid and SasPay's fee on the price. */
    static long earned(long commissionXaf, long bonusesXaf, long discountXaf, long priceXaf, ProviderRates rates) {
        return commissionXaf - bonusesXaf - discountXaf - rates.collectCost(priceXaf);
    }

    /**
     * The offer of a person: a quarter of their usual price on each ride, to the nearest 50 F, on as many rides as {@code percent}
     * % of what they earned allows; when it does not even allow one, one ride at what it allows, down to 50 F. Null under 50 F.
     */
    static Share share(long earnedXaf, long pricesXaf, int rides, int percent) {
        if (earnedXaf <= 0 || rides < 1 || percent < 1) return null;
        long most = earnedXaf * percent / 100;
        long discount = Math.clamp((pricesXaf / rides * USUAL_PERCENT / 100 + STEP_XAF / 2) / STEP_XAF * STEP_XAF, STEP_XAF, MAX_DISCOUNT_XAF);
        if (most >= discount) return new Share(discount, (int) Math.min(MAX_RIDES, most / discount));
        long one = most / STEP_XAF * STEP_XAF;
        return one < STEP_XAF ? null : new Share(one, 1);
    }

    /** The largest share, {@link #SHARE_PERCENT} at most, that keeps the whole month within the most one offer may cost. */
    static int percent(List<Earned> people) {
        for (int percent = SHARE_PERCENT; percent > 0; percent--) {
            long all = 0;
            for (Earned one : people) {
                Share share = share(one.earnedXaf, one.pricesXaf, one.rides, percent);
                if (share != null) all += share.worthXaf();
            }
            if (all <= PromotionService.MAX_BUDGET_XAF) return percent;
        }
        return 0;
    }

    /**
     * The offers of the month {@code at} is in, once: from the rides of the month before, for the people who agreed. Written
     * waiting for the founder. To be called again and again, never inside a transaction.
     */
    public Prepared prepare(Instant at) {
        Instant now = micros(at);
        LocalDate month = month(now);
        if (now.isBefore(calculation(month)) || computed(month)) return new Prepared(false, 0, 0);
        Instant from = start(month.minusMonths(1)), to = start(month), ends = start(month.plusMonths(1));
        List<Earned> people = new ArrayList<>();
        String after = "";
        while (true) {
            var page = jdbc.queryForList("SELECT c.account_id FROM personal_offer_consent c JOIN identity_account a ON a.gate_hash=c.gate_hash AND a.id=c.account_id "
                    + "AND a.status='ACTIVE' WHERE c.gate_hash=? AND c.active=1 AND c.account_id>? ORDER BY c.account_id LIMIT " + PAGE, String.class, gate, after);
            if (!page.isEmpty()) people.addAll(earned(page, from, to));
            if (page.size() < PAGE) break;
            after = page.getLast();
        }
        int percent = percent(people);
        Map<String, Share> shares = new java.util.LinkedHashMap<>();
        long offered = 0, earned = 0, largest = 0;
        int rides = 0, most = 0, useful = 0;
        for (Earned one : people) {
            if (one.earnedXaf > 0) { earned += one.earnedXaf; useful++; }
            Share share = share(one.earnedXaf, one.pricesXaf, one.rides, percent);
            if (share == null) continue;
            shares.put(one.account, share);
            offered += share.worthXaf();
            rides += share.rides;
            most = Math.max(most, share.rides);
            largest = Math.max(largest, share.worthXaf());
        }
        long dearest = shares.values().stream().mapToLong(Share::discountXaf).max().orElse(0), total = offered, all = earned, best = largest;
        int allRides = rides, mostRides = most, earners = useful;
        try {
            transaction.executeWithoutResult(tx -> {
                String offer = shares.isEmpty() ? null : UUID.randomUUID().toString();
                if (offer != null) {
                    jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,budget_xaf,"
                            + "spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'monthly',NULL,'Remise du mois','amount',?,?,?,0,?,0,?,?,"
                            + "'pending',?,?,?)", gate, offer, dearest, dearest, mostRides, Math.max(MIN_BUDGET_XAF, total), sql(now), sql(ends), SERVER, sql(now), sql(now));
                    MoneySeals.seal(jdbc, gate, MoneySeals.Kind.OFFER_ASKED, offer);
                }
                // The key of the month: a second server stops here and writes nothing.
                jdbc.update("INSERT INTO monthly_offer_run (gate_hash,month_start,promotion_id,people,offers,rides,earned_xaf,offered_xaf,largest_xaf,share_percent,computed_at) "
                        + "VALUES (?,?,?,?,?,?,?,?,?,?,?)", gate, java.sql.Date.valueOf(month), offer, earners, shares.size(), allRides, all, total, best, percent, sql(now));
                shares.forEach((account, share) -> {
                    // Somebody who said no since they were read above gets nothing.
                    String id = UUID.randomUUID().toString();
                    int written = jdbc.update("INSERT INTO monthly_offer (gate_hash,id,promotion_id,account_id,discount_xaf,rides,created_at) "
                            + "SELECT gate_hash,?,?,account_id,?,?,? FROM personal_offer_consent WHERE gate_hash=? AND account_id=? AND active=1",
                            id, offer, share.discountXaf, share.rides, sql(now), gate, account);
                    if (written == 1) {
                        MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.MONTHLY_OFFER, id, offer, account, Long.toString(share.discountXaf), Integer.toString(share.rides));
                    }
                });
            });
        } catch (DuplicateKeyException already) {
            return new Prepared(false, 0, 0);
        }
        return new Prepared(true, shares.size(), total);
    }

    private boolean computed(LocalDate month) {
        return !jdbc.queryForList("SELECT 1 FROM monthly_offer_run WHERE gate_hash=? AND month_start=?", Integer.class, gate, java.sql.Date.valueOf(month)).isEmpty();
    }

    /** What each of these people earned Ouimoon between two instants; one row each, even without any ride. */
    private List<Earned> earned(List<String> accounts, Instant from, Instant to) {
        record Ride(String id, String account, long price, long discount, long bonuses, long commission) { }
        Object[] arguments = new Object[accounts.size() + 4];
        arguments[0] = Ledger.REVENUE;
        arguments[1] = gate;
        for (int i = 0; i < accounts.size(); i++) arguments[i + 2] = accounts.get(i);
        arguments[accounts.size() + 2] = sql(from);
        arguments[accounts.size() + 3] = sql(to);
        // The commission is the one the ledger received, never more than the ride's own, which its seal covers; a ride whose money has
        // not moved yet, or never did, has none.
        var rides = jdbc.query("SELECT r.id,r.client_account_id,r.price_xaf,r.discount_xaf,r.client_referrer_bonus_xaf+r.driver_referrer_bonus_xaf,"
                + "LEAST(r.commission_xaf,(SELECT COALESCE(SUM(l.amount_xaf),0) FROM ledger_entry l WHERE l.gate_hash=r.gate_hash AND l.journal=CONCAT('release:hold:ride:',r.id) AND l.credit_account=?)) "
                + "FROM ride_reservation r WHERE r.gate_hash=? AND r.client_account_id IN (" + String.join(",", java.util.Collections.nCopies(accounts.size(), "?")) + ") "
                + "AND r.state='finished' AND r.ended_at>=? AND r.ended_at<? "
                + "AND NOT EXISTS (SELECT 1 FROM refund_request f WHERE f.gate_hash=r.gate_hash AND f.ride_reservation_id=r.id AND f.state<>'rejected') "
                + "AND NOT EXISTS (SELECT 1 FROM incident i WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND i.state<>'decided')",
                (rs, n) -> new Ride(rs.getString(1), rs.getString(2), rs.getLong(3), rs.getLong(4), rs.getLong(5), rs.getLong(6)), arguments);
        Set<String> genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.RIDE, rides.stream().map(Ride::id).toList());
        Map<String, long[]> sums = new HashMap<>();
        ProviderRates rates = RatesInForce.of(jdbc, gate, provider);
        for (Ride ride : rides) {
            if (ride.commission <= 0 || !genuine.contains(ride.id)) continue;
            long[] sum = sums.computeIfAbsent(ride.account, one -> new long[3]);
            sum[0] += earned(ride.commission, ride.bonuses, ride.discount, ride.price, rates);
            sum[1] += ride.price;
            sum[2]++;
        }
        return accounts.stream().map(account -> {
            long[] sum = sums.getOrDefault(account, new long[3]);
            return new Earned(account, sum[0], sum[1], (int) sum[2]);
        }).toList();
    }

    /**
     * What is over: an offer nobody answered ends with its month; the rows of people who never used theirs go once it is over,
     * refused, stopped or withdrawn. A row used stays: it says what that person was given, with the history of the money.
     */
    public void sweep(Instant at) {
        Instant now = micros(at);
        jdbc.update("UPDATE promotion SET state='ended',updated_at=? WHERE gate_hash=? AND kind='monthly' AND state='pending' AND ends_at<=?", sql(now), gate, sql(now));
        LocalDateTime settled = sql(now.minusSeconds(SETTLED_SECONDS));
        // Read first, without a lock: nothing new can be reserved on any of them for an hour, and no ride ever waits for this.
        var over = jdbc.queryForList("SELECT m.id FROM monthly_offer m JOIN promotion p ON p.gate_hash=m.gate_hash AND p.id=m.promotion_id WHERE m.gate_hash=? "
                + "AND (m.withdrawn_at<? OR p.ends_at<? OR (p.state IN ('refused','ended') AND p.updated_at<?)) AND NOT EXISTS (SELECT 1 FROM promotion_use u "
                + "WHERE u.gate_hash=m.gate_hash AND u.promotion_id=m.promotion_id AND u.account_id=m.account_id AND u.state IN ('reserved','used')) LIMIT 5000",
                String.class, gate, settled, settled, settled);
        jdbc.batchUpdate("DELETE FROM monthly_offer WHERE gate_hash=? AND id=?", over, PAGE, (statement, id) -> {
            statement.setString(1, gate);
            statement.setString(2, id);
        });
    }

    // ---- The team ----

    /** The last twelve months, for those who create or accept offers; totals only. */
    public Overview overview(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            if (!context.allows(AdminFunction.PROMOTIONS) && !context.allows(AdminFunction.PROMOTION_APPROVAL)) {
                return new Out<Overview>(null, AdminException.Code.NOT_AUTHORIZED);
            }
            Instant now = micros(session.serverTime());
            LocalDate month = month(now);
            Integer agreed = jdbc.queryForObject("SELECT COUNT(*) FROM personal_offer_consent c JOIN identity_account a ON a.gate_hash=c.gate_hash AND a.id=c.account_id "
                    + "AND a.status='ACTIVE' WHERE c.gate_hash=? AND c.active=1", Integer.class, gate);
            return new Out<>(new Overview(agreed == null ? 0 : agreed, calculation(now.isBefore(calculation(month)) ? month : month.plusMonths(1)),
                    campaigns(null, now, context)), null);
        }, code -> new Out<Overview>(null, code)));
    }

    /**
     * The answer about the month's budget: accept, refuse, or stop once accepted. The founder's, or of whoever he gave
     * DIRECTION to (K106); nobody else's, whatever their functions. The same answer again changes nothing. Figures changed by hand since the calculation can only be refused.
     */
    public Campaign decide(char[] token, String client, char[] adminToken, UUID id, String decision) {
        if (id == null || decision == null || !DECISIONS.contains(decision)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            if (!context.allows(AdminFunction.DIRECTION)) return new Out<Campaign>(null, AdminException.Code.SUPER_ADMIN_ONLY);
            Instant now = micros(session.serverTime());
            String offer = id.toString(), actor = context.accountId().toString();
            var rows = jdbc.query("SELECT state,ends_at FROM promotion WHERE gate_hash=? AND id=? AND kind='monthly' FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)) }, gate, offer);
            if (rows.isEmpty()) return new Out<Campaign>(null, AdminException.Code.NOT_FOUND);
            String state = (String) rows.getFirst()[0], next = switch (decision) { case "accept" -> "active"; case "refuse" -> "refused"; default -> "ended"; };
            if (!state.equals(next)) {
                boolean waits = "pending".equals(state);
                if ("stop".equals(decision) ? !"active".equals(state) : !waits) {
                    return new Out<Campaign>(null, waits ? AdminException.Code.INVALID_REQUEST : AdminException.Code.ALREADY_DECIDED);
                }
                if ("accept".equals(decision) && (!((Instant) rows.getFirst()[1]).isAfter(now)
                        || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER_ASKED, offer))) {
                    return new Out<Campaign>(null, AdminException.Code.INVALID_REQUEST);
                }
                if (waits) jdbc.update("UPDATE promotion SET state=?,decided_by=?,decided_at=?,updated_at=? WHERE gate_hash=? AND id=?", next, actor, sql(now), sql(now), gate, offer);
                else jdbc.update("UPDATE promotion SET state=?,updated_at=? WHERE gate_hash=? AND id=?", next, sql(now), gate, offer);
                if ("accept".equals(decision)) {
                    MoneySeals.seal(jdbc, gate, MoneySeals.Kind.OFFER, offer);
                    takeBack(offer, now);
                }
                String event = switch (decision) { case "accept" -> "ACCEPTED"; case "refuse" -> "REFUSED"; default -> "STOPPED"; };
                jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                        sql(now), "MONTHLY_OFFER_" + event, actor, context.scope(AdminFunction.DIRECTION), "promotion", offer, "MONTHLY_OFFER", event, context.adminSessionId().toString());
            }
            return new Out<>(campaigns(offer, now, context).getFirst(), null);
        }, code -> new Out<Campaign>(null, code)));
    }

    /**
     * A ride refunded or reported between the calculation and the founder's answer: whoever was offered more than their share of
     * what is left gets nothing. Nobody has seen their offer yet.
     */
    private void takeBack(String offer, Instant now) {
        LocalDate month = jdbc.queryForObject("SELECT month_start FROM monthly_offer_run WHERE gate_hash=? AND promotion_id=?", java.sql.Date.class, gate, offer).toLocalDate();
        Map<String, Long> worth = new java.util.TreeMap<>();
        jdbc.query("SELECT account_id,discount_xaf*rides FROM monthly_offer WHERE gate_hash=? AND promotion_id=? AND withdrawn_at IS NULL",
                (org.springframework.jdbc.core.RowCallbackHandler) rs -> worth.put(rs.getString(1), rs.getLong(2)), gate, offer);
        List<String> accounts = List.copyOf(worth.keySet());
        for (int first = 0; first < accounts.size(); first += PAGE) {
            var page = accounts.subList(first, Math.min(accounts.size(), first + PAGE));
            for (Earned one : earned(page, start(month.minusMonths(1)), start(month))) {
                if (worth.get(one.account) * 100 <= Math.max(0, one.earnedXaf) * SHARE_PERCENT) continue;
                jdbc.update("UPDATE monthly_offer SET withdrawn_at=? WHERE gate_hash=? AND promotion_id=? AND account_id=?", sql(now), gate, offer, one.account);
            }
        }
    }

    private List<Campaign> campaigns(String offer, Instant now, PersistentAdminService.AdminContext context) {
        boolean decides = context.allows(AdminFunction.DIRECTION);
        return jdbc.query("SELECT r.*,p.state,p.spent_xaf,p.ends_at,p.decided_at,(SELECT COUNT(*) FROM promotion_use u WHERE u.gate_hash=r.gate_hash "
                + "AND u.promotion_id=r.promotion_id AND u.state IN ('reserved','used')) AS uses FROM monthly_offer_run r LEFT JOIN promotion p ON p.gate_hash=r.gate_hash "
                + "AND p.id=r.promotion_id WHERE r.gate_hash=? AND (? IS NULL OR r.promotion_id=?) ORDER BY r.month_start DESC LIMIT " + MONTHS_SHOWN, (rs, n) -> {
            LocalDate month = rs.getDate("month_start").toLocalDate();
            String id = rs.getString("promotion_id"), state = rs.getString("state");
            LocalDateTime decided = rs.getObject("decided_at", LocalDateTime.class);
            Instant ends = start(month.plusMonths(1));
            return new Campaign(name(month), name(month.minusMonths(1)), id == null ? null : UUID.fromString(id), id == null ? "none" : state, rs.getInt("people"),
                    rs.getInt("offers"), rs.getInt("rides"), rs.getLong("earned_xaf"), rs.getInt("share_percent"), rs.getLong("offered_xaf"), rs.getLong("largest_xaf"),
                    rs.getLong("spent_xaf"), rs.getInt("uses"), ends, instant(rs.getObject("computed_at", LocalDateTime.class)), decided == null ? null : instant(decided),
                    decides && "pending".equals(state) && ends.isAfter(now));
        }, gate, offer, offer);
    }

    // ---- Time ----

    private static LocalDate month(Instant at) { return at.atZone(DOUALA).toLocalDate().withDayOfMonth(1); }
    private static Instant start(LocalDate month) { return month.atStartOfDay(DOUALA).toInstant(); }
    private static Instant calculation(LocalDate month) { return month.atTime(READY).atZone(DOUALA).toInstant(); }
    private static String name(LocalDate month) { return month.toString().substring(0, 7); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "MonthlyOffers[REDACTED]"; }
}
