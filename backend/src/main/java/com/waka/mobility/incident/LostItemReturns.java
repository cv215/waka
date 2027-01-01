package com.waka.mobility.incident;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.finance.Ledger;
import com.waka.finance.MoneySeals;
import com.waka.geo.GeoPoint;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.notifications.ScreenSignals;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K116: the paid return of something forgotten in the car (founder, 31 December 2026: « Le service client se charge […] de contacter le
 * chauffeur. Mais tout le trajet pour revenir déposer son colis est aux frais du client […] c'est l'application qui va se charger de
 * calculer »). It hangs on the client's « lost_item » report ({@link PersistentIncidentService}): one return per trip at most.
 *
 * <p>asked (the driver looks) → found or not_found → priced (ten minutes) → paid → on_way → arrived → delivered, when the driver types
 * the six digits the client gives him. Given up before he leaves: refunded. Anything else once it is paid: disputed, the money stays
 * kept and the assistance decides. Cancelled: ended before any payment.
 *
 * <p>What never leaves this class: where the return starts. The client reads a distance rounded to the kilometre, for three places at
 * most, and sees the car only while it comes to him, once he has paid. The price is the VIP one, one way, always the server's.
 */
public final class LostItemReturns implements PersistentIncidentService.Returns {
    /** « Prix gelé » ten minutes; the driver waits ten minutes for his client, then the assistance decides. */
    public static final Duration PRICE_HOLDS = Duration.ofMinutes(10), WAIT = Duration.ofMinutes(10);
    /** The assistance is told when the driver has not answered, and when the object was not handed over so long after the payment, the time of the road added. */
    public static final Duration ANSWER_WITHIN = Duration.ofMinutes(15), HANDOVER_WITHIN = Duration.ofHours(2);
    /** Unpaid: where the driver said he was is erased after a day (he is asked again), and the return is over after thirty. */
    public static final Duration START_KEPT = Duration.ofHours(24), OPEN_FOR = Duration.ofDays(30);
    /** So that nobody works out where the driver is: the places a client may ask a price for, and the prices he may ask, per answer. */
    public static final int MAX_PLACES = 3, MAX_PRICINGS = 6;
    public static final int MAX_CODE_FAILURES = 10;
    /** How long an ended return is still shown to the two, and to the assistance. */
    private static final Duration SHOWN = Duration.ofDays(7);

    private static final Set<String> UNPAID = Set.of("asked", "found", "not_found", "priced");
    private static final Set<String> GOING_ON = Set.of("paid", "on_way", "arrived");
    /** Disputed, but the two may still meet: the client was not there, or the driver had a problem. Never after the client's own. */
    private static final Set<String> STILL_BY_CODE = Set.of("client_absent", "driver_problem");

    /** SQL, the client's money kept for returns ({@link com.waka.finance.PaymentService#held}): id, since, amount, state. */
    public static final String KEPT_FOR_CLIENT = "SELECT id,paid_at,price_xaf,IF(state='disputed','disputed','paid') FROM lost_item_return "
            + "WHERE gate_hash=? AND client_account_id=? AND state IN ('paid','on_way','arrived','disputed')";
    /** SQL, for the namespace then the account twice: how many returns keep money where this account is one of the two. */
    public static final String MONEY_KEPT = "SELECT COUNT(*) FROM lost_item_return WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
            + "AND state IN ('paid','on_way','arrived','disputed')";
    private static final String ERASED = "start_cipher=NULL,place_cipher=NULL,code_cipher=NULL,places=NULL,key_id=NULL";
    private static final String NO_PRICE = "distance_metres=NULL,trip_seconds=NULL,price_xaf=NULL,commission_xaf=NULL,driver_xaf=NULL,fare_version=NULL,price_expires_at=NULL";

    /**
     * What one of the two reads; every field that is not theirs, or not yet, is absent. {@code object}: what to look for, in one word of
     * {@link PersistentIncidentService#LOST_OBJECTS}, when the client chose one. For the client: {@code placesLeft},
     * {@code place}, {@code distanceKm}, {@code minutes} (without traffic, by five), {@code priceXaf}, {@code priceExpiresAt},
     * {@code afterCurrentRide} (the driver first ends a ride), {@code code} (once paid), {@code driverPosition} (on his way or there).
     * For the driver, once it is paid: {@code place}, {@code driverXaf}, {@code codeTriesLeft} while his client's code is accepted.
     * {@code waitUntil}: until when the driver waits, once there. {@code endedBy}: code, client, driver, assistance or time.
     */
    @JsonInclude(JsonInclude.Include.NON_NULL)
    public record ReturnView(UUID returnId, UUID incidentId, String reservationKind, UUID reservationId, String viewerRole, String state,
            String object, Instant askedAt, Instant changedAt, Integer placesLeft, GeoPoint place, Integer distanceKm, Integer minutes, Long priceXaf,
            Instant priceExpiresAt, Boolean afterCurrentRide, String code, GeoPoint driverPosition, Long driverXaf, Integer codeTriesLeft,
            Instant waitUntil, String endedBy, Instant endedAt) {
        @Override public String toString() { return "ReturnView[REDACTED]"; }
    }
    /** For the assistance: the whole file, but never where anybody is or was, the code, or who the two are. */
    @JsonInclude(JsonInclude.Include.NON_NULL)
    public record AdminReturn(UUID returnId, UUID incidentId, String reservationKind, UUID reservationId, String state, String object, boolean dangerReported,
            boolean waitsForAssistance, boolean decidable, Instant askedAt, Instant answeredAt, String answeredBy, Instant changedAt, Integer distanceMetres,
            Integer minutes, Long priceXaf, Long driverXaf, Long commissionXaf, Instant priceExpiresAt, Instant paidAt, Instant leftAt,
            Instant arrivedAt, Integer arrivedMetres, boolean placesUsedUp, int codeFailures, String disputeReason, String endReason, Instant endedAt) { }

    /** Told once the change is kept, outside any transaction. Never a place, a name, or that a danger was reported. */
    public interface ReturnAlerts {
        /** {@code again}: he had found it a day ago or more, the client comes back. */
        default void returnAsked(UUID driver, boolean again) { }
        default void returnAnswered(UUID client, boolean found) { }
        /** The assistance lets the client choose other places again. */
        default void returnPlacesAgain(UUID client) { }
        default void returnPaid(UUID driver, long driverXaf, boolean afterCurrentRide) { }
        default void returnOnWay(UUID client) { }
        default void returnArrived(UUID client) { }
        default void returnHandedOver(UUID client, UUID driver, long driverXaf) { }
        default void returnRefunded(UUID client, long refundXaf) { }
        /** The client gave up after paying: the driver is free again. */
        default void returnGivenUp(UUID driver) { }
        /** The client stopped before paying, when the driver had said that he has it. */
        default void returnStopped(UUID driver) { }
        default void returnWithAssistance(UUID to, boolean toDriver) { }
        default void returnDecidedForDriver(UUID client, UUID driver, long driverXaf) { }
        default void returnDecidedForClient(UUID client, UUID driver, long refundXaf) { }
    }

    private record Out<T>(T value, ReturnException.Code refusal, AdminException.Code adminRefusal) {
        Out(T value) { this(value, null, null); }
        Out(ReturnException.Code refusal) { this(null, refusal, null); }
        Out(AdminException.Code refusal) { this(null, null, refusal); }
    }
    private record Row(String id, String incident, String kind, String reservation, String client, String driver, String state, String object, Instant createdAt,
            Instant askedAt, Instant answeredAt, String answeredBy, Instant changedAt, String keyId, byte[] start, byte[] place, byte[] code,
            List<String> places, int pricings, Integer metres, Integer seconds, Long price, Long commission, Long driverXaf, Instant priceUntil,
            int failures, Instant paidAt, Instant leftAt, Instant arrivedAt, Integer arrivedMetres, Instant endedAt, String dispute, String end) {
        boolean priced(Instant now) { return "priced".equals(state) && now.isBefore(priceUntil); }
        /** No other place, or no other price, for this answer of the driver. */
        boolean exhausted() { return places.size() >= MAX_PLACES || pricings >= MAX_PRICINGS; }
        /** The client's code would end it: his to show, the driver's to type. */
        boolean byCode() { return GOING_ON.contains(state) || "disputed".equals(state) && STILL_BY_CODE.contains(dispute); }
        boolean waits(Instant now) {
            return "disputed".equals(state) || "asked".equals(state) && !now.isBefore(askedAt.plus(ANSWER_WITHIN))
                    || GOING_ON.contains(state) && !now.isBefore(paidAt.plus(HANDOVER_WITHIN).plusSeconds(seconds == null ? 0 : seconds));
        }
        boolean decidable(Instant now) { return waits(now) && paidAt != null; }
        @Override public String toString() { return "Row[REDACTED]"; }
    }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final PersistentQuoteService quotes;
    private final PersistentRideService rides;
    private final ProfileCrypto crypto;
    private final SecureRandom random;
    private final String gate;
    private volatile ReturnAlerts alerts = new ReturnAlerts() { };
    private volatile ScreenSignals signals = new ScreenSignals();
    public void useAlerts(ReturnAlerts alerts) { this.alerts = Objects.requireNonNull(alerts); }
    public void useSignals(ScreenSignals signals) { this.signals = Objects.requireNonNull(signals); }

    public LostItemReturns(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc, PersistentQuoteService quotes,
            PersistentRideService rides, PersistentIncidentService incidents, ProfileCrypto crypto, SecureRandom random) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.quotes = Objects.requireNonNull(quotes);
        this.rides = Objects.requireNonNull(rides);
        this.crypto = Objects.requireNonNull(crypto);
        this.random = Objects.requireNonNull(random);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("RETURN_DEPENDENCIES_MISMATCH");
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("RETURN_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
        incidents.useReturns(this);
    }

    // ---- Asked, with the report that says it ----

    @Override public void declaredLocked(String incident, String kind, String reservation, String client, String driver, Instant now) {
        if (!danger(client, driver) && live(kind, reservation) == null) open(incident, kind, reservation, client, driver, now);
    }

    private String open(String incident, String kind, String reservation, String client, String driver, Instant now) {
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO lost_item_return (gate_hash,id,incident_id,reservation_kind,ride_reservation_id,voyage_reservation_id,client_account_id,"
                + "driver_account_id,object_kind,state,live_marker,created_at,asked_at,changed_at) VALUES (?,?,?,?,?,?,?,?,"
                + "(SELECT lost_object FROM incident WHERE gate_hash=? AND id=?),'asked',1,?,?,?)", gate, id, incident, kind,
                "ride".equals(kind) ? reservation : null, "voyage".equals(kind) ? reservation : null, client, driver, gate, incident, sql(now), sql(now), sql(now));
        signals.rideOnceKept(UUID.fromString(client), UUID.fromString(driver));
        return id;
    }

    /**
     * A danger between the two, whatever the trip: what is not paid is over, what is paid stops where it is and the assistance
     * decides. Nobody is told: whoever is concerned must not learn of the report.
     */
    @Override public void dangerLocked(String client, String driver, Instant now) {
        for (String id : jdbc.queryForList("SELECT id FROM lost_item_return WHERE gate_hash=? AND client_account_id=? AND driver_account_id=? AND ended_at IS NULL ORDER BY id",
                String.class, gate, client, driver)) {
            Row r = row(id, true);
            if (UNPAID.contains(r.state)) end(r, "cancelled", "danger", now);
            else if (r.endedAt == null) dispute(r, "danger", now);
        }
    }

    /** The return under way or carried out of this trip, or null. */
    private String live(String kind, String reservation) {
        return jdbc.queryForList("SELECT id FROM lost_item_return WHERE gate_hash=? AND " + column(kind) + "=? AND live_marker=1", String.class, gate, reservation)
                .stream().findFirst().orElse(null);
    }
    /** One of these two reported a danger with the other, on this trip or on another one. */
    private boolean danger(String client, String driver) {
        return !jdbc.queryForList("SELECT 1 FROM incident WHERE gate_hash=? AND client_account_id=? AND driver_account_id=? AND category='safety' LIMIT 1",
                Integer.class, gate, client, driver).isEmpty();
    }
    /** He is paid to bring something back to somebody else first: one return at a time. */
    private boolean returning(Row r) {
        return !jdbc.queryForList("SELECT 1 FROM lost_item_return WHERE gate_hash=? AND driver_account_id=? AND id<>? AND state IN ('paid','on_way','arrived') LIMIT 1",
                Integer.class, gate, r.driver, r.id).isEmpty();
    }
    private boolean elsewhere(Row r) {
        return !jdbc.queryForList("SELECT 1 FROM lost_item_return WHERE gate_hash=? AND driver_account_id=? AND id<>? AND state IN ('on_way','arrived') LIMIT 1",
                Integer.class, gate, r.driver, r.id).isEmpty();
    }
    private static String column(String kind) { return "ride".equals(kind) ? "ride_reservation_id" : "voyage_reservation_id"; }

    // ---- Read ----

    /** The caller's returns, as client or as driver: those under way, and those ended this week, newest first. */
    public List<ReturnView> mine(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            return jdbc.queryForList("SELECT id FROM lost_item_return WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
                    + "AND (ended_at IS NULL OR ended_at>?) ORDER BY created_at DESC,id LIMIT 20", String.class, gate, actor, actor, sql(now.minus(SHOWN)))
                    .stream().map(id -> view(row(id, false), actor, now)).toList();
        });
    }

    public ReturnView look(char[] token, String client, UUID returnId) {
        if (returnId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Row r = row(returnId.toString(), false);
            return mine(r, actor) ? new Out<>(view(r, actor, micros(session.serverTime()))) : new Out<ReturnView>(ReturnException.Code.NOT_FOUND);
        }));
    }

    /** The road from the car to the client, for him alone and only while it comes to him; a null path when there is none to show. */
    public PersistentRideService.DriverWay driverWay(char[] token, String client, UUID returnId) {
        ReturnView view = look(token, client, returnId);
        if (!"client".equals(view.viewerRole())) throw new ReturnException(ReturnException.Code.NOT_FOUND);
        // Outside every transaction, like every maps call.
        return "on_way".equals(view.state()) ? rides.wayBack(returnId, view.driverPosition(), view.place()) : new PersistentRideService.DriverWay(null);
    }

    // ---- The driver looks in his car ----

    /**
     * {@code position}: where his phone is, used when he finds it and has no ride under way. The return starts where his ride
     * under way ends, otherwise there; never twice for the same answer.
     */
    public ReturnView answer(char[] token, String client, UUID returnId, boolean found, GeoPoint position) {
        if (returnId == null) throw invalid();
        var told = new ArrayList<Runnable>();
        ReturnView view = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            told.clear();
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            Row r = row(returnId.toString(), true);
            if (r == null || !actor.equals(r.driver)) return new Out<ReturnView>(ReturnException.Code.NOT_FOUND);
            ReturnException.Code refusal = answered(r, found, position, "driver", now, told);
            return refusal != null ? new Out<ReturnView>(refusal) : new Out<>(view(row(r.id, false), actor, now));
        }));
        tell(told);
        return view;
    }

    private ReturnException.Code answered(Row r, boolean found, GeoPoint position, String by, Instant now, List<Runnable> told) {
        // The client used his three places or his six prices: whoever called them gives him as many again, from the same start.
        if (found && "assistance".equals(by) && Set.of("found", "priced").contains(r.state) && r.start != null && r.exhausted()) {
            jdbc.update("UPDATE lost_item_return SET places=NULL,pricings=0,changed_at=? WHERE gate_hash=? AND id=?", sql(now), gate, r.id);
            signals.rideOnceKept(UUID.fromString(r.client), UUID.fromString(r.driver));
            told.add(() -> alerts.returnPlacesAgain(UUID.fromString(r.client)));
            return null;
        }
        // The same answer again changes nothing: the start of the trip stays where it was the first time.
        if (found && (GOING_ON.contains(r.state) || Set.of("found", "priced").contains(r.state) && point(r, r.start, "start") != null)
                || !found && "not_found".equals(r.state)) return null;
        if (!UNPAID.contains(r.state)) return ReturnException.Code.RETURN_CHANGED;
        UUID driver = UUID.fromString(r.driver), client = UUID.fromString(r.client);
        if (found) {
            GeoPoint here = position != null ? position : rides.positionNow(driver);
            GeoPoint arrival = rides.lastArrival(driver, here), start = arrival != null ? arrival : here;
            if (start == null) return ReturnException.Code.POSITION_NEEDED;
            jdbc.update("UPDATE lost_item_return SET state='found',answered_at=?,answered_by=?,changed_at=?," + NO_PRICE + "," + ERASED
                    + ",pricings=0 WHERE gate_hash=? AND id=?", sql(now), by, sql(now), gate, r.id);
            jdbc.update("UPDATE lost_item_return SET key_id=?,start_cipher=? WHERE gate_hash=? AND id=?", crypto.keyId(), cipher(r.id, "start", start.canonical()), gate, r.id);
        } else {
            jdbc.update("UPDATE lost_item_return SET state='not_found',answered_at=?,answered_by=?,changed_at=?," + NO_PRICE + "," + ERASED
                    + ",pricings=0 WHERE gate_hash=? AND id=?", sql(now), by, sql(now), gate, r.id);
        }
        signals.rideOnceKept(client, driver);
        told.add(() -> alerts.returnAnswered(client, found));
        return null;
    }

    // ---- The client chooses where, and reads the price ----

    /**
     * The price of the trip to {@code place}, frozen ten minutes. The same place again meanwhile gives the same price. A place is
     * a neighbourhood of about 110 m: three at most per answer of the driver. Found more than a day ago: the driver is asked again
     * (state « asked »), nobody keeps where he was longer than that.
     */
    public ReturnView price(char[] token, String client, UUID returnId, GeoPoint place) {
        if (returnId == null || place == null) throw invalid();
        record Trip(GeoPoint from, boolean ride, Instant answeredAt, UUID actor, ReturnView done) { }
        var told = new ArrayList<Runnable>();
        Trip trip = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            told.clear();
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            Row r = row(returnId.toString(), true);
            ReturnException.Code refusal = priceable(r, actor, place, now);
            if (refusal != null) return new Out<Trip>(refusal);
            GeoPoint start = point(r, r.start, "start");
            if (start == null) {
                jdbc.update("UPDATE lost_item_return SET state='asked',asked_at=?,answered_at=NULL,answered_by=NULL,changed_at=?," + NO_PRICE + "," + ERASED
                        + ",pricings=0 WHERE gate_hash=? AND id=?", sql(now), sql(now), gate, r.id);
                signals.rideOnceKept(UUID.fromString(r.client), UUID.fromString(r.driver));
                told.add(() -> alerts.returnAsked(UUID.fromString(r.driver), true));
                return new Out<>(new Trip(null, false, null, null, view(row(r.id, false), actor, now)));
            }
            GeoPoint kept = r.priced(now) ? point(r, r.place, "place") : null;
            if (kept != null && near(kept).equals(near(place))) {
                if (!kept.equals(place)) {
                    jdbc.update("UPDATE lost_item_return SET place_cipher=? WHERE gate_hash=? AND id=?", cipher(r.id, "place", place.canonical()), gate, r.id);
                }
                return new Out<>(new Trip(null, false, null, null, view(row(r.id, false), actor, now)));
            }
            // « Juste après sa course en cours »: a ride taken since he answered moves the start to where it ends.
            GeoPoint arrival = rides.lastArrival(UUID.fromString(r.driver), rides.positionNow(UUID.fromString(r.driver)));
            return new Out<>(new Trip(arrival != null ? arrival : start, arrival != null, r.answeredAt, session.accountId(), null));
        }));
        tell(told);
        if (trip.done != null) return trip.done;
        // The maps are asked between two transactions, never inside one; everything is looked at again afterwards.
        var price = quotes.returnPrice(trip.actor, trip.from, place);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            Row r = row(returnId.toString(), true);
            ReturnException.Code refusal = priceable(r, actor, place, now);
            if (refusal != null) return new Out<ReturnView>(refusal);
            if (r.start == null || !Objects.equals(r.answeredAt, trip.answeredAt)) return new Out<ReturnView>(ReturnException.Code.RETURN_CHANGED);
            var places = new ArrayList<>(r.places);
            String mark = mark(r.id, place);
            if (!places.contains(mark)) places.add(mark);
            byte[] code = r.code != null && crypto.keyId().equals(r.keyId) ? r.code : cipher(r.id, "code", String.format("%06d", random.nextInt(1_000_000)));
            jdbc.update("UPDATE lost_item_return SET state='priced',changed_at=?,key_id=?,start_cipher=?,place_cipher=?,code_cipher=?,places=?,pricings=pricings+1,"
                    + "distance_metres=?,trip_seconds=?,price_xaf=?,commission_xaf=?,driver_xaf=?,fare_version=?,price_expires_at=? WHERE gate_hash=? AND id=?",
                    sql(now), crypto.keyId(), trip.ride ? cipher(r.id, "start", trip.from.canonical()) : r.start, cipher(r.id, "place", place.canonical()), code,
                    String.join(",", places), price.distanceMetres(), price.seconds(), price.priceXaf(), price.commissionXaf(), price.driverXaf(),
                    price.fareVersion(), sql(now.plus(PRICE_HOLDS)), gate, r.id);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.RETURN, r.id);
            return new Out<>(view(row(r.id, false), actor, now));
        }));
    }

    private ReturnException.Code priceable(Row r, String actor, GeoPoint place, Instant now) {
        if (r == null || !actor.equals(r.client)) return ReturnException.Code.NOT_FOUND;
        if (!Set.of("found", "priced").contains(r.state)) return ReturnException.Code.RETURN_CHANGED;
        if (!active(r.driver)) return ReturnException.Code.DRIVER_UNAVAILABLE;
        if (returning(r)) return ReturnException.Code.DRIVER_RETURNING;
        if (r.start == null) return null;
        boolean same = r.priced(now) && point(r, r.place, "place") instanceof GeoPoint kept && near(kept).equals(near(place));
        if (same) return null;
        // A Mobile Money payment of the price before still waits on his phone: confirmed later, it would pay nothing.
        if (paymentWaits(r, now)) return ReturnException.Code.PAYMENT_PENDING;
        if (!r.places.contains(mark(r.id, place)) && r.places.size() >= MAX_PLACES) return ReturnException.Code.TOO_MANY_PLACES;
        return r.pricings >= MAX_PRICINGS ? ReturnException.Code.TOO_MANY_PRICES : null;
    }

    /** The payment service has just kept the client's money for this return: the driver is told, once. */
    public void paid(UUID returnId) {
        Row r = row(returnId.toString(), false);
        if (r != null && "paid".equals(r.state)) {
            tell(List.of(() -> alerts.returnPaid(UUID.fromString(r.driver), r.driverXaf, rides.carriesNow(UUID.fromString(r.driver)))));
        }
    }

    // ---- The driver comes back ----

    /**
     * leave (« juste après sa course en cours »), arrive, hand_over with the client's code, give_up (before leaving: everything goes
     * back to the client), client_absent (ten minutes after arriving), problem. Each one again, once done, changes nothing.
     */
    public ReturnView driverAction(char[] token, String client, UUID returnId, String action, String code) {
        if (returnId == null || action == null || "hand_over".equals(action) != (code != null) || code != null && !code.matches("[0-9]{6}")) throw invalid();
        return act(token, client, returnId, "driver", (r, now, told) -> {
            UUID passenger = UUID.fromString(r.client), driver = UUID.fromString(r.driver);
            switch (action) {
                case "leave" -> {
                    if (Set.of("on_way", "arrived").contains(r.state)) return null;
                    if (!"paid".equals(r.state)) return ReturnException.Code.RETURN_CHANGED;
                    if (rides.carriesNow(driver)) return ReturnException.Code.RIDE_IN_PROGRESS;
                    // Two of his clients may have paid at the same moment: the car comes to one of them at a time.
                    if (elsewhere(r)) return ReturnException.Code.RETURN_IN_PROGRESS;
                    jdbc.update("UPDATE lost_item_return SET state='on_way',left_at=?,changed_at=? WHERE gate_hash=? AND id=?", sql(now), sql(now), gate, r.id);
                    told.add(() -> alerts.returnOnWay(passenger));
                }
                case "arrive" -> {
                    if ("arrived".equals(r.state)) return null;
                    if (!"on_way".equals(r.state)) return ReturnException.Code.RETURN_CHANGED;
                    // How far his phone was from the place, for the assistance alone: what it reads before it decides of the money.
                    GeoPoint here = rides.positionNow(driver), place = point(r, r.place, "place");
                    jdbc.update("UPDATE lost_item_return SET state='arrived',arrived_at=?,arrived_metres=?,changed_at=? WHERE gate_hash=? AND id=?", sql(now),
                            here == null || place == null ? null : (int) Math.round(com.waka.geo.CircleServiceArea.metres(here, place)), sql(now), gate, r.id);
                    told.add(() -> alerts.returnArrived(passenger));
                }
                case "give_up" -> {
                    if ("driver_gave_up".equals(r.end)) return null;
                    if (!"paid".equals(r.state)) return ReturnException.Code.RETURN_CHANGED;
                    refund(r, "driver_gave_up", now);
                    told.add(() -> alerts.returnRefunded(passenger, r.price));
                }
                case "client_absent" -> {
                    if ("client_absent".equals(r.dispute)) return null;
                    if (!"arrived".equals(r.state)) return ReturnException.Code.RETURN_CHANGED;
                    if (now.isBefore(r.arrivedAt.plus(WAIT))) return ReturnException.Code.TOO_EARLY;
                    dispute(r, "client_absent", now);
                    told.add(() -> alerts.returnWithAssistance(passenger, false));
                }
                case "problem" -> {
                    if ("disputed".equals(r.state)) return null;
                    if (!Set.of("on_way", "arrived").contains(r.state)) return ReturnException.Code.RETURN_CHANGED;
                    dispute(r, "driver_problem", now);
                    told.add(() -> alerts.returnWithAssistance(passenger, false));
                }
                case "hand_over" -> { return handOver(r, code, now, told); }
                default -> throw invalid();
            }
            signals.rideOnceKept(passenger, driver);
            return null;
        });
    }

    /** Counted under the row's lock and kept even when refused: ten wrong codes, then the assistance decides. */
    private ReturnException.Code handOver(Row r, String code, Instant now, List<Runnable> told) {
        UUID passenger = UUID.fromString(r.client), driver = UUID.fromString(r.driver);
        if ("delivered".equals(r.state)) return null;
        if ("code_locked".equals(r.dispute)) return ReturnException.Code.CODE_LOCKED;
        if (!r.byCode()) return ReturnException.Code.RETURN_CHANGED;
        String expected = text(r, r.code, "code");
        if (expected == null) return ReturnException.Code.CODE_LOCKED;
        if (!MessageDigest.isEqual(expected.getBytes(StandardCharsets.US_ASCII), code.getBytes(StandardCharsets.US_ASCII))) {
            jdbc.update("UPDATE lost_item_return SET code_failures=code_failures+1 WHERE gate_hash=? AND id=?", gate, r.id);
            if (r.failures + 1 < MAX_CODE_FAILURES) return ReturnException.Code.WRONG_CODE;
            dispute(r, "code_locked", now);
            told.add(() -> alerts.returnWithAssistance(passenger, false));
            told.add(() -> alerts.returnWithAssistance(driver, true));
            return ReturnException.Code.CODE_LOCKED;
        }
        pay(r, "code", now);
        told.add(() -> alerts.returnHandedOver(passenger, driver, r.driverXaf));
        return null;
    }

    /** cancel: nothing was paid, or the driver has not left and everything comes back. problem: once he has left, the assistance decides. */
    public ReturnView clientAction(char[] token, String client, UUID returnId, String action) {
        if (returnId == null || action == null) throw invalid();
        return act(token, client, returnId, "client", (r, now, told) -> {
            UUID passenger = UUID.fromString(r.client), driver = UUID.fromString(r.driver);
            switch (action) {
                case "cancel" -> {
                    if ("client_gave_up".equals(r.end)) return null;
                    if (UNPAID.contains(r.state)) {
                        // His phone still asks for the money: « tu n'as rien payé » would be false a minute later.
                        if (paymentWaits(r, now)) return ReturnException.Code.PAYMENT_PENDING;
                        end(r, "cancelled", "client_gave_up", now);
                        // He said that he has it and waits for the price to be paid: nobody else would tell him to stop waiting.
                        if (Set.of("found", "priced").contains(r.state)) told.add(() -> alerts.returnStopped(driver));
                    } else if ("paid".equals(r.state)) {
                        refund(r, "client_gave_up", now);
                        told.add(() -> alerts.returnGivenUp(driver));
                    } else return ReturnException.Code.RETURN_CHANGED;
                }
                case "problem" -> {
                    if ("client_problem".equals(r.dispute)) return null;
                    // After the driver's own « problème » or an absence, his word still closes the code.
                    if (!Set.of("on_way", "arrived").contains(r.state) && !("disputed".equals(r.state) && r.byCode())) return ReturnException.Code.RETURN_CHANGED;
                    dispute(r, "client_problem", now);
                    told.add(() -> alerts.returnWithAssistance(driver, true));
                }
                default -> throw invalid();
            }
            signals.rideOnceKept(passenger, driver);
            return null;
        });
    }

    private boolean paymentWaits(Row r, Instant now) {
        return !jdbc.queryForList("SELECT 1 FROM payment WHERE gate_hash=? AND target_id=? AND account_id=? AND purpose='return' AND state='pending' AND created_at>? LIMIT 1",
                Integer.class, gate, r.id, r.client, sql(now.minus(com.waka.finance.PaymentService.ONE_PAYMENT_WINDOW))).isEmpty();
    }

    @FunctionalInterface private interface Step { ReturnException.Code on(Row r, Instant now, List<Runnable> told); }
    private ReturnView act(char[] token, String client, UUID returnId, String role, Step step) {
        var told = new ArrayList<Runnable>();
        Out<ReturnView> out = sessions.withAuthenticatedSession(token, client, session -> {
            told.clear();
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            Row r = row(returnId.toString(), true);
            if (r == null || !actor.equals("driver".equals(role) ? r.driver : r.client)) return new Out<ReturnView>(ReturnException.Code.NOT_FOUND);
            ReturnException.Code refusal = step.on(r, now, told);
            return refusal != null ? new Out<ReturnView>(refusal) : new Out<>(view(row(r.id, false), actor, now));
        });
        // A tenth wrong code is refused, and tells the two that the assistance decides.
        tell(told);
        return unwrap(out);
    }

    // ---- Money: only from hold:return:<id>, once ({@link Ledger#release}) ----

    private void pay(Row r, String why, Instant now) {
        Ledger.release(jdbc, gate, Ledger.hold("return", r.id), now, Ledger.parts(Ledger.earnings(r.driver), r.driverXaf, Ledger.REVENUE, r.commission), genuine(r));
        end(r, "delivered", why, now);
    }
    private void refund(Row r, String why, Instant now) {
        Ledger.release(jdbc, gate, Ledger.hold("return", r.id), now, Ledger.parts(Ledger.account(r.client), r.price), genuine(r));
        end(r, "refunded", why, now);
    }
    private boolean genuine(Row r) { return MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.RETURN, r.id); }
    /** Over: where anybody was, the place and the code go at once. */
    private void end(Row r, String state, String why, Instant now) {
        jdbc.update("UPDATE lost_item_return SET state=?,end_reason=?,ended_at=?,changed_at=?,live_marker=?," + ERASED + " WHERE gate_hash=? AND id=?",
                state, why, sql(now), sql(now), "delivered".equals(state) ? 1 : null, gate, r.id);
        signals.rideOnceKept(UUID.fromString(r.client), UUID.fromString(r.driver));
    }
    private void dispute(Row r, String why, Instant now) {
        jdbc.update("UPDATE lost_item_return SET state='disputed',dispute_reason=?,changed_at=? WHERE gate_hash=? AND id=?", why, sql(now), gate, r.id);
        signals.rideOnceKept(UUID.fromString(r.client), UUID.fromString(r.driver));
    }

    // ---- ASSISTANCE ----

    /** The returns under way, those that wait for the assistance first, then those ended this week; never the agent's own. */
    public List<AdminReturn> followed(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            Instant now = micros(session.serverTime());
            String agent = context.accountId().toString();
            // Before the cut: what waits for a decision and what holds money, never pushed out by the many that are only asked for.
            var rows = jdbc.query("SELECT * FROM lost_item_return WHERE gate_hash=? AND client_account_id<>? AND driver_account_id<>? "
                    + "AND (ended_at IS NULL OR ended_at>?) ORDER BY ended_at IS NOT NULL,(state='disputed') DESC,(state IN ('paid','on_way','arrived')) DESC,"
                    + "(state='asked' AND asked_at<=?) DESC,changed_at DESC,id LIMIT 300", (rs, n) -> row(rs), gate, agent, agent, sql(now.minus(SHOWN)), sql(now.minus(ANSWER_WITHIN)));
            // Asked once for all of them: every phone that writes waits for this transaction.
            var dangers = Set.copyOf(jdbc.queryForList("SELECT DISTINCT r.id FROM lost_item_return r JOIN incident i ON i.gate_hash=r.gate_hash AND i.category='safety' "
                    + "AND i.client_account_id=r.client_account_id AND i.driver_account_id=r.driver_account_id WHERE r.gate_hash=? "
                    + "AND (r.ended_at IS NULL OR r.ended_at>?)", String.class, gate, sql(now.minus(SHOWN))));
            return new Out<>(rows.stream().map(r -> adminView(r, dangers.contains(r.id), now)).sorted(java.util.Comparator.comparing(r -> !r.waitsForAssistance())).toList());
        }, code -> new Out<List<AdminReturn>>(code)));
    }

    /**
     * The assistance asks for a return: a voyage (its two people have no way to write to each other), a report from before, or a
     * new attempt after a refund. Always from a « lost_item » report, never when a danger was reported between the two.
     */
    public AdminReturn openFor(char[] token, String client, char[] adminToken, UUID incidentId, String reasonCode) {
        if (incidentId == null || !reason(reasonCode)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        var told = new ArrayList<Runnable>();
        AdminReturn opened = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            told.clear();
            Instant now = micros(session.serverTime());
            String agent = context.accountId().toString();
            record Lost(String kind, String reservation, String client, String driver) { }
            var lost = jdbc.query("SELECT reservation_kind,COALESCE(ride_reservation_id,voyage_reservation_id),client_account_id,driver_account_id FROM incident "
                    + "WHERE gate_hash=? AND id=? AND category='lost_item' AND client_account_id<>? AND driver_account_id<>?",
                    (rs, n) -> new Lost(rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4)), gate, incidentId.toString(), agent, agent);
            if (lost.isEmpty()) return new Out<AdminReturn>(ReturnException.Code.NOT_FOUND);
            Lost trip = lost.getFirst();
            String already = live(trip.kind, trip.reservation);
            if (already != null) return new Out<>(adminView(row(already, false), now));
            if (danger(trip.client, trip.driver)) return new Out<AdminReturn>(ReturnException.Code.DANGER_REPORTED);
            // The ride is over; for a voyage somebody was on board, and the agent who calls them knows whether they have arrived.
            if (jdbc.queryForList("ride".equals(trip.kind) ? "SELECT 1 FROM ride_reservation WHERE gate_hash=? AND id=? AND state='finished'"
                    : "SELECT 1 FROM voyage_reservation WHERE gate_hash=? AND id=? AND state='boarded'", Integer.class, gate, trip.reservation).isEmpty()) {
                return new Out<AdminReturn>(ReturnException.Code.TRIP_NOT_OVER);
            }
            String id = open(incidentId.toString(), trip.kind, trip.reservation, trip.client, trip.driver, now);
            journal(now, "LOST_ITEM_RETURN_OPENED", context, id, reasonCode, "OPENED");
            told.add(() -> alerts.returnAsked(UUID.fromString(trip.driver), false));
            return new Out<>(adminView(row(id, false), now));
        }, code -> new Out<AdminReturn>(code)));
        tell(told);
        return opened;
    }

    /** The assistance called the driver, and answers in his place. {@code position}: where he says he is, when his phone does not say it. */
    public AdminReturn answerFor(char[] token, String client, char[] adminToken, UUID returnId, boolean found, GeoPoint position, String reasonCode) {
        if (returnId == null || !reason(reasonCode)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        var told = new ArrayList<Runnable>();
        AdminReturn answered = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            told.clear();
            Instant now = micros(session.serverTime());
            Row r = row(returnId.toString(), true);
            if (r == null || mine(r, context.accountId().toString())) return new Out<AdminReturn>(ReturnException.Code.NOT_FOUND);
            ReturnException.Code refusal = answered(r, found, position, "assistance", now, told);
            if (refusal != null) return new Out<AdminReturn>(refusal);
            if (!told.isEmpty()) journal(now, "LOST_ITEM_RETURN_ANSWERED", context, r.id, reasonCode, found ? "FOUND" : "NOT_FOUND");
            return new Out<>(adminView(row(r.id, false), now));
        }, code -> new Out<AdminReturn>(code)));
        tell(told);
        return answered;
    }

    /**
     * The money of a return that went wrong: « driver » (his 85 %, the rest to Ouimoon) or « client » (everything back to his
     * credit), once. Only when it is disputed, or not handed over two hours after the payment, the time of the road added.
     */
    public AdminReturn decide(char[] token, String client, char[] adminToken, UUID returnId, String outcome, String reasonCode) {
        if (returnId == null || !Set.of("driver", "client").contains(outcome == null ? "" : outcome) || !reason(reasonCode)) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        boolean toDriver = "driver".equals(outcome);
        var told = new ArrayList<Runnable>();
        AdminReturn decided = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            told.clear();
            Instant now = micros(session.serverTime());
            Row seen = row(returnId.toString(), false);
            if (seen == null || mine(seen, context.accountId().toString())) return new Out<AdminReturn>(ReturnException.Code.NOT_FOUND);
            // The person before the return, as a payment that arrives does.
            boolean clientActive = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, seen.client).contains("ACTIVE");
            Row r = row(seen.id, true);
            if (!r.decidable(now)) return new Out<AdminReturn>(ReturnException.Code.RETURN_CHANGED);
            // Never a credit to a closed or suspended account: the money stays kept.
            if (!toDriver && !clientActive) return new Out<AdminReturn>(AdminException.Code.ACCOUNT_NOT_ACTIVE);
            if (toDriver) pay(r, "assistance", now); else refund(r, "assistance", now);
            journal(now, "LOST_ITEM_RETURN_DECIDED", context, r.id, reasonCode, toDriver ? "TO_DRIVER" : "TO_CLIENT");
            UUID passenger = UUID.fromString(r.client), driver = UUID.fromString(r.driver);
            told.add(toDriver ? () -> alerts.returnDecidedForDriver(passenger, driver, r.driverXaf) : () -> alerts.returnDecidedForClient(passenger, driver, r.price));
            return new Out<>(adminView(row(r.id, false), now));
        }, code -> new Out<AdminReturn>(code)));
        tell(told);
        return decided;
    }

    private void journal(Instant now, String event, PersistentAdminService.AdminContext context, String id, String reasonCode, String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(), "ASSISTANCE", "lost_item_return", id, reasonCode, outcome, context.adminSessionId().toString());
    }
    private static boolean reason(String code) { return code != null && code.matches("[A-Z][A-Z0-9_]{2,47}"); }

    // ---- Every hour ----

    /** What {@link #sweep} did: the starts erased a day after the answer, the returns over after thirty days without a payment. */
    public record Swept(int erased, int ended) { }

    public Swept sweep(Instant at) {
        String old = "state IN ('found','priced') AND start_cipher IS NOT NULL AND answered_at<=? AND (price_expires_at IS NULL OR price_expires_at<=?)";
        String unpaid = "state IN ('asked','found','not_found','priced') AND created_at<=? AND (price_expires_at IS NULL OR price_expires_at<=?)";
        LocalDateTime now = sql(micros(at)), day = sql(micros(at).minus(START_KEPT)), month = sql(micros(at).minus(OPEN_FOR));
        // Nearly always nothing: asked beside the queue first.
        if (jdbc.queryForList("SELECT 1 FROM lost_item_return WHERE gate_hash=? AND (" + old + " OR " + unpaid + ") LIMIT 1", Integer.class,
                gate, day, now, month, now).isEmpty()) return new Swept(0, 0);
        return sessions.throughGate(ignored -> {
            int ended = jdbc.update("UPDATE lost_item_return SET state='cancelled',end_reason='time',ended_at=?,changed_at=?,live_marker=NULL," + ERASED
                    + " WHERE gate_hash=? AND " + unpaid, now, now, gate, month, now);
            int erased = jdbc.update("UPDATE lost_item_return SET state='found'," + NO_PRICE + "," + ERASED + " WHERE gate_hash=? AND " + old, gate, day, now);
            return new Swept(erased, ended);
        });
    }

    /** Inside the closing of an account: what was not paid is over, and nothing of where anybody was stays. */
    public static void closeAccountLocked(JdbcTemplate jdbc, String gate, String account, LocalDateTime at) {
        jdbc.update("UPDATE lost_item_return SET state='cancelled',end_reason='account_closed',ended_at=?,changed_at=?,live_marker=NULL," + ERASED
                + " WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) AND state IN ('asked','found','not_found','priced')", at, at, gate, account, account);
    }

    // ---- Views ----

    private ReturnView view(Row r, String viewer, Instant now) {
        boolean client = viewer.equals(r.client), priced = r.priced(now), byCode = r.byCode(), paid = r.paidAt != null;
        // A price that has run out is no price: the client asks again.
        String state = "priced".equals(r.state) && !priced ? "found" : r.state;
        boolean coming = Set.of("on_way", "arrived").contains(r.state);
        UUID driver = UUID.fromString(r.driver);
        return new ReturnView(UUID.fromString(r.id), UUID.fromString(r.incident), r.kind, UUID.fromString(r.reservation), client ? "client" : "driver", state,
                r.object, r.askedAt, r.changedAt,
                client && Set.of("found", "priced").contains(r.state) ? MAX_PLACES - r.places.size() : null,
                client ? priced || paid ? point(r, r.place, "place") : null : byCode ? point(r, r.place, "place") : null,
                client && (priced || paid) ? kilometres(r.metres) : null,
                client && (priced || paid) ? minutes(r.seconds) : null,
                client && (priced || paid) ? r.price : null,
                client && priced ? r.priceUntil : null,
                client && (priced || "paid".equals(r.state)) ? rides.carriesNow(driver) || returning(r) : null,
                client && byCode ? text(r, r.code, "code") : null,
                client && coming ? rides.positionNow(driver) : null,
                !client && paid ? r.driverXaf : null,
                !client && byCode ? MAX_CODE_FAILURES - r.failures : null,
                "arrived".equals(r.state) ? r.arrivedAt.plus(WAIT) : null,
                endedBy(r, client), r.endedAt);
    }
    /** Whoever a danger was reported about reads an ordinary end: his client gave up, or the assistance settled it. */
    private static String endedBy(Row r, boolean client) {
        if (r.end == null) return null;
        return switch (r.end) {
            case "code" -> "code";
            case "driver_gave_up" -> "driver";
            case "client_gave_up" -> "client";
            case "time" -> "time";
            case "danger", "account_closed" -> client ? "assistance" : "client";
            default -> "assistance";
        };
    }
    /** code, client, driver, assistance, time, danger or account_closed. */
    private static String endForAssistance(String end) {
        return "driver_gave_up".equals(end) ? "driver" : "client_gave_up".equals(end) ? "client" : end;
    }
    private AdminReturn adminView(Row r, Instant now) { return adminView(r, danger(r.client, r.driver), now); }
    private AdminReturn adminView(Row r, boolean danger, Instant now) {
        return new AdminReturn(UUID.fromString(r.id), UUID.fromString(r.incident), r.kind, UUID.fromString(r.reservation),
                "priced".equals(r.state) && !r.priced(now) ? "found" : r.state, r.object, danger, r.waits(now), r.decidable(now), r.askedAt, r.answeredAt,
                r.answeredBy, r.changedAt, r.metres, minutes(r.seconds), r.price, r.driverXaf, r.commission, r.priceUntil, r.paidAt, r.leftAt, r.arrivedAt,
                r.arrivedMetres, UNPAID.contains(r.state) && r.exhausted(), r.failures, r.dispute, endForAssistance(r.end), r.endedAt);
    }
    /** To the kilometre, one at least: nobody works out where the driver is from it. */
    static Integer kilometres(Integer metres) { return metres == null ? null : Math.max(1, (metres + 500) / 1000); }
    /** By five, rounded up: a finer time would say what the distance does not. */
    static Integer minutes(Integer seconds) { return seconds == null ? null : Math.max(5, (seconds + 299) / 300 * 5); }

    // ---- Helpers ----

    private static boolean mine(Row r, String account) { return r != null && (account.equals(r.client) || account.equals(r.driver)); }
    private boolean active(String account) {
        return !jdbc.queryForList("SELECT 1 FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", Integer.class, gate, account).isEmpty();
    }
    private Row row(String id, boolean lock) {
        return jdbc.query("SELECT * FROM lost_item_return WHERE gate_hash=? AND id=?" + (lock ? " FOR UPDATE" : ""), (rs, n) -> row(rs), gate, id)
                .stream().findFirst().orElse(null);
    }
    private static Row row(ResultSet rs) throws SQLException {
        String ride = rs.getString("ride_reservation_id"), places = rs.getString("places");
        return new Row(rs.getString("id"), rs.getString("incident_id"), rs.getString("reservation_kind"), ride != null ? ride : rs.getString("voyage_reservation_id"),
                rs.getString("client_account_id"), rs.getString("driver_account_id"), rs.getString("state"), rs.getString("object_kind"), at(rs, "created_at"), at(rs, "asked_at"),
                at(rs, "answered_at"), rs.getString("answered_by"), at(rs, "changed_at"), rs.getString("key_id"), rs.getBytes("start_cipher"),
                rs.getBytes("place_cipher"), rs.getBytes("code_cipher"), places == null ? List.of() : List.of(places.split(",")), rs.getInt("pricings"),
                rs.getObject("distance_metres", Integer.class), rs.getObject("trip_seconds", Integer.class), rs.getObject("price_xaf", Long.class),
                rs.getObject("commission_xaf", Long.class), rs.getObject("driver_xaf", Long.class), at(rs, "price_expires_at"), rs.getInt("code_failures"),
                at(rs, "paid_at"), at(rs, "left_at"), at(rs, "arrived_at"), rs.getObject("arrived_metres", Integer.class), at(rs, "ended_at"), rs.getString("dispute_reason"), rs.getString("end_reason"));
    }
    private static Instant at(ResultSet rs, String column) throws SQLException {
        LocalDateTime value = rs.getObject(column, LocalDateTime.class);
        return value == null ? null : value.toInstant(ZoneOffset.UTC);
    }
    private static String near(GeoPoint place) { return PersistentQuoteService.neighbourhood(place); }
    private String mark(String id, GeoPoint place) { return crypto.requestMac(id, "return-place-v1", near(place)); }
    private byte[] cipher(String id, String what, String value) {
        return crypto.encrypt(value.getBytes(StandardCharsets.US_ASCII), aad(id, what, crypto.keyId()));
    }
    private byte[] aad(String id, String what, String keyId) { return ProfileCrypto.aad("waka-lost-item-return-v1", gate, id, what, keyId); }
    /** Null once erased, or written under another key. */
    private String text(Row r, byte[] cipher, String what) {
        if (cipher == null || !crypto.keyId().equals(r.keyId)) return null;
        byte[] plain = crypto.decrypt(cipher, aad(r.id, what, r.keyId));
        try { return new String(plain, StandardCharsets.US_ASCII); } finally { Arrays.fill(plain, (byte) 0); }
    }
    private GeoPoint point(Row r, byte[] cipher, String what) {
        String value = text(r, cipher, what);
        if (value == null) return null;
        String[] parts = value.split(",");
        return new GeoPoint(new BigDecimal(parts[0]), new BigDecimal(parts[1]));
    }
    private static void tell(List<Runnable> told) {
        for (Runnable alert : told) {
            try { alert.run(); } catch (RuntimeException untold) { /* read when the application is opened */ }
        }
    }
    private static <T> T unwrap(Out<T> out) {
        if (out.adminRefusal != null) throw new AdminException(out.adminRefusal);
        if (out.refusal != null) throw new ReturnException(out.refusal);
        return out.value;
    }
    private static ReturnException invalid() { return new ReturnException(ReturnException.Code.INVALID_REQUEST); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    @Override public String toString() { return "LostItemReturns[REDACTED]"; }
}
