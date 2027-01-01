package com.waka.finance;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K43 (founder, 4 December 2026): launch offers on city rides, managed by the PROMOTIONS function. Two kinds: a code
 * the client types ("code") and a discount on the first rides of a new client ("first_rides"). Ouimoon pays the
 * discount: when the client pays, the ledger account {@link #ACCOUNT} completes the hold up to the full price, so the
 * driver's share and the commission are exactly those of a ride without an offer. Every amount is decided here, on
 * the server; the client never sends a discount.
 *
 * A discount is reserved when the driver accepts (the budget is counted at once, under the offer's lock), used when
 * the ride is finished and released by any other ending (cancelled, expired, client absent), which gives it back to
 * the budget. At most one offer per ride: the largest discount the client is entitled to.
 *
 * Founder, 16 December 2026 (« moi ou le chef des finance ou l'admin adjoint »): an offer created by anyone but the super
 * administrator stays « pending », usable by nobody, until a second person who holds PROMOTION_APPROVAL accepts it. Nobody
 * accepts their own, and nothing of an offer can be changed after it was accepted: only paused, resumed or ended.
 *
 * K88 (founder, 22 December 2026): the offer of a month (kind « monthly ») is made and decided in {@link MonthlyOffers}. Here
 * it is an offer like the others, except that each person has their own amount and number of rides, on a sealed row, and only
 * while they agree to « Mes offres sur mesure ». The other routes never show it nor change it: the installed apps and the
 * administration refuse a kind they do not know.
 *
 * K117 (founder, 31 December 2026): an offer for those who gave their sponsor's code (kind « referred »), on their first rides
 * in town. None exists until the team starts one in the administration. A fixed amount only, and only to somebody whose
 * sponsor is kept under its seal ({@link MoneySeals.Kind#REFERRER}).
 */
public final class PromotionService {
    /** Ledger account that pays the discounts; its balance is minus what the offers cost so far. */
    public static final String ACCOUNT = "waka:promotions";
    /** What the client pays at least, whatever the offer (a payment of zero cannot go through the provider). */
    public static final long MIN_TO_PAY_XAF = 100;
    public static final Pattern CODE = Pattern.compile("[A-Z0-9]{4,20}");
    public static final int MAX_FAILED_CODES = 5;
    /** The most one offer may cost Ouimoon (founder, 16 December 2026: 500 000 F; it was 100 million). */
    public static final long MAX_BUDGET_XAF = 500_000;
    /** The offers one person may have waiting for an agreement, so that the approvers are never flooded. */
    static final int MAX_PENDING = 5;
    static final Duration CODE_WINDOW = Duration.ofHours(24);
    static final Duration LONGEST = Duration.ofDays(366);
    /** For those who gave their sponsor's code (K117). */
    static final String REFERRED = "referred";
    private static final Set<String> KINDS = Set.of("code", "first_rides", REFERRED), DISCOUNTS = Set.of("percent", "amount");
    private static final Pattern LABEL = Pattern.compile("[\\p{L}\\p{N} '’,.!%+()-]{3,80}");

    /**
     * What the administration sees of an offer. {@code uses} counts the discounts reserved or used. {@code createdBy} and
     * {@code decidedBy} are posts (« Marketing », « Fondateur »), never a name; {@code mayDecide} is true for a person who
     * may accept or refuse it now.
     */
    public record PromotionView(UUID id, String kind, String code, String label, String discountKind, int discountValue,
            int maxDiscountXaf, int ridesPerClient, Integer maxUses, long budgetXaf, long spentXaf, int uses, Instant startsAt,
            Instant endsAt, String state, Instant createdAt, String createdBy, String decidedBy, Instant decidedAt, boolean mayDecide) { }
    /** Told after the commit: an offer waits for an agreement, or somebody accepted or refused it. */
    public interface Notices {
        void waiting(PromotionView offer, UUID creator);
        void decided(PromotionView offer, UUID creator, UUID decider);
        Notices NONE = new Notices() {
            @Override public void waiting(PromotionView offer, UUID creator) { }
            @Override public void decided(PromotionView offer, UUID creator, UUID decider) { }
        };
    }
    /** A new offer, as typed in the administration; {@code id} is chosen by the page so that a repeat creates nothing. */
    public record Draft(UUID id, String kind, String code, String label, String discountKind, int discountValue,
            int maxDiscountXaf, int ridesPerClient, Integer maxUses, long budgetXaf, Instant startsAt, Instant endsAt) { }
    /** What a client sees of an offer he may use: never the budget, the code of others or who created it. */
    public record OfferView(UUID id, String kind, String label, String discountKind, int discountValue, int maxDiscountXaf,
            int ridesLeft, Instant endsAt) { }
    public record ClaimView(OfferView offer, boolean created) { }
    /** The discount reserved for one ride. */
    public record Applied(UUID promotionId, long discountXaf) { }

    private record Out<T>(T value, AdminException.Code refusal) { }
    private record Got<T>(T value, PromotionException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final AdminTeam team;
    private final Notices notices;

    public PromotionService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc) {
        this(sessions, admin, jdbc, null, Notices.NONE);
    }

    /** {@code team} names the posts of those who created or decided (null: not named); {@code notices} tells them by e-mail. */
    public PromotionService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, AdminTeam team, Notices notices) {
        this.team = team;
        this.notices = Objects.requireNonNull(notices);
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("PROMOTION_MISMATCH");
        gate = sessions.identityGateHash();
    }

    // ---- Administration (PROMOTIONS, and PROMOTION_APPROVAL to accept or refuse) ----

    /** The 100 latest offers, those waiting for an agreement first, then newest first. */
    public List<PromotionView> list(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> !sees(context)
                ? new Out<List<PromotionView>>(null, AdminException.Code.NOT_AUTHORIZED)
                : new Out<>(latest(context), null),
                code -> new Out<List<PromotionView>>(null, code)));
    }

    private List<PromotionView> latest(PersistentAdminService.AdminContext context) {
        record Row(String id, String creator, String decider) { }
        var rows = jdbc.query("SELECT id,created_by,decided_by FROM promotion WHERE gate_hash=? AND kind<>'monthly' ORDER BY state='pending' DESC,created_at DESC LIMIT 100",
                (rs, n) -> new Row(rs.getString(1), rs.getString(2), rs.getString(3)), gate);
        var people = new java.util.HashSet<String>();
        rows.forEach(row -> { people.add(row.creator); if (row.decider != null) people.add(row.decider); });
        var posts = posts(people);
        return rows.stream().map(row -> view(row.id, context, posts)).toList();
    }

    private java.util.Map<String, String> posts(java.util.Collection<String> people) {
        return team == null ? java.util.Map.of() : team.postLabels(people);
    }

    private static boolean sees(PersistentAdminService.AdminContext context) {
        return context.allows(AdminFunction.PROMOTIONS) || context.allows(AdminFunction.PROMOTION_APPROVAL);
    }

    /**
     * Creates an offer. The super administrator's is active at once (or at its start); anyone else's waits for a second
     * person. Every bound is checked here: a percentage of 1 to 100, an amount of 50 to 50 000 F, a ceiling per ride, 1 to
     * 10 rides per client, a budget of 1 000 to {@value #MAX_BUDGET_XAF} F and a period of at most a year ending in the
     * future. The same {@code id} again returns the offer already created.
     */
    public PromotionView create(char[] token, String client, char[] adminToken, Draft draft) {
        Draft d = valid(draft);
        UUID[] waiting = { null };
        PromotionView created = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PROMOTIONS, (session, context) -> {
            Instant now = micros(session.serverTime());
            String actor = context.accountId().toString();
            boolean alone = context.allows(AdminFunction.HABILITATIONS);
            var existing = jdbc.query("SELECT created_by FROM promotion WHERE gate_hash=? AND id=?", (rs, n) -> rs.getString(1), gate, d.id().toString());
            if (!existing.isEmpty()) {
                return existing.getFirst().equals(actor) ? new Out<>(view(d.id().toString(), context), null)
                        : new Out<PromotionView>(null, AdminException.Code.INVALID_REQUEST);
            }
            if (!alone) {
                Integer pending = jdbc.queryForObject("SELECT COUNT(*) FROM promotion WHERE gate_hash=? AND created_by=? AND state='pending'",
                        Integer.class, gate, actor);
                if (pending != null && pending >= MAX_PENDING) return new Out<PromotionView>(null, AdminException.Code.TOO_MANY_REQUESTS);
            }
            Instant starts = d.startsAt() == null || d.startsAt().isBefore(now) ? now : micros(d.startsAt());
            Instant ends = micros(d.endsAt());
            if (!ends.isAfter(now) || !ends.isAfter(starts) || ends.isAfter(now.plus(LONGEST))) {
                return new Out<PromotionView>(null, AdminException.Code.INVALID_REQUEST);
            }
            if (d.code() != null) {
                Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM promotion WHERE gate_hash=? AND code=?", Integer.class, gate, d.code());
                if (taken != null && taken > 0) return new Out<PromotionView>(null, AdminException.Code.CODE_TAKEN);
            }
            int cap = "amount".equals(d.discountKind()) ? d.discountValue() : d.maxDiscountXaf();
            jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,"
                    + "max_uses,budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at,decided_by,decided_at) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?,0,?,?,?,?,?,?,?,?)",
                    gate, d.id().toString(), d.kind(), d.code(), d.label(), d.discountKind(), d.discountValue(), cap, d.ridesPerClient(),
                    REFERRED.equals(d.kind()) ? Integer.valueOf(0) : d.maxUses(), d.budgetXaf(), sql(starts), sql(ends), alone ? "active" : "pending", actor, sql(now), sql(now),
                    alone ? actor : null, alone ? sql(now) : null);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.OFFER_ASKED, d.id().toString());
            if (alone) MoneySeals.seal(jdbc, gate, MoneySeals.Kind.OFFER, d.id().toString());
            audit(now, context, "PROMOTION_CREATED", d.id(), d.kind().toUpperCase(Locale.ROOT) + (alone ? "" : "_PENDING"));
            if (!alone) waiting[0] = context.accountId();
            return new Out<>(view(d.id().toString(), context), null);
        }, code -> new Out<PromotionView>(null, code)));
        if (waiting[0] != null) notices.waiting(created, waiting[0]);
        return created;
    }

    /**
     * The second person's answer to an offer that waits: the super administrator, the chief of finances or the deputy
     * (PROMOTION_APPROVAL), never the person who created it. An accepted offer starts at once, or at its start; a refused
     * one is closed for good. The same answer again changes nothing.
     */
    public PromotionView decide(char[] token, String client, char[] adminToken, UUID id, boolean accept) {
        if (id == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        UUID[] told = { null, null };
        PromotionView decided = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PROMOTION_APPROVAL, (session, context) -> {
            var rows = jdbc.query("SELECT state,created_by,decided_by,ends_at,budget_xaf FROM promotion WHERE gate_hash=? AND id=? AND kind<>'monthly' FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)), rs.getLong(5) },
                    gate, id.toString());
            if (rows.isEmpty()) return new Out<PromotionView>(null, AdminException.Code.NOT_FOUND);
            Object[] row = rows.getFirst();
            String actor = context.accountId().toString(), next = accept ? "active" : "refused";
            if (actor.equals(row[1])) return new Out<PromotionView>(null, AdminException.Code.SELF_GRANT_FORBIDDEN);
            if (next.equals(row[0]) && actor.equals(row[2])) return new Out<>(view(id.toString(), context), null);
            Instant now = micros(session.serverTime());
            if (!"pending".equals(row[0])) return new Out<PromotionView>(null, AdminException.Code.ALREADY_DECIDED);
            // Too late, a budget no longer allowed, or figures changed by hand since it was asked for: it can only be refused.
            if (accept && (!((Instant) row[3]).isAfter(now) || (Long) row[4] > MAX_BUDGET_XAF
                    || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER_ASKED, id.toString()))) {
                return new Out<PromotionView>(null, AdminException.Code.INVALID_REQUEST);
            }
            jdbc.update("UPDATE promotion SET state=?,decided_by=?,decided_at=?,updated_at=? WHERE gate_hash=? AND id=? AND state='pending'",
                    next, actor, sql(now), sql(now), gate, id.toString());
            if (accept) MoneySeals.seal(jdbc, gate, MoneySeals.Kind.OFFER, id.toString());
            audit(now, context, accept ? "PROMOTION_ACCEPTED" : "PROMOTION_REFUSED", id, accept ? "ACCEPT" : "REFUSE");
            told[0] = UUID.fromString((String) row[1]);
            told[1] = context.accountId();
            return new Out<>(view(id.toString(), context), null);
        }, code -> new Out<PromotionView>(null, code)));
        if (told[0] != null) notices.decided(decided, told[0], told[1]);
        return decided;
    }

    /**
     * {@code pause} stops new discounts (those already reserved stay), {@code resume} starts them again, {@code end}
     * closes the offer for good. Asking for the state it is already in changes nothing. An offer that waits for an
     * agreement can only be ended (withdrawn): never resumed, which would start it without a second person.
     */
    public PromotionView change(char[] token, String client, char[] adminToken, UUID id, String action) {
        if (id == null || !Set.of("pause", "resume", "end").contains(action)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.PROMOTIONS, (session, context) -> {
            var rows = jdbc.query("SELECT state FROM promotion WHERE gate_hash=? AND id=? AND kind<>'monthly' FOR UPDATE", (rs, n) -> rs.getString(1), gate, id.toString());
            if (rows.isEmpty()) return new Out<PromotionView>(null, AdminException.Code.NOT_FOUND);
            String state = rows.getFirst(), next = switch (action) { case "pause" -> "paused"; case "resume" -> "active"; default -> "ended"; };
            if (state.equals(next)) return new Out<>(view(id.toString(), context), null);
            String from = switch (action) { case "pause" -> "active"; case "resume" -> "paused"; default -> null; };
            if (from != null ? !from.equals(state) : !Set.of("pending", "active", "paused").contains(state)) {
                return new Out<PromotionView>(null, AdminException.Code.INVALID_REQUEST);
            }
            Instant now = micros(session.serverTime());
            jdbc.update("UPDATE promotion SET state=?,updated_at=? WHERE gate_hash=? AND id=?", next, sql(now), gate, id.toString());
            audit(now, context, "PROMOTION_" + next.toUpperCase(Locale.ROOT), id, action.toUpperCase(Locale.ROOT));
            return new Out<>(view(id.toString(), context), null);
        }, code -> new Out<PromotionView>(null, code)));
    }

    // ---- Client ----

    /**
     * The offers this account may use on its next rides, largest first. {@code referred}: the app knows the offer of those who
     * gave their sponsor's code; the installed ones refuse a kind they do not know, and are not told of it. The discount is the
     * same for both.
     */
    public List<OfferView> offers(char[] token, String client, boolean referred) {
        return got(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            List<OfferView> found = new ArrayList<>();
            for (Candidate c : candidates(jdbc, gate, actor, now, false)) {
                if (!MONTHLY.equals(c.kind) && (referred || !REFERRED.equals(c.kind))) found.add(offer(c, actor));
            }
            found.sort((a, b) -> Integer.compare(b.maxDiscountXaf(), a.maxDiscountXaf()));
            return new Got<>(List.copyOf(found), null);
        }));
    }

    /**
     * The client types a code. A code unknown, paused, ended, out of budget or already used up gets the same answer, and
     * counts as a wrong code: after five in 24 hours the account must wait. The same code again changes nothing.
     */
    public ClaimView claim(char[] token, String client, String typed) {
        String code = typed == null ? null : typed.trim().toUpperCase(Locale.ROOT);
        if (code == null || !CODE.matcher(code).matches()) throw new PromotionException(PromotionException.Code.INVALID_REQUEST);
        return got(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            Integer failures = jdbc.queryForObject("SELECT COUNT(*) FROM promotion_code_failure WHERE gate_hash=? AND account_id=? AND failed_at>?",
                    Integer.class, gate, actor, sql(now.minus(CODE_WINDOW)));
            if (failures != null && failures >= MAX_FAILED_CODES) return new Got<ClaimView>(null, PromotionException.Code.TOO_MANY_ATTEMPTS);
            var ids = jdbc.query("SELECT id FROM promotion WHERE gate_hash=? AND kind='code' AND code=?", (rs, n) -> rs.getString(1), gate, code);
            Candidate usable = ids.isEmpty() ? null : candidates(jdbc, gate, actor, now, true).stream()
                    .filter(c -> c.id.equals(ids.getFirst())).findFirst().orElse(null);
            if (usable == null) {
                jdbc.update("INSERT INTO promotion_code_failure (gate_hash,account_id,failed_at) VALUES (?,?,?)", gate, actor, sql(now));
                return new Got<ClaimView>(null, PromotionException.Code.CODE_NOT_RECOGNIZED);
            }
            int inserted = jdbc.update("INSERT IGNORE INTO promotion_claim (gate_hash,promotion_id,account_id,claimed_at) VALUES (?,?,?,?)",
                    gate, usable.id, actor, sql(now));
            return new Got<>(new ClaimView(offer(usable, actor), inserted == 1), null);
        }));
    }

    // ---- Rides (called inside the ride's transaction) ----

    /**
     * Reserves the largest discount this client is entitled to on a ride of {@code priceXaf}, or returns null. The
     * offer's row is locked, so two rides never spend the same budget; the client always pays at least
     * {@link #MIN_TO_PAY_XAF}.
     */
    public static Applied reserveLocked(JdbcTemplate jdbc, String gate, String clientAccount, String rideId, long priceXaf, Instant now) {
        if (priceXaf <= MIN_TO_PAY_XAF) return null;
        Candidate best = null;
        long bestDiscount = 0;
        for (Candidate c : candidates(jdbc, gate, clientAccount, now, false)) {
            long d = discount(c, priceXaf);
            if (d > bestDiscount) { best = c; bestDiscount = d; }
        }
        if (best == null) return null;
        // Under the lock, the offer is read again: another ride may have spent its budget meanwhile.
        String id = best.id;
        Candidate locked = own(jdbc, gate, jdbc.query("SELECT * FROM promotion WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> candidate(rs), gate, id).getFirst(),
                clientAccount, true);
        if (locked == null || !usable(jdbc, gate, locked, clientAccount, now, false) || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER, id)) return null;
        long discount = discount(locked, priceXaf);
        if (discount <= 0) return null;
        jdbc.update("INSERT INTO promotion_use (gate_hash,ride_id,promotion_id,account_id,discount_xaf,state,created_at,updated_at) VALUES (?,?,?,?,?,'reserved',?,?)",
                gate, rideId, id, clientAccount, discount, sql(now), sql(now));
        jdbc.update("UPDATE promotion SET spent_xaf=spent_xaf+? WHERE gate_hash=? AND id=?", discount, gate, id);
        return new Applied(UUID.fromString(id), discount);
    }

    /**
     * Whether Ouimoon may pay this discount: all the offers together never cost more than the budgets decided by the team,
     * nor give one client more rides than they allow, whatever the counters of the offers say (those can be changed by hand).
     * What was spent, and the rides this client already had with a discount, are read in the ledger. The offer of a month
     * allows the rides of the client's own row, withdrawn or not: a ride accepted before keeps its price.
     */
    static boolean covers(JdbcTemplate jdbc, String gate, String clientAccount, long discount) {
        if (discount <= 0) return true;
        var offers = new java.util.HashMap<String, long[]>();
        jdbc.query("SELECT id,budget_xaf,IF(kind='monthly',0,rides_per_client) FROM promotion WHERE gate_hash=? AND state NOT IN ('pending','refused')",
                rs -> { offers.put(rs.getString(1), new long[] { rs.getLong(2), rs.getLong(3) }); }, gate);
        long budget = 0, rides = 0;
        var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER, offers.keySet());
        for (String id : genuine) {
            budget += offers.get(id)[0];
            rides += offers.get(id)[1];
        }
        var months = new java.util.HashMap<String, Object[]>();
        jdbc.query("SELECT m.id,m.promotion_id,m.rides FROM monthly_offer m JOIN promotion p ON p.gate_hash=m.gate_hash AND p.id=m.promotion_id AND p.kind='monthly' "
                + "WHERE m.gate_hash=? AND m.account_id=?", rs -> { months.put(rs.getString(1), new Object[] { rs.getString(2), rs.getLong(3) }); }, gate, clientAccount);
        for (String id : MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.MONTHLY_OFFER, months.keySet())) {
            if (genuine.contains((String) months.get(id)[0])) rides += (Long) months.get(id)[1];
        }
        return discount - Ledger.spendable(jdbc, gate, ACCOUNT) <= budget && discounted(jdbc, gate, clientAccount) < rides;
    }
    /** The rides this client paid with a discount, but those whose discount went back to Ouimoon. */
    private static long discounted(JdbcTemplate jdbc, String gate, String clientAccount) {
        return jdbc.queryForList("SELECT DISTINCT o.credit_account FROM ledger_entry p JOIN ledger_entry o ON o.gate_hash=p.gate_hash AND o.journal=p.journal "
                + "AND o.credit_account=p.credit_account AND o.debit_account=? WHERE p.gate_hash=? AND p.debit_account IN (?,?) AND p.credit_account LIKE 'hold:ride:%'",
                String.class, ACCOUNT, gate, Ledger.account(clientAccount), Ledger.earnings(clientAccount)).stream()
                .filter(hold -> Ledger.lines(jdbc, gate, "release:" + hold).stream().noneMatch(line -> ACCOUNT.equals(line.credit()))).count();
    }

    /** The ride is finished: its discount is spent for good. */
    public static void usedLocked(JdbcTemplate jdbc, String gate, String rideId, Instant now) {
        jdbc.update("UPDATE promotion_use SET state='used',updated_at=? WHERE gate_hash=? AND ride_id=? AND state='reserved'", sql(now), gate, rideId);
    }

    /** The ride ended otherwise: its discount goes back to the offer's budget. Safe to repeat. */
    public static void releaseLocked(JdbcTemplate jdbc, String gate, String rideId, Instant now) {
        var rows = jdbc.query("SELECT promotion_id,discount_xaf FROM promotion_use WHERE gate_hash=? AND ride_id=? AND state='reserved' FOR UPDATE",
                (rs, n) -> new Object[] { rs.getString(1), rs.getLong(2) }, gate, rideId);
        if (rows.isEmpty()) return;
        jdbc.query("SELECT id FROM promotion WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, rows.getFirst()[0]);
        jdbc.update("UPDATE promotion_use SET state='released',updated_at=? WHERE gate_hash=? AND ride_id=?", sql(now), gate, rideId);
        jdbc.update("UPDATE promotion SET spent_xaf=spent_xaf-? WHERE gate_hash=? AND id=?", rows.getFirst()[1], gate, rows.getFirst()[0]);
    }

    // ---- The offer of a month ----

    static final String MONTHLY = "monthly";
    /** What this person may still use of the month's offer. */
    public record Monthly(UUID promotionId, long discountXaf, int rides, int ridesLeft, Instant endsAt) { }

    /** The month's offer of this account, once accepted by the founder and while there is a ride left to use; null otherwise. */
    public static Monthly monthly(JdbcTemplate jdbc, String gate, String account, Instant now) {
        return candidates(jdbc, gate, account, now, false).stream().filter(c -> MONTHLY.equals(c.kind)).findFirst()
                .map(c -> new Monthly(UUID.fromString(c.id), c.discountValue, c.ridesPerClient, c.ridesPerClient - uses(jdbc, gate, c.id, account), c.endsAt))
                .orElse(null);
    }

    /**
     * An offer as this account has it. For the offer of a month: the amount and the rides of the person's own row, genuine,
     * not withdrawn, within those of the offer, and while they agree; null without all of it. {@code locked}: read as it is
     * now and held until the ride is written, so that nobody stops it in between.
     */
    private static Candidate own(JdbcTemplate jdbc, String gate, Candidate c, String account, boolean locked) {
        if (!MONTHLY.equals(c.kind)) return c;
        record Own(String id, int discount, int rides) { }
        var rows = jdbc.query("SELECT m.id,m.discount_xaf,m.rides FROM monthly_offer m JOIN personal_offer_consent k ON k.gate_hash=m.gate_hash "
                + "AND k.account_id=m.account_id AND k.active=1 WHERE m.gate_hash=? AND m.promotion_id=? AND m.account_id=? AND m.withdrawn_at IS NULL"
                + (locked ? " FOR SHARE" : ""), (rs, n) -> new Own(rs.getString(1), rs.getInt(2), rs.getInt(3)), gate, c.id, account);
        if (rows.isEmpty()) return null;
        Own own = rows.getFirst();
        if (own.discount > c.maxDiscountXaf || own.rides > c.ridesPerClient || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.MONTHLY_OFFER, own.id)) return null;
        return new Candidate(c.id, c.kind, c.label, "amount", own.discount, own.discount, own.rides, c.maxUses, c.budgetXaf, c.spentXaf, c.startsAt, c.endsAt, c.state);
    }

    // ---- The offer of those who gave their sponsor's code ----

    /** What somebody who gives their sponsor's code today gets: {@code discountXaf} less on each of {@code rides} first rides. */
    public record Referred(int discountXaf, int rides, Instant endsAt) { }

    /**
     * The offer to announce to those who could still give a code, the largest first; null when none runs. An offer whose budget
     * no longer covers one whole person is not announced any more: nobody is promised what is nearly spent.
     */
    public static Referred referred(JdbcTemplate jdbc, String gate, Instant now) {
        var running = jdbc.query("SELECT * FROM promotion WHERE gate_hash=? AND kind=? AND state='active' AND starts_at<=? AND ends_at>? "
                + "AND budget_xaf-spent_xaf>=discount_value*rides_per_client ORDER BY discount_value DESC,created_at LIMIT 50",
                (rs, n) -> candidate(rs), gate, REFERRED, sql(now), sql(now));
        var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER, running.stream().map(Candidate::id).toList());
        return running.stream().filter(c -> genuine.contains(c.id)).findFirst()
                .map(c -> new Referred(c.discountValue, c.ridesPerClient, c.endsAt)).orElse(null);
    }

    /** K119: a sponsor the founder gave is no code given by the person, so it opens no discount. */
    private static boolean hasSponsor(JdbcTemplate jdbc, String gate, String account) {
        Integer links = jdbc.queryForObject("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND account_id=? AND source='self_service'", Integer.class, gate, account);
        return links != null && links == 1 && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.REFERRER, account);
    }

    // ---- Rules ----

    private record Candidate(String id, String kind, String label, String discountKind, int discountValue, int maxDiscountXaf,
            int ridesPerClient, Integer maxUses, long budgetXaf, long spentXaf, Instant startsAt, Instant endsAt, String state) { }

    private static Candidate candidate(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Candidate(rs.getString("id"), rs.getString("kind"), rs.getString("label"), rs.getString("discount_kind"),
                rs.getInt("discount_value"), rs.getInt("max_discount_xaf"), rs.getInt("rides_per_client"), rs.getObject("max_uses", Integer.class),
                rs.getLong("budget_xaf"), rs.getLong("spent_xaf"), instant(rs.getObject("starts_at", LocalDateTime.class)),
                instant(rs.getObject("ends_at", LocalDateTime.class)), rs.getString("state"));
    }

    /** Active offers this account may use now; with {@code typing}, codes not yet claimed count too. */
    private static List<Candidate> candidates(JdbcTemplate jdbc, String gate, String account, Instant now, boolean typing) {
        var found = jdbc.query("SELECT * FROM promotion WHERE gate_hash=? AND state='active' AND starts_at<=? AND ends_at>? AND spent_xaf<budget_xaf "
                + "ORDER BY created_at LIMIT 50", (rs, n) -> candidate(rs), gate, sql(now), sql(now))
                .stream().map(c -> own(jdbc, gate, c, account, false)).filter(c -> c != null && usable(jdbc, gate, c, account, now, typing)).toList();
        if (found.isEmpty()) return found;
        // An offer added or changed by hand in the database is no offer.
        var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.OFFER, found.stream().map(Candidate::id).toList());
        return found.stream().filter(c -> genuine.contains(c.id)).toList();
    }

    private static boolean usable(JdbcTemplate jdbc, String gate, Candidate c, String account, Instant now, boolean typing) {
        if (!"active".equals(c.state) || now.isBefore(c.startsAt) || !now.isBefore(c.endsAt) || c.spentXaf >= c.budgetXaf) return false;
        // The month's offer and that of the referred have max_uses 0 for the versions that do not know them (V107, V132), which
        // then give nothing: each person's own rides and the budget are their limit.
        if (!MONTHLY.equals(c.kind) && !REFERRED.equals(c.kind) && c.maxUses != null && uses(jdbc, gate, c.id, null) >= c.maxUses) return false;
        if (uses(jdbc, gate, c.id, account) >= c.ridesPerClient) return false;
        if (MONTHLY.equals(c.kind)) return true;
        if ("code".equals(c.kind)) {
            if (typing) return true;
            Integer claimed = jdbc.queryForObject("SELECT COUNT(*) FROM promotion_claim WHERE gate_hash=? AND promotion_id=? AND account_id=?",
                    Integer.class, gate, c.id, account);
            return claimed != null && claimed > 0;
        }
        // First rides: only while the client has finished fewer rides than the offer covers.
        if (finished(jdbc, gate, account) >= c.ridesPerClient) return false;
        return !REFERRED.equals(c.kind) || hasSponsor(jdbc, gate, account);
    }

    private static int uses(JdbcTemplate jdbc, String gate, String promotion, String account) {
        Integer n = account == null
                ? jdbc.queryForObject("SELECT COUNT(*) FROM promotion_use WHERE gate_hash=? AND promotion_id=? AND state IN ('reserved','used')",
                        Integer.class, gate, promotion)
                : jdbc.queryForObject("SELECT COUNT(*) FROM promotion_use WHERE gate_hash=? AND promotion_id=? AND account_id=? AND state IN ('reserved','used')",
                        Integer.class, gate, promotion, account);
        return n == null ? 0 : n;
    }

    private static int finished(JdbcTemplate jdbc, String gate, String account) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND client_account_id=? AND state='finished'",
                Integer.class, gate, account);
        return n == null ? 0 : n;
    }

    /**
     * The discount on a ride of {@code price}: a percentage rounded to the franc, half up (R14), within the ceiling per
     * ride, the budget left and the minimum the client pays.
     */
    static long discount(Candidate c, long price) {
        long raw = "percent".equals(c.discountKind) ? (price * c.discountValue + 50) / 100 : c.discountValue;
        long d = Math.min(raw, c.maxDiscountXaf);
        d = Math.min(d, price - MIN_TO_PAY_XAF);
        d = Math.min(d, c.budgetXaf - c.spentXaf);
        return Math.max(d, 0);
    }

    private OfferView offer(Candidate c, String account) {
        int left = c.ridesPerClient - uses(jdbc, gate, c.id, account);
        if (!"code".equals(c.kind)) left = Math.min(left, c.ridesPerClient - finished(jdbc, gate, account));
        return new OfferView(UUID.fromString(c.id), c.kind, c.label, c.discountKind, c.discountValue, c.maxDiscountXaf, Math.max(left, 0), c.endsAt);
    }

    private static Draft valid(Draft d) {
        if (d == null || d.id() == null || d.endsAt() == null || !KINDS.contains(d.kind()) || !DISCOUNTS.contains(d.discountKind())
                || d.label() == null || !LABEL.matcher(d.label().strip()).matches()
                || d.ridesPerClient() < 1 || d.ridesPerClient() > 10
                || (d.maxUses() != null && (d.maxUses() < 1 || d.maxUses() > 1_000_000))
                || d.budgetXaf() < 1000 || d.budgetXaf() > MAX_BUDGET_XAF) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        String code = d.code() == null ? null : d.code().trim().toUpperCase(Locale.ROOT);
        if ("code".equals(d.kind()) ? code == null || !CODE.matcher(code).matches() : code != null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean percent = "percent".equals(d.discountKind());
        if (percent ? d.discountValue() < 1 || d.discountValue() > 100 : d.discountValue() < 50 || d.discountValue() > 50_000) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        // An offer that cannot pay one whole person would be announced to nobody and still give discounts.
        if (REFERRED.equals(d.kind()) && (percent || d.maxUses() != null || d.budgetXaf() < (long) d.discountValue() * d.ridesPerClient())) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        if (percent && (d.maxDiscountXaf() < 50 || d.maxDiscountXaf() > 50_000)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return new Draft(d.id(), d.kind(), code, d.label().strip(), d.discountKind(), d.discountValue(), d.maxDiscountXaf(), d.ridesPerClient(),
                d.maxUses(), d.budgetXaf(), d.startsAt(), d.endsAt());
    }

    private PromotionView view(String id, PersistentAdminService.AdminContext context) {
        return view(id, context, null);
    }

    private PromotionView view(String id, PersistentAdminService.AdminContext context, java.util.Map<String, String> known) {
        return jdbc.query("SELECT * FROM promotion WHERE gate_hash=? AND id=?", (rs, n) -> {
            String creator = rs.getString("created_by"), decider = rs.getString("decided_by"), state = rs.getString("state");
            var posts = known != null ? known : posts(decider == null ? List.of(creator) : List.of(creator, decider));
            LocalDateTime decided = rs.getObject("decided_at", LocalDateTime.class);
            return new PromotionView(UUID.fromString(rs.getString("id")),
                rs.getString("kind"), rs.getString("code"), rs.getString("label"), rs.getString("discount_kind"), rs.getInt("discount_value"),
                rs.getInt("max_discount_xaf"), rs.getInt("rides_per_client"),
                REFERRED.equals(rs.getString("kind")) ? null : rs.getObject("max_uses", Integer.class), rs.getLong("budget_xaf"),
                rs.getLong("spent_xaf"), uses(jdbc, gate, id, null), instant(rs.getObject("starts_at", LocalDateTime.class)),
                instant(rs.getObject("ends_at", LocalDateTime.class)), state, instant(rs.getObject("created_at", LocalDateTime.class)),
                posts.get(creator), decider == null ? null : posts.get(decider), decided == null ? null : instant(decided),
                "pending".equals(state) && context.allows(AdminFunction.PROMOTION_APPROVAL) && !creator.equals(context.accountId().toString()));
        }, gate, id).getFirst();
    }

    private void audit(Instant now, PersistentAdminService.AdminContext context, String event, UUID id, String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(), "PROMOTIONS", "promotion", id.toString(), "LAUNCH_OFFER", outcome,
                context.adminSessionId().toString());
    }

    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    private static <T> T got(Got<T> out) {
        if (out.refusal != null) throw new PromotionException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "PromotionService[REDACTED]"; }
}
