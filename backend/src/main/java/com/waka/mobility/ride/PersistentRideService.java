package com.waka.mobility.ride;

import com.waka.drivers.DriverAccessService;
import com.waka.geo.GeoPoint;
import com.waka.geo.PickupTimeProvider;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.ride.DriverChoice.Candidate;
import com.waka.notifications.ClientAlerts;
import com.waka.notifications.ScreenSignals;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.function.BooleanSupplier;
import java.util.function.Function;
import java.util.function.IntSupplier;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R13 city rides: driver presence, a search on the client's quote, one proposal at a time to the
 * closest eligible driver by road time, acceptance creating the single active reservation of the car,
 * then arrival, boarding by code, end of ride and cancellations (R08: full refund before boarding).
 * Road times come from the maps provider, called outside transactions. No money moves here.
 * Not assembled by default.
 */
public final class PersistentRideService {
    public static final Duration SEARCH = Duration.ofMinutes(2), PROPOSAL = Duration.ofSeconds(30),
            POSITION_FRESHNESS = Duration.ofSeconds(60), PAYMENT_WINDOW = Duration.ofMinutes(3), WAIT = Duration.ofMinutes(5),
            /** Revised R15 (1 Nov 2026): a client refused (or left unanswered) comes back to that driver after this pause. */
            REPROPOSE = Duration.ofSeconds(60);
    public static final int MAX_PICKUP_SECONDS = 600;
    /**
     * Founder, 16 December 2026 (« 12 min 30 »): Mapbox announces times about 25 % longer than Google on the same trips,
     * so the same drivers stay within reach when the road times are Mapbox's.
     */
    public static final int MAX_PICKUP_SECONDS_MAPBOX = 750;
    /**
     * R15 (revised by the founder, 31 October 2026): a client "on the way" may leave the driver at most this much
     * farther from his direction than the client's pickup does; the detour itself is shown, not capped.
     */
    public static final int MAX_AWAY_SECONDS = 120;
    /**
     * Cost audit of 11 December 2026 (founder: « Réduire les appels »): a driver farther than this in a straight line
     * cannot be within the 10-minute pickup by road (it would take 90 km/h on average, in a straight line), so he is set aside
     * without a maps call. Since the same day, drivers are online all over Cameroon.
     */
    static final double MAX_PICKUP_STRAIGHT_METRES = 15_000;
    /** Wrong boarding codes accepted per ride before boarding locks (as for voyages). */
    static final int MAX_BOARDING_FAILURES = 10;
    private static final Set<String> ACTIVE = Set.of("awaiting_payment", "confirmed", "driver_arrived", "boarded");
    /** States in which the client sees the car: coming to him, then taking him to his drop-off. */
    private static final Set<String> FOLLOWED = Set.of("awaiting_payment", "confirmed", "driver_arrived", "boarded");
    /** Founder, 15 December 2026 (« Comme Google Maps »): the time left shown to the client, and the alert two minutes before. */
    static final int NEAR_SECONDS = 120, MAX_ETA_SECONDS = 86_400;
    /** About 25 km/h in town, as the straight-line pickup time used when Google is not configured. */
    static final double TOWN_METRES_PER_SECOND = 6.94;
    /**
     * Founder, 15 December 2026 (« Rappel, puis fin à 2 h », « Rembourser à 2 h »): the driver is reminded of a ride still
     * open {@link #FINISH_REMINDER} after its expected end (boarding plus the trip at {@link #TOWN_METRES_PER_SECOND});
     * {@link #CLOSED_AFTER} after that end it finishes by itself, the driver paid. A paid ride nobody boarded is cancelled by
     * itself, its client refunded, {@link #CLOSED_AFTER} after the end of its payment time (three minutes after the payment
     * at most). Same day (« oui mais apres 5min »): {@link #CODE_REMINDER} after the payment, its driver is reminded once
     * that without the client's code he is not paid.
     */
    static final Duration CODE_REMINDER = Duration.ofMinutes(5), FINISH_REMINDER = Duration.ofMinutes(15), CLOSED_AFTER = Duration.ofHours(2);

    /**
     * {@code driverPosition}/{@code driverPositionAt}: for the client only, from acceptance until the drop-off, and only
     * when the driver's position is less than a minute old; otherwise null. {@code etaSeconds}: for the client only, the
     * time left until the driver reaches him, then until the drop-off (0 once arrived; null when unknown); it is estimated
     * from the driver's position, never by a maps call. {@code route}: the
     * trip's road shape kept from the quote (encoded polyline, display only), or null; it never costs a maps call.
     * {@code driver}: for the client only, once the ride is paid and until the drop-off, who to look for; otherwise null.
     * {@code clientFirstName}: for the driver only, at the same moments, the first name or nickname the client chose (else the
     * first word of his name), nothing else; or null.
     * {@code clientIdentityVerified} (K84): true when the team accepted this client's identity video, for the driver who asks
     * for it, at the moments of the first name; otherwise absent, so that nobody is ever shown as « not verified ».
     */
    public record RideView(UUID reservationId, String mode, int seats, long priceXaf, long driverXaf, String state,
            Instant holdExpiresAt, Instant arrivedAt, String viewerRole, String boardingCode, Long refundXaf,
            GeoPoint pickup, GeoPoint dropoff, GeoPoint driverPosition, Instant driverPositionAt, String route, DriverCard driver,
            String clientFirstName, long discountXaf, MeetingProposal meetingProposal, int messagesFromOther, Integer etaSeconds,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Boolean clientIdentityVerified) {
        /** Without the client's identity: what every reading gives unless the driver's app asks for it. */
        public RideView(UUID reservationId, String mode, int seats, long priceXaf, long driverXaf, String state, Instant holdExpiresAt,
                Instant arrivedAt, String viewerRole, String boardingCode, Long refundXaf, GeoPoint pickup, GeoPoint dropoff,
                GeoPoint driverPosition, Instant driverPositionAt, String route, DriverCard driver, String clientFirstName, long discountXaf,
                MeetingProposal meetingProposal, int messagesFromOther, Integer etaSeconds) {
            this(reservationId, mode, seats, priceXaf, driverXaf, state, holdExpiresAt, arrivedAt, viewerRole, boardingCode, refundXaf, pickup,
                    dropoff, driverPosition, driverPositionAt, route, driver, clientFirstName, discountXaf, meetingProposal, messagesFromOther,
                    etaSeconds, null);
        }
        private RideView verified() {
            return new RideView(reservationId, mode, seats, priceXaf, driverXaf, state, holdExpiresAt, arrivedAt, viewerRole, boardingCode, refundXaf,
                    pickup, dropoff, driverPosition, driverPositionAt, route, driver, clientFirstName, discountXaf, meetingProposal,
                    messagesFromOther, etaSeconds, true);
        }
        @Override public String toString() { return "RideView[REDACTED]"; }
    }
    /**
     * A meeting point proposed by {@code by} (client or driver) and not yet answered by the other (founder, 9 December
     * 2026). {@code pickup} of the ride stays the agreed point until the other accepts; null when there is none, or once
     * the driver has arrived.
     */
    public record MeetingProposal(GeoPoint point, String by, Instant at) {
        @Override public String toString() { return "MeetingProposal[REDACTED]"; }
    }
    /** At most this far from the ordered departure, and this many proposals per ride (no spam, the price unchanged). */
    static final double MEETING_RADIUS_METRES = 500;
    static final int MAX_MEETING_CHANGES = 6;
    /** Before the driver is there: once arrived, the point no longer moves. */
    private static final Set<String> MEETING_STATES = Set.of("awaiting_payment", "confirmed");
    /**
     * What the paying client needs to find his car, and nothing more (no phone, no full name): the driver's first name,
     * the vehicle (make and model), its colour and plate as declared in the approved file. Each may be null.
     * {@code vehicleCondition} (founder, 11 December 2026): the condition of this car as validated by an examiner, 1
     * Correct, 2 Bon or 3 Excellent; null without one. Never a level still waiting, never for another car.
     * {@code taxi} (founder, 11 December 2026): the driver works as a taxi, so the app draws the TAXI sign on his car.
     */
    public record DriverCard(String firstName, String vehicle, String color, String plate, Integer vehicleCondition, boolean taxi) {
        /** From the car declared in an approved file, null when it is not known. */
        public static DriverCard of(String firstName, com.waka.identity.admission.VehicleFields car, Integer condition, boolean taxi) {
            String model = car == null ? null : String.join(" ", java.util.stream.Stream.of(car.brand(), car.model())
                    .filter(v -> v != null && !v.isBlank()).toList());
            return new DriverCard(firstName, model == null || model.isEmpty() ? null : model, car == null ? null : car.color(),
                    car == null ? null : car.registration(), condition, taxi);
        }
        @Override public String toString() { return "DriverCard[REDACTED]"; }
    }
    public record SearchView(UUID searchId, String state, Instant expiresAt, boolean proposalPending, RideView ride,
            boolean idempotentReplay) { }
    /**
     * {@code driverXaf}: what the driver earns, the only amount he sees (never the client's price, founder 9 December 2026).
     * {@code detourSeconds}: R15 detour this client adds to a driver heading somewhere; 0 for a driver without direction.
     * {@code route}: the client's trip by road kept from the quote (blue on the driver's map), or null; no maps call.
     */
    public record ProposalView(UUID proposalId, String mode, int seats, long driverXaf, int pickupSeconds,
            Instant expiresAt, GeoPoint pickup, GeoPoint dropoff, int detourSeconds, String route) {
        @Override public String toString() { return "ProposalView[REDACTED]"; }
    }
    /**
     * Shapes drawn on the driver's map for a proposal (encoded polylines, display only): {@code normal} his route to his
     * direction (null without one), {@code client} the client's trip, {@code combined} his route with this client.
     */
    public record ProposalPaths(String normal, String client, String combined) { }
    /**
     * {@code destination}: the direction the driver gave (R15), or null. {@code route}: without a client, his road route to it
     * (encoded polyline, display only), else null: {@code plan} then goes through his clients to the same direction.
     */
    public record PresenceView(boolean online, Instant positionAt, GeoPoint destination, String route, String plan, List<StopView> stops) {
        public PresenceView(boolean online, Instant positionAt, GeoPoint destination, String route) {
            this(online, positionAt, destination, route, null, List.of());
        }
        @Override public String toString() { return "PresenceView[REDACTED]"; }
    }
    /**
     * One stop of the driver's tour: {@code pickup} or {@code dropoff} of a ride he carries. The tour ({@code plan} in the
     * presence, drawn in yellow) goes through them in this order, then to his direction if he gave one.
     */
    public record StopView(String kind, UUID reservationId, GeoPoint point) {
        @Override public String toString() { return "StopView[REDACTED]"; }
    }
    private record Out<T>(T value, RideException.Code refusal) { }
    /** What the car already carries: active reservations, their seats, a VIP among them. */
    private record Load(int active, int seats, boolean vip) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final PersistentQuoteService quotes;
    private final JdbcFareScheduleRepository fares;
    private final PickupTimeProvider pickupTimes;
    private final DriverChoice choice;
    private final RoutePathProvider paths;
    /**
     * Founder, 20 December 2026: the lines kept for each map apart, so that what was drawn for one map's screen is never
     * given to a screen showing the other ({@link com.waka.geo.MapScreen}).
     */
    private final Map<com.waka.geo.MapProvider, DriverRoads> roads = new java.util.EnumMap<>(com.waka.geo.MapProvider.class);
    private final OnboardRoutes onboardRoutes = new OnboardRoutes();
    private final Map<com.waka.geo.MapProvider, DriverTrips> driverTrips = new java.util.EnumMap<>(com.waka.geo.MapProvider.class);
    /** The way of each paid ride's driver to his client, as that client sees it; by default the drivers' maps service. */
    private volatile RoutePathProvider clientPaths;
    private volatile Map<com.waka.geo.MapProvider, DriverRoads> waysToClients;
    /** The driver's name for his card; null when not assembled (the card then has no first name). */
    private final PersistentProfileService profiles;
    /** Route shapes are asked once per proposal, then reused on every refresh (the driver's screen polls). */
    private final Map<String, ProposalPaths> pathCache = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, ProposalPaths> eldest) { return size() > 200; }
    });
    private final ProfileCrypto crypto;
    private final PricingEngine engine = new PricingEngine();
    private final SecureRandom random = new SecureRandom();
    private final Clock clock;
    private final String gate;
    /** Phone alerts to drivers (founder, 4 December 2026); null when not assembled (tests, no Firebase). */
    private volatile com.waka.notifications.DriverAlerts alerts;
    /** Tells the client his driver is near, then there (founder, 15 December 2026); null when not assembled. */
    private volatile ClientAlerts clientAlerts;

    /** Alerts the driver chosen for a ride, the drivers around when nobody online can take the client, and the client. */
    public void useAlerts(com.waka.notifications.DriverAlerts alerts) {
        this.alerts = alerts;
        this.clientAlerts = alerts;
    }
    public void useClientAlerts(ClientAlerts alerts) { this.clientAlerts = alerts; }
    /** Tells the open screens that something changed (founder, 15 December 2026); nobody listens to this one when not assembled. */
    private volatile ScreenSignals signals = new ScreenSignals();
    public void useSignals(ScreenSignals signals) { this.signals = Objects.requireNonNull(signals); }
    /**
     * The open searches and the drivers online, read once for all the phones that ask within this time. Only for what is
     * shown or weighed; taking a client, or proposing him to a driver, reads their own rows again. Zero when not assembled.
     */
    private volatile SharedReading<List<Open>> openSearches = new SharedReading<>(Duration.ZERO);
    private volatile SharedReading<List<Candidate>> onlineDrivers = new SharedReading<>(Duration.ZERO);
    /**
     * Whether a driver may drive, and the seats of his car: seven questions to the database each time. The same rule: an
     * offer, an answer or a client taken on the way reads his file again ({@link #offeredSeats}). Only « yes » is kept:
     * a driver who has just been approved, or has just paid, never waits.
     */
    private record Rights(boolean drives, Integer seats) { }
    private volatile SharedReading.Each<String, Rights> rightsOf = new SharedReading.Each<>(Duration.ZERO, 0);
    /** What each car carries now; none for the cars that carry nobody. */
    private volatile SharedReading<Map<String, Load>> carsLoaded = new SharedReading<>(Duration.ZERO);
    /**
     * The rides that wait to be paid, and until when: read again every second or two for everybody, instead of by each screen
     * (founder, 16 December 2026: 2 500 people at once). A ride has three minutes to be paid, so none runs out before it is
     * seen here; one paid meanwhile is found paid in the queue, which alone ends a ride.
     */
    private record Unpaid(String client, String driver, Instant until) {
        @Override public String toString() { return "Unpaid[REDACTED]"; }
    }
    private volatile SharedReading<List<Unpaid>> unpaid = new SharedReading<>(Duration.ZERO);
    private List<Unpaid> unpaidRides() {
        return jdbc.query("SELECT client_account_id,driver_account_id,hold_expires_at FROM ride_reservation WHERE gate_hash=? AND state='awaiting_payment'",
                (rs, n) -> new Unpaid(rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class))), gate);
    }
    /** The driver as his client sees him (first name, car, plate). */
    private volatile SharedReading.Each<UUID, DriverCard> cards = new SharedReading.Each<>(Duration.ZERO, 0);
    /** The first name or nickname the client chose, as his driver sees it. */
    private volatile SharedReading.Each<UUID, Optional<String>> names = new SharedReading.Each<>(Duration.ZERO, 0);
    /** What a client ordered: written once, never changed. */
    private record Order(UUID client, UUID quote) { }
    private volatile SharedReading.Each<Order, PersistentQuoteService.QuoteForRide> orders = new SharedReading.Each<>(Duration.ZERO, 0);
    /** While one of the phones reads a list again, the others go on with the former one this much longer at most. */
    private static final Duration WHILE_READ_AGAIN = Duration.ofSeconds(1);
    /** @param rights also for the driver's card shown to his client, and the client's name shown to his driver */
    public void shareReadings(Duration searches, Duration drivers, Duration rights) {
        openSearches = new SharedReading<>(searches, WHILE_READ_AGAIN);
        onlineDrivers = new SharedReading<>(drivers, WHILE_READ_AGAIN);
        carsLoaded = new SharedReading<>(drivers, WHILE_READ_AGAIN);
        unpaid = new SharedReading<>(drivers, WHILE_READ_AGAIN);
        rightsOf = new SharedReading.Each<>(rights, 5_000, Rights::drives);
        cards = new SharedReading.Each<>(rights, 5_000);
        names = new SharedReading.Each<>(rights, 5_000, Optional::isPresent);
        orders = new SharedReading.Each<>(rights.multipliedBy(10), 5_000, Objects::nonNull);
    }
    /** Positions, names, plates and places leave the memory once they can no longer be shown, an account closed included. */
    public void forgetOldReadings() {
        Instant now = micros(clock.instant());
        openSearches.forget(now);
        onlineDrivers.forget(now);
        carsLoaded.forget(now);
        unpaid.forget(now);
        rightsOf.forget(now);
        cards.forget(now);
        names.forget(now);
        orders.forget(now);
        forgetSearches(now);
    }
    /** The car on the client's map: told when it has moved by this much since its last position. */
    private static final double MOVED_METRES = 10;

    public PersistentRideService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentQuoteService quotes, JdbcFareScheduleRepository fares, PickupTimeProvider pickupTimes, ProfileCrypto crypto, Clock clock) {
        this(sessions, jdbc, applications, quotes, fares, pickupTimes, RoutePathProvider.STRAIGHT, crypto, clock);
    }

    public PersistentRideService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentQuoteService quotes, JdbcFareScheduleRepository fares, PickupTimeProvider pickupTimes, RoutePathProvider paths,
            ProfileCrypto crypto, Clock clock) {
        this(sessions, jdbc, applications, quotes, fares, pickupTimes, paths, null, crypto, clock);
    }

    public PersistentRideService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentQuoteService quotes, JdbcFareScheduleRepository fares, PickupTimeProvider pickupTimes, RoutePathProvider paths,
            PersistentProfileService profiles, ProfileCrypto crypto, Clock clock) {
        this.profiles = profiles;
        this.paths = Objects.requireNonNull(paths);
        for (com.waka.geo.MapProvider screen : com.waka.geo.MapProvider.values()) {
            this.driverTrips.put(screen, new DriverTrips(this.paths));
            this.roads.put(screen, new DriverRoads(paths));
        }
        clientsSeeRoadsOf(paths);
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        this.quotes = Objects.requireNonNull(quotes);
        this.fares = Objects.requireNonNull(fares);
        this.pickupTimes = Objects.requireNonNull(pickupTimes);
        this.choice = new DriverChoice(pickupTimes);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(Objects.requireNonNull(clock))) {
            throw new IllegalArgumentException("RIDE_DEPENDENCIES_MISMATCH");
        }
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("RIDE_SESSION_KEY_REUSE");
        this.clock = clock;
        gate = sessions.identityGateHash();
    }

    // ---- Driver presence (A17) ----

    /** Online with a position taken now by the server clock, or offline (the position is then erased). */
    public PresenceView presence(char[] token, String client, boolean online, GeoPoint position) {
        return presence(token, client, online, position, null);
    }

    /**
     * R15: with a {@code destination}, the driver receives only shared clients on his way; without one, he is available
     * as in R13. Each update gives the direction again (none means no direction); going offline erases both points.
     */
    public PresenceView presence(char[] token, String client, boolean online, GeoPoint position, GeoPoint destination) {
        if (online && position == null) throw invalid();
        GeoPoint direction = online ? destination : null;
        record Saved(AuthenticatedSession session, String driver, Instant positionAt, List<StopView> stops, boolean wasOnline, boolean frozen,
                GeoPoint lastSeen, Instant now, List<Near> near, List<Ending> ending, List<UUID> following, Map<UUID, UUID> aboard) { }
        Saved saved = readRides(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            if (online) {
                // A trial over or a paper expired in the middle of a ride: his client goes on seeing the car until the end. No new
                // ride comes to him meanwhile: every offer, answer and client taken on the way asks for his rights again.
                // So does the client who paid him to bring something back (K116).
                if (!rightsOf.read(actor, now, at -> rights(actor, at)).drives() && !carries(actor) && !bringsBack(actor)) {
                    return new Out<Saved>(null, RideException.Code.DRIVER_NOT_ALLOWED);
                }
            }
            // Before it is overwritten: was he online, and where (fresh within ten minutes) when he goes offline now.
            record Before(boolean online, boolean frozen, GeoPoint position, GeoPoint here) { }
            Before before = jdbc.query("SELECT online,key_id,position_cipher,position_at FROM driver_presence WHERE gate_hash=? AND account_id=?",
                    (rs, n) -> {
                        boolean was = rs.getInt(1) == 1;
                        LocalDateTime at = rs.getObject(4, LocalDateTime.class);
                        GeoPoint here = rs.getBytes(3) != null && crypto.keyId().equals(rs.getString(2))
                                ? point(crypto.decrypt(rs.getBytes(3), positionAad(actor, rs.getString(2)))) : null;
                        GeoPoint last = !online && was && at != null && !instant(at).isBefore(now.minus(Duration.ofMinutes(10))) ? here : null;
                        return new Before(was, was && at != null && instant(at).isBefore(now.minus(POSITION_FRESHNESS)), last, here);
                    }, gate, actor).stream().findFirst().orElse(new Before(false, false, null, null));
            List<StopView> stops = new ArrayList<>();
            List<Near> near = new ArrayList<>();
            List<Ending> ending = new ArrayList<>();
            List<UUID> following = new ArrayList<>();
            Map<UUID, UUID> aboard = new HashMap<>();
            if (online) {
                boolean moved = before.here() == null || metres(before.here(), position) >= MOVED_METRES;
                // Only what his way needs: neither the prices, nor his clients' names, nor their messages.
                for (Carried ride : carried(actor)) {
                    if (moved) following.add(ride.client());
                    var quote = ordered(ride.client(), ride.quote());
                    GeoPoint pickup = pickup(ride.id(), ride.meeting(), ride.keyId(), quote);
                    near(ride, quote, pickup, position).ifPresent(near::add);
                    ending(ride, quote, position).ifPresent(ending::add);
                    UUID id = UUID.fromString(ride.id());
                    if (!"boarded".equals(ride.state())) stops.add(new StopView("pickup", id, pickup));
                    else aboard.put(id, ride.client());
                    stops.add(new StopView("dropoff", id, quote.destination()));
                }
            }
            return new Out<>(new Saved(session, actor, online ? now : null, stops, before.online(), before.frozen(), before.position(), now, near, ending, following, aboard), null);
        });
        keepPresence(saved.session(), online, position, direction, saved.now());
        for (Near n : saved.near()) if (markNear(n, saved.now())) tell(a -> a.driverNear(n.client(), n.minutes()));
        for (Ending e : saved.ending()) {
            if (!markEnding(e, saved.now())) continue;
            UUID driver = UUID.fromString(saved.driver());
            tell(a -> { if (e.left()) a.rideLeftOpen(driver); else a.rideEnding(driver, e.client()); });
        }
        var alerting = alerts;
        if (alerting != null) {
            try {
                if (online && (!saved.wasOnline() || saved.frozen())) alerting.wentOnline(UUID.fromString(saved.driver()));
                if (!online && saved.lastSeen() != null) alerting.wentOffline(UUID.fromString(saved.driver()), saved.lastSeen(), saved.now());
            } catch (RuntimeException ignored) { /* an alert area never blocks going online or offline */ }
        }
        // The drawn routes are asked outside the transaction, like every maps call.
        List<StopView> tour = online ? order(position, saved.stops()) : List.of();
        var drawing = roads.get(com.waka.geo.MapScreen.current()).drawing(saved.driver(), position, tour, direction, saved.now());
        String road = drawing.path();
        // A newly accepted stop can change the road while the car is stationary. Wake passengers
        // only after the visible part of that road is ready, including for this same position.
        var following = new java.util.LinkedHashSet<>(saved.following());
        following.addAll(onboardRoutes.publish(saved.now(), tour, drawing, saved.aboard()));
        for (UUID passenger : following) signals.changed(passenger, ScreenSignals.Part.RIDES);
        return new PresenceView(online, saved.positionAt(), direction, tour.isEmpty() ? road : null,
                tour.isEmpty() ? null : road, tour);
    }

    /**
     * The driver's presence row, his own, written beside the queue (founder, 15 December 2026, « ouvre plusieurs caisses »):
     * his phone sends it every few seconds and nobody waits for it. Every decision reads it again in the queue. The latest
     * request wins, by the server's time when it started, whichever ends last: a position still being written never brings
     * back online a driver who went offline after it.
     */
    private void keepPresence(AuthenticatedSession session, boolean online, GeoPoint position, GeoPoint direction, Instant now) {
        String actor = session.accountId().toString();
        byte[] cipher = online ? crypto.encrypt(position.canonical().getBytes(StandardCharsets.US_ASCII), positionAad(actor, crypto.keyId())) : null;
        byte[] towards = direction == null ? null
                : crypto.encrypt(direction.canonical().getBytes(StandardCharsets.US_ASCII), destinationAad(actor, crypto.keyId()));
        // updated_at comes last: MySQL assigns from left to right, and the others compare with the time kept so far.
        sessions.writeOwnRow(session, "driver_presence", "gate_hash,account_id,online,key_id,position_cipher,position_at,destination_cipher,updated_at",
                KEEP_LATEST,
                gate, actor, online ? 1 : 0, crypto.keyId(), cipher, online ? sql(now) : null, towards, sql(now));
    }

    private record Near(String ride, UUID client, int minutes) {
        @Override public String toString() { return "Near[REDACTED]"; }
    }

    /** Its own columns by their full names: the session and the account are read in the same statement. */
    private static final String KEEP_LATEST = "ON DUPLICATE KEY UPDATE " + java.util.stream.Stream.of("online", "key_id", "position_cipher", "position_at", "destination_cipher")
            .map(column -> "%1$s=IF(VALUES(updated_at)>=driver_presence.updated_at,VALUES(%1$s),driver_presence.%1$s)".formatted(column))
            .collect(java.util.stream.Collectors.joining(",")) + ",updated_at=GREATEST(driver_presence.updated_at,VALUES(updated_at))";

    /** The rides this driver has under way, oldest first. */
    private List<Carried> carried(String driver) {
        return jdbc.query("SELECT r.id,r.client_account_id,r.state,r.near_alert_at IS NULL,r.meeting_cipher,r.key_id,s.quote_id,"
                + "r.finish_near_at IS NULL,r.finish_left_at IS NULL "
                + "FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id WHERE r.gate_hash=? AND r.driver_account_id=? "
                + "AND r.active_marker=1 AND r.state IN ('awaiting_payment','confirmed','driver_arrived','boarded') ORDER BY r.created_at LIMIT 5",
                (rs, n) -> new Carried(rs.getString(1), UUID.fromString(rs.getString(2)), rs.getString(3), rs.getBoolean(4), rs.getBytes(5),
                        rs.getString(6), UUID.fromString(rs.getString(7)), rs.getBoolean(8), rs.getBoolean(9)), gate, driver);
    }

    // ---- The paid return of something forgotten (K116, founder, 31 December 2026) ----

    /**
     * « Juste après sa course en cours »: where the driver's rides under way end (the last drop-off of his tour, seen from
     * {@code here} when it is known), or null when he carries and awaits nobody. Inside the caller's transaction.
     */
    public GeoPoint lastArrival(UUID driver, GeoPoint here) {
        List<StopView> stops = new ArrayList<>();
        for (Carried ride : carried(driver.toString())) {
            var quote = ordered(ride.client(), ride.quote());
            UUID id = UUID.fromString(ride.id());
            if (!"boarded".equals(ride.state())) stops.add(new StopView("pickup", id, pickup(ride.id(), ride.meeting(), ride.keyId(), quote)));
            stops.add(new StopView("dropoff", id, quote.destination()));
        }
        return stops.isEmpty() ? null : order(here != null ? here : stops.getFirst().point(), stops).getLast().point();
    }
    /** Whether this driver has a ride under way, its client on board or awaited. */
    public boolean carriesNow(UUID driver) { return carries(driver.toString()); }
    /** Where this driver is, less than a minute old, or null: for the client he is on his way to, and for nobody else. */
    public GeoPoint positionNow(UUID driver) {
        Seen seen = driverPosition(driver.toString());
        return seen == null ? null : seen.position();
    }
    /** The road of the car to where the object is awaited, on the client's map, within the limits of the rides' own ({@link #driverWay}). */
    public DriverWay wayBack(UUID returnId, GeoPoint car, GeoPoint place) {
        if (car == null || place == null || !clientPaths.spare()) return new DriverWay(null);
        return new DriverWay(waysToClients.get(com.waka.geo.MapScreen.current()).road(returnId.toString(), car,
                List.of(new StopView("dropoff", returnId, place)), null, micros(clock.instant())));
    }
    private static final String BRINGS_BACK = "SELECT 1 FROM lost_item_return WHERE gate_hash=? AND driver_account_id=? AND state IN ('paid','on_way','arrived') LIMIT 1";
    /** Paid to bring something back to a client, and not there yet: until then no other ride is his. */
    private boolean bringsBack(String driver) { return !jdbc.queryForList(BRINGS_BACK, Integer.class, gate, driver).isEmpty(); }

    /** {@code toEnd}: he was not told yet to end it at the arrival; {@code toAsk}: nor asked whether he forgot. */
    private record Carried(String id, UUID client, String state, boolean toTell, byte[] meeting, String keyId, UUID quote, boolean toEnd, boolean toAsk) {
        @Override public String toString() { return "Carried[REDACTED]"; }
    }

    /** The client of this paid ride, when his driver, now at {@code position}, is two minutes away or less and he was not told yet. */
    private static Optional<Near> near(Carried ride, PersistentQuoteService.QuoteForRide quote, GeoPoint pickup, GeoPoint position) {
        if (!"confirmed".equals(ride.state()) || !ride.toTell()) return Optional.empty();
        int eta = etaSeconds(position, pickup, roadFactor(quote.origin(), quote.destination(), quote.distanceMetres()));
        if (eta > NEAR_SECONDS) return Optional.empty();
        return Optional.of(new Near(ride.id(), ride.client(), Math.max(1, (eta + 59) / 60)));
    }
    /** One statement marks the ride: the driver's position comes every few seconds, the alert leaves once. */
    private boolean markNear(Near near, Instant now) {
        try {
            return jdbc.update("UPDATE ride_reservation SET near_alert_at=? WHERE gate_hash=? AND id=? AND near_alert_at IS NULL "
                    + "AND state='confirmed'", sql(now), gate, near.ride()) == 1;
        } catch (org.springframework.dao.DataAccessException busy) { return false; /* his next position tells the client */ }
    }

    /**
     * Founder, 1 January 2027 (« toujours avertir au chauffeur de terminer la course au moment T où il dépose le client »): this
     * near the arrival, his client on board, the driver is told once to end the ride there. Driven away again, farther than
     * {@link #ARRIVAL_METRES}, with the ride still open, he is asked once whether he forgot.
     */
    public static final int FINISH_NEAR_METRES = 150;
    private record Ending(String ride, UUID client, boolean left) {
        @Override public String toString() { return "Ending[REDACTED]"; }
    }
    private static Optional<Ending> ending(Carried ride, PersistentQuoteService.QuoteForRide quote, GeoPoint position) {
        if (!"boarded".equals(ride.state()) || !ride.toEnd() && !ride.toAsk()) return Optional.empty();
        double away = metres(position, quote.destination());
        if (ride.toEnd()) {
            // Never more than half of the ride: a very short one would say it before it starts.
            return away <= Math.min(FINISH_NEAR_METRES, metres(quote.origin(), quote.destination()) / 2)
                    ? Optional.of(new Ending(ride.id(), ride.client(), false)) : Optional.empty();
        }
        return away > ARRIVAL_METRES ? Optional.of(new Ending(ride.id(), ride.client(), true)) : Optional.empty();
    }
    /** One statement marks the ride, as in {@link #markNear}: each of the two leaves once. */
    private boolean markEnding(Ending ending, Instant now) {
        String mark = ending.left() ? "finish_left_at" : "finish_near_at";
        try {
            return jdbc.update("UPDATE ride_reservation SET " + mark + "=? WHERE gate_hash=? AND id=? AND " + mark + " IS NULL "
                    + "AND state='boarded'", sql(now), gate, ending.ride()) == 1;
        } catch (org.springframework.dao.DataAccessException busy) { return false; /* his next position tells him */ }
    }

    private void tell(java.util.function.Consumer<ClientAlerts> alert) {
        ClientAlerts client = clientAlerts;
        if (client == null) return;
        try { alert.accept(client); } catch (RuntimeException ignored) { /* an alert never blocks the ride */ }
    }

    /**
     * Seconds left from one point to another: the straight line, lengthened as the ride's own quote was (its road distance
     * against its straight line), at about 25 km/h. Free: no maps call, so it can follow every position of the driver.
     */
    static int etaSeconds(GeoPoint from, GeoPoint to, double roadFactor) {
        return (int) Math.min(MAX_ETA_SECONDS, Math.ceil(metres(from, to) * roadFactor / TOWN_METRES_PER_SECOND));
    }

    /** How much longer the road of this quote is than its straight line, between 1.1 and 1.8; 1.3 when it cannot be told. */
    static double roadFactor(GeoPoint origin, GeoPoint destination, int roadMetres) {
        double straight = metres(origin, destination);
        if (straight < 300 || roadMetres <= 0) return 1.3;
        return Math.max(1.1, Math.min(1.8, roadMetres / straight));
    }

    /**
     * The order of the stops: each time the nearest one (straight line) that may come next, a drop-off only after its
     * pickup. Good enough for a few clients in town; the driver may still choose his own way.
     */
    static List<StopView> order(GeoPoint from, List<StopView> stops) {
        List<StopView> left = new ArrayList<>(stops), tour = new ArrayList<>();
        GeoPoint here = from;
        while (!left.isEmpty()) {
            StopView best = null;
            double bestDistance = Double.MAX_VALUE;
            for (StopView stop : left) {
                boolean waiting = "dropoff".equals(stop.kind()) && left.stream()
                        .anyMatch(o -> "pickup".equals(o.kind()) && o.reservationId().equals(stop.reservationId()));
                if (waiting) continue;
                double dLat = stop.point().latitude().doubleValue() - here.latitude().doubleValue();
                double dLon = stop.point().longitude().doubleValue() - here.longitude().doubleValue();
                double distance = dLat * dLat + dLon * dLon;
                if (distance < bestDistance) { bestDistance = distance; best = stop; }
            }
            tour.add(best);
            left.remove(best);
            here = best.point();
        }
        return List.copyOf(tour);
    }

    // ---- Client search (A09-A11) ----

    private volatile java.util.function.Consumer<com.waka.controls.AppService> open = service -> { };
    public void askingFirst(java.util.function.Consumer<com.waka.controls.AppService> open) { this.open = Objects.requireNonNull(open); }

    /** A09: a search on the client's own valid quote, two minutes within the quote validity. */
    public SearchView search(char[] token, String client, UUID key, UUID quoteId) {
        if (key == null || quoteId == null) throw invalid();
        record Kept(UUID id, boolean replay, PersistentSessionService.AuthenticatedSession session, GeoPoint departure) { }
        Kept kept = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "ride-search-v1", key + "|" + quoteId);
            // Two questions, each with its own index: asked together with OR, every search ever made was read (15 December 2026).
            var previous = jdbc.query("SELECT id FROM ride_search WHERE gate_hash=? AND request_mac=?", (rs, n) -> rs.getString(1), gate, request);
            if (previous.isEmpty()) {
                previous = jdbc.query("SELECT id FROM ride_search WHERE gate_hash=? AND quote_id=? AND client_account_id=?",
                        (rs, n) -> rs.getString(1), gate, quoteId.toString(), actor);
            }
            Instant now = micros(session.serverTime());
            if (!previous.isEmpty()) return new Out<>(new Kept(UUID.fromString(previous.getFirst()), true, session, null), null);
            var quote = quotes.forRideLocked(session.accountId(), quoteId);
            if (quote == null) return new Out<Kept>(null, RideException.Code.NOT_FOUND);
            if (!now.isBefore(quote.expiresAt())) return new Out<Kept>(null, RideException.Code.QUOTE_EXPIRED);
            // Founder, 21 December 2026: nothing new while he keeps the rides, or the VIP, on hold; what runs goes on.
            open.accept(com.waka.controls.AppService.RIDES);
            if ("vip".equals(quote.mode())) open.accept(com.waka.controls.AppService.VIP);
            Instant expires = earliest(now.plus(SEARCH), quote.expiresAt());
            // One search at a time per client: a new one ends the others, so two drivers can never accept the same person.
            offeredOnceKept(actor, now);
            jdbc.update("UPDATE ride_search SET state='cancelled' WHERE gate_hash=? AND client_account_id=? AND state='searching'", gate, actor);
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,request_mac,created_at,expires_at) VALUES (?,?,?,?,'searching',?,?,?)",
                    gate, id, quoteId.toString(), actor, request, sql(now), sql(expires));
            return new Out<>(new Kept(UUID.fromString(id), false, session, quote.origin()), null);
        }));
        // Founder, 7 December 2026: without the phone's position, the departure gives the client's zone of connection.
        // A count for the team never stops a ride, and nobody waits for it (15 December 2026): written after the search.
        if (!kept.replay()) {
            try {
                sessions.writeOwn(kept.session(), () -> com.waka.identity.admin.ConnectionZones.fromRide(jdbc, gate,
                        kept.session().accountId().toString(), kept.departure(), micros(kept.session().serverTime())));
            } catch (com.waka.identity.session.SessionException ignored) { /* the town waits for the next ride */ }
        }
        advance(ofClient(token, client), kept.id());
        return read(token, client, kept.id(), kept.replay());
    }

    /** A10: the client's search; reading it also sends the next proposal when none is pending and time remains. */
    public SearchView readSearch(char[] token, String client, UUID searchId) {
        if (searchId == null) throw invalid();
        advance(ofClient(token, client), searchId);
        return read(token, client, searchId, false);
    }

    /**
     * The client's own search still looking for a car (state searching, not expired), read exactly as A10 reads it, so
     * it progresses the same way; null when there is none. Lets an app that reloaded find its search again (simulation
     * of 5 December 2026, E10); once a driver has accepted, the ride is found through {@link #activeRide}.
     */
    public SearchView currentSearch(char[] token, String client) {
        UUID searchId = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            // At most one search is open per client (a new one cancels the others): the latest is the one.
            var ids = jdbc.queryForList("SELECT id FROM ride_search WHERE gate_hash=? AND client_account_id=? AND state='searching' AND expires_at>? "
                    + "ORDER BY created_at DESC LIMIT 1", String.class, gate, session.accountId().toString(), sql(micros(session.serverTime())));
            return new Out<>(ids.isEmpty() ? null : UUID.fromString(ids.getFirst()), null);
        }));
        if (searchId == null) return null;
        SearchView view = readSearch(token, client, searchId);
        // Matched, cancelled or expired in the meantime: no search in progress any more.
        return "searching".equals(view.state()) ? view : null;
    }

    /** A11: cancels a search without a winning acceptance; a matched search is cancelled through its ride. */
    public SearchView cancelSearch(char[] token, String client, UUID searchId) {
        if (searchId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            var state = jdbc.query("SELECT state FROM ride_search WHERE gate_hash=? AND id=? AND client_account_id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, searchId.toString(), actor);
            if (state.isEmpty()) return new Out<SearchView>(null, RideException.Code.NOT_FOUND);
            if ("searching".equals(state.getFirst())) {
                offeredOnceKept(actor, micros(session.serverTime()));
                jdbc.update("UPDATE ride_search SET state='cancelled' WHERE gate_hash=? AND id=?", gate, searchId.toString());
            }
            return new Out<>(searchView(searchId.toString(), actor, micros(session.serverTime()), false), null);
        }));
    }
    /** The driver this client's search is offered to now, if any, is told that it is over once that is kept. Asked before. */
    private void offeredOnceKept(String client, Instant now) {
        for (String driver : jdbc.queryForList("SELECT p.driver_account_id FROM ride_search s JOIN ride_proposal p ON p.gate_hash=s.gate_hash AND p.search_id=s.id "
                + "WHERE s.gate_hash=? AND s.client_account_id=? AND s.state='searching' AND p.state='sent' AND p.expires_at>?",
                String.class, gate, client, sql(now))) signals.changedOnceKept(UUID.fromString(driver), ScreenSignals.Part.PROPOSALS);
    }

    private SearchView read(char[] token, String client, UUID searchId, boolean replay) {
        return readRides(token, client, session -> {
            String actor = session.accountId().toString();
            var owned = jdbc.query("SELECT id FROM ride_search WHERE gate_hash=? AND id=? AND client_account_id=?",
                    (rs, n) -> rs.getString(1), gate, searchId.toString(), actor);
            if (owned.isEmpty()) return new Out<SearchView>(null, RideException.Code.NOT_FOUND);
            return new Out<>(searchView(owned.getFirst(), actor, micros(session.serverTime()), replay), null);
        });
    }

    /**
     * The caller's own rides and searches, read without waiting for the other requests. When one of his rides has just run
     * out of its three minutes to pay, the queue ends it first, as before, so no screen shows it after its time.
     */
    private <T> T readRides(char[] token, String client, Function<AuthenticatedSession, Out<T>> read) {
        Out<T> seen = sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            for (Unpaid ride : unpaid.read(now, at -> unpaidRides())) {
                if (!now.isBefore(ride.until()) && (ride.client().equals(actor) || ride.driver().equals(actor))) return null;
            }
            return read.apply(session);
        });
        if (seen != null) return unwrap(seen);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            expireHolds(micros(session.serverTime()));
            return read.apply(session);
        }));
    }

    /** Whose request makes a search go on: its client's own, or the server's while that phone is locked. Always (client, now). */
    private interface Asking {
        /** The client's phone itself: it is awake. */
        boolean byPhone();
        /** One read, which makes nobody wait. */
        <T> T look(java.util.function.BiFunction<UUID, Instant, T> question);
        /** One turn of the queue. */
        <T> T decide(java.util.function.BiFunction<UUID, Instant, T> decision);
    }
    private Asking ofClient(char[] token, String client) {
        return new Asking() {
            @Override public boolean byPhone() { return true; }
            @Override public <T> T look(java.util.function.BiFunction<UUID, Instant, T> question) {
                return sessions.withAuthenticatedRead(token, client, s -> question.apply(s.accountId(), micros(s.serverTime())));
            }
            @Override public <T> T decide(java.util.function.BiFunction<UUID, Instant, T> decision) {
                return sessions.withAuthenticatedSession(token, client, s -> decision.apply(s.accountId(), micros(s.serverTime())));
            }
        };
    }
    private Asking ofServer(UUID client) {
        return new Asking() {
            @Override public boolean byPhone() { return false; }
            @Override public <T> T look(java.util.function.BiFunction<UUID, Instant, T> question) {
                return sessions.afterwards(() -> question.apply(client, micros(clock.instant())));
            }
            @Override public <T> T decide(java.util.function.BiFunction<UUID, Instant, T> decision) {
                return sessions.throughGate(now -> decision.apply(client, micros(now)));
            }
        };
    }

    // ---- The search goes on by itself (audit of 21 December 2026: it stopped when the client locked the phone) ----

    /** A phone reads its search every four seconds; silent for this long, it is locked, closed or without a network. */
    private static final Duration PHONE_SILENT = Duration.ofSeconds(8);
    /** A search that found nobody is told within this time, or not at all (a server that was stopped meanwhile). */
    private static final Duration NOBODY_TOLD_WITHIN = Duration.ofSeconds(60);
    /** At most this many searches go on in one round; the next one, a few seconds later, takes the others. */
    private static final int SEARCHES_PER_ROUND = 200;
    /** When the client's own phone last read this search, and when anybody last made it go on. */
    private final Map<UUID, Instant> readByPhone = new java.util.concurrent.ConcurrentHashMap<>(), wentOn = new java.util.concurrent.ConcurrentHashMap<>();
    /** Going on now, on one of the server's threads; and those whose client was told that nobody is free. */
    private final Set<UUID> goingOn = java.util.concurrent.ConcurrentHashMap.newKeySet();
    private final Map<UUID, Instant> nobodyTold = new java.util.concurrent.ConcurrentHashMap<>();
    /** The client is still there to be told and to pay: an account in use, with a session open. */
    private static final String STILL_THERE = "EXISTS (SELECT 1 FROM identity_session i JOIN identity_account a ON a.gate_hash=i.gate_hash AND a.id=i.account_id "
            + "WHERE i.gate_hash=s.gate_hash AND i.account_id=s.client_account_id AND i.ended_at IS NULL AND i.absolute_expires_at>? AND i.idle_expires_at>? AND a.status='ACTIVE')";
    private record OpenSearch(UUID search, UUID client) { }
    private final java.util.concurrent.atomic.AtomicInteger searchesFailed = new java.util.concurrent.atomic.AtomicInteger();
    /** How many could not go on since the last time asked: a fault that lasts shows in the server's journal. */
    public int searchesFailed() { return searchesFailed.getAndSet(0); }
    private boolean phoneSilent(UUID search, Instant now) {
        Instant read = readByPhone.get(search);
        return read == null || !now.isBefore(read.plus(PHONE_SILENT));
    }

    /**
     * Every few seconds: the open searches whose client's phone no longer reads them are offered to the next driver, by the
     * same rules as when it does; the client is told by notification when a driver accepts ({@link #respond}), or when the
     * two minutes end with nobody. A phone that reads its search is left alone, so the maps are never asked twice as much.
     * One search per task given to {@code threads}, for each may wait for the maps. Returns how many went on.
     */
    public int goOnSearching(java.util.concurrent.Executor threads) {
        Instant now = micros(clock.instant());
        int more = 0;
        for (OpenSearch one : jdbc.query("SELECT s.id,s.client_account_id FROM ride_search s WHERE s.gate_hash=? AND s.state='searching' AND s.expires_at>? AND " + STILL_THERE
                + " ORDER BY s.expires_at LIMIT " + SEARCHES_PER_ROUND * 5, (rs, n) -> new OpenSearch(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2))),
                gate, sql(now), sql(now), sql(now))) {
            if (more >= SEARCHES_PER_ROUND) break;
            Instant last = wentOn.get(one.search());
            if (last != null && now.isBefore(last.plus(PHONE_SILENT)) || !goingOn.add(one.search())) continue;
            try {
                threads.execute(() -> {
                    try { advance(ofServer(one.client()), one.search()); }
                    catch (RuntimeException later) { searchesFailed.incrementAndGet(); /* a busy database: the next round asks again */ }
                    finally { goingOn.remove(one.search()); }
                });
                more++;
            } catch (java.util.concurrent.RejectedExecutionException full) {
                goingOn.remove(one.search());
                break;
            }
        }
        for (OpenSearch one : jdbc.query("SELECT s.id,s.client_account_id FROM ride_search s WHERE s.gate_hash=? AND s.state='searching' AND s.expires_at<=? AND s.expires_at>? AND "
                + STILL_THERE + " LIMIT " + SEARCHES_PER_ROUND, (rs, n) -> new OpenSearch(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2))),
                gate, sql(now), sql(now.minus(NOBODY_TOLD_WITHIN)), sql(now), sql(now))) {
            if (nobodyTold.putIfAbsent(one.search(), now) != null) continue;
            if (phoneSilent(one.search(), now)) tell(told -> told.noDriverFound(one.client()));
        }
        return more;
    }
    private void forgetSearches(Instant now) {
        Instant old = now.minus(Duration.ofMinutes(5));
        for (var kept : List.of(readByPhone, wentOn, nobodyTold)) kept.values().removeIf(old::isAfter);
    }

    /**
     * Sends the next proposal: candidates are collected in one read, which makes nobody wait, road times are asked outside
     * any transaction, then the best candidate is rechecked and proposed in a transaction of the queue.
     */
    private void advance(Asking asking, UUID searchId) {
        record Pending(DriverChoice.Round round, UUID client) { }
        Pending pending = asking.look((account, now) -> {
            var search = jdbc.query("SELECT quote_id,client_account_id,state,expires_at FROM ride_search WHERE gate_hash=? AND id=? AND client_account_id=?",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)) },
                    gate, searchId.toString(), account.toString());
            if (search.isEmpty()) return null;
            if (asking.byPhone()) readByPhone.put(searchId, now); // his own search, over or not: he sees it
            if (!"searching".equals(search.getFirst()[2]) || !now.isBefore((Instant) search.getFirst()[3])) return null;
            wentOn.put(searchId, now);
            if (liveProposal(searchId, now)) return null;
            var quote = quotes.forRideLocked(account, UUID.fromString((String) search.getFirst()[0]));
            // Cost audit (11 December 2026): nobody farther than a 10-minute drive could be is weighed, and the nearest in a
            // straight line are weighed first. Load test (15 December 2026): only the drivers this round can use are checked
            // in the database: those already weighed for this search, the first NEW_TIMINGS_PER_ROUND others, and the
            // nearest one left waiting.
            Map<String, Load> loaded = carsLoaded.read(now, this::loads);
            Set<String> answered = answeredRecently(searchId, now);
            List<Candidate> near = new ArrayList<>();
            record Reach(Candidate candidate, double metres) { }
            List<Reach> reach = new ArrayList<>();
            for (Candidate c : onlineDrivers.read(now, this::online)) {
                if (c.driver().equals(search.getFirst()[1]) || c.position() == null) continue;
                double metres = com.waka.geo.CircleServiceArea.metres(c.position(), quote.origin());
                if (metres <= MAX_PICKUP_STRAIGHT_METRES) reach.add(new Reach(c, metres));
            }
            reach.sort(Comparator.comparingDouble(Reach::metres).thenComparing(r -> r.candidate().driver()));
            int more = 0;
            boolean waitingSeen = false;
            for (Reach r : reach) {
                Candidate c = r.candidate();
                Boolean known = choice.known(searchId, c, now);
                if (Boolean.FALSE.equals(known)) continue; // not proposable for the minute: no use this round
                if (known == null && more >= DriverChoice.NEW_TIMINGS_PER_ROUND && waitingSeen) continue; // farther than the nearest left waiting
                if (answered.contains(c.driver())) continue;
                Integer seats = rightsOf.read(c.driver(), now, at -> rights(c.driver(), at)).seats();
                if (seats == null || !fits(c, loaded.getOrDefault(c.driver(), NOBODY), quote.mode(), quote.passengerCount(), seats)) continue;
                near.add(c);
                if (known == null) { if (more < DriverChoice.NEW_TIMINGS_PER_ROUND) more++; else waitingSeen = true; }
            }
            return new Pending(new DriverChoice.Round(searchId, quote.origin(), quote.destination(), quotes.tripSeconds(quote.quoteId()),
                    near, now), account);
        });
        if (pending == null) return;
        record Sent(UUID driver, int seconds, long driverXaf, int answerSeconds) { }
        Sent[] left = new Sent[1];
        // The maps are asked between two transactions, never inside one; each driver chosen is checked again in his own.
        var outcome = choice.choose(pending.round(), (driver, seconds, detour) -> {
            boolean[] over = new boolean[1];
            left[0] = asking.decide((account, now) -> {
                over[0] = false;
                var search = jdbc.query("SELECT state,expires_at,quote_id FROM ride_search WHERE gate_hash=? AND id=? FOR UPDATE",
                        (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3) }, gate, searchId.toString());
                if (search.isEmpty() || !"searching".equals(search.getFirst()[0]) || !now.isBefore((Instant) search.getFirst()[1]) || liveProposal(searchId, now)) {
                    over[0] = true;
                    return null;
                }
                var quote = quotes.forRideLocked(account, UUID.fromString((String) search.getFirst()[2]));
                // Recheck: still online and fresh, still room (seats), never proposed for this search.
                var still = onlineDriver(driver, now);
                Integer seats = still == null ? null : offeredSeats(driver, now);
                if (seats == null || !fits(still, quote.mode(), quote.passengerCount(), seats, now) || proposedRecently(searchId, driver, now)) return null;
                Instant expires = earliest(earliest(now.plus(PROPOSAL), (Instant) search.getFirst()[1]), quote.expiresAt());
                jdbc.update("INSERT INTO ride_proposal (gate_hash,id,search_id,driver_account_id,pickup_seconds,detour_seconds,state,sent_at,expires_at) VALUES (?,?,?,?,?,?,'sent',?,?)",
                        gate, UUID.randomUUID().toString(), searchId.toString(), driver, seconds, detour, sql(now), sql(expires));
                signals.changedOnceKept(UUID.fromString(driver), ScreenSignals.Part.PROPOSALS);
                return new Sent(UUID.fromString(driver), seconds, fare(quote).driverXaf(), (int) Math.max(1, Duration.between(now, expires).toSeconds()));
            });
            // The client's search is over, or another read, his own or the server's, has just sent it to somebody: nobody else is chosen.
            return left[0] != null || over[0];
        });
        if (outcome == DriverChoice.Outcome.NOBODY) callAround(searchId, pending.client(), pending.round().pickup(), pending.round().now());
        Sent sent = left[0];
        var alerting = alerts;
        if (sent != null && alerting != null) {
            try { alerting.proposalSent(sent.driver(), sent.seconds(), sent.driverXaf(), sent.answerSeconds()); }
            catch (RuntimeException ignored) { /* the proposal stands; only its alert is lost */ }
        }
    }

    /**
     * Nobody online can take the client: the drivers who went offline around are invited, once per search. So are the
     * ones still online whose page is frozen (founder, 15 December 2026, « que ça fonctionne téléphone éteint »): no
     * browser gives the position of a locked phone or of a page behind Waze. The notification brings him back to
     * Ouimoon, which sends his position at once; only then can the ride be proposed to him.
     */
    private void callAround(UUID searchId, UUID client, GeoPoint pickup, Instant now) {
        var alerting = alerts;
        if (alerting == null) return;
        try {
            for (Frozen f : frozen(searchId, now)) alerting.wentOffline(f.driver(), f.position(), f.at());
            alerting.noDriverAvailable(searchId, client, pickup, now);
        }
        catch (RuntimeException ignored) { /* the search goes on without the call */ }
    }

    private record Frozen(UUID driver, GeoPoint position, Instant at) { }

    /**
     * Online, without a position for more than a minute, less than the time an area is kept, no client on his way or on
     * board, and no area kept yet: read once per search, before the drivers around are called.
     */
    private List<Frozen> frozen(UUID searchId, Instant now) {
        return jdbc.query("SELECT p.account_id,p.key_id,p.position_cipher,p.position_at FROM driver_presence p "
                + "LEFT JOIN driver_alert_area a ON a.gate_hash=p.gate_hash AND a.account_id=p.account_id "
                + "WHERE p.gate_hash=? AND p.online=1 AND p.position_cipher IS NOT NULL AND p.position_at<? AND p.position_at>? AND a.account_id IS NULL "
                + "AND NOT EXISTS (SELECT 1 FROM ride_alert_round d WHERE d.gate_hash=p.gate_hash AND d.search_id=?) "
                + "AND NOT EXISTS (SELECT 1 FROM ride_reservation r WHERE r.gate_hash=p.gate_hash AND r.driver_account_id=p.account_id "
                + "AND r.state IN ('awaiting_payment','confirmed','driver_arrived','boarded')) AND NOT EXISTS (SELECT 1 FROM lost_item_return b "
                + "WHERE b.gate_hash=p.gate_hash AND b.driver_account_id=p.account_id AND b.state IN ('paid','on_way','arrived')) ORDER BY p.position_at DESC LIMIT 200",
                (rs, n) -> {
                    Candidate c = candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), null);
                    return c == null ? null : new Frozen(UUID.fromString(c.driver()), c.position(), instant(rs.getObject(4, LocalDateTime.class)));
                }, gate, sql(now.minus(POSITION_FRESHNESS)), sql(now.minus(com.waka.notifications.DriverAlerts.AREA_KEPT)), searchId.toString())
                .stream().filter(Objects::nonNull).toList();
    }

    // ---- Driver proposals (A12-A13) ----

    /** A12: the driver's pending proposals with pickup and drop-off points and the price. */
    public List<ProposalView> proposals(char[] token, String client) {
        // Nearly always none: two questions then, and the whole reading only when there is something to show.
        boolean none = sessions.withAuthenticatedGlance(token, client, session -> jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal "
                + "WHERE gate_hash=? AND driver_account_id=? AND state='sent' AND expires_at>?", Integer.class, gate,
                session.accountId().toString(), sql(micros(session.serverTime()))) == 0);
        if (none) return List.of();
        // The quotes of the trips to draw with the drivers' own maps service, after the transaction.
        Map<UUID, String> apart = new HashMap<>();
        List<ProposalView> found = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            var rows = jdbc.query("SELECT p.id,p.pickup_seconds,p.expires_at,s.quote_id,s.client_account_id,p.detour_seconds FROM ride_proposal p JOIN ride_search s "
                    + "ON s.gate_hash=p.gate_hash AND s.id=p.search_id WHERE p.gate_hash=? AND p.driver_account_id=? AND p.state='sent' AND p.expires_at>? "
                    + "AND s.state='searching' ORDER BY p.expires_at", (rs, n) -> new Object[] { rs.getString(1), rs.getInt(2),
                    instant(rs.getObject(3, LocalDateTime.class)), rs.getString(4), rs.getString(5), rs.getInt(6) },
                    gate, session.accountId().toString(), sql(now));
            List<ProposalView> views = new ArrayList<>();
            for (Object[] r : rows) {
                var quote = quotes.forRideLocked(UUID.fromString((String) r[4]), UUID.fromString((String) r[3]));
                FareCalculation fare = fare(quote);
                boolean roadsApart = driverRoadsApart.getAsBoolean();
                if (roadsApart) apart.put(UUID.fromString((String) r[0]), quote.quoteId().toString());
                views.add(new ProposalView(UUID.fromString((String) r[0]), quote.mode(), quote.passengerCount(),
                        fare.driverXaf(), (Integer) r[1], (Instant) r[2], quote.origin(), quote.destination(), (Integer) r[5],
                        roadsApart ? null : quotes.route(quote.quoteId())));
            }
            return new Out<>(List.copyOf(views), null);
        }));
        if (apart.isEmpty()) return found;
        Instant now = clock.instant();
        DriverTrips trips = driverTrips.get(com.waka.geo.MapScreen.current());
        return found.stream().map(v -> new ProposalView(v.proposalId(), v.mode(), v.seats(), v.driverXaf(), v.pickupSeconds(), v.expiresAt(),
                v.pickup(), v.dropoff(), v.detourSeconds(), trips.of(apart.get(v.proposalId()), v.pickup(), v.dropoff(), now))).toList();
    }

    private volatile IntSupplier maxPickupSeconds = () -> MAX_PICKUP_SECONDS;

    /** The longest road time to a client, as the maps service in use counts it. */
    public void pickupWithin(int seconds) {
        if (seconds < 60 || seconds > 1800) throw new IllegalArgumentException("PICKUP_LIMIT");
        pickupWithin(() -> seconds);
    }

    /**
     * Founder, 20 December 2026 (« chauffeur compris aussi »): the longest road time read at each search, as the drivers'
     * map of the moment counts it; a value out of 1 to 30 minutes counts as the usual 10.
     */
    public void pickupWithin(IntSupplier seconds) {
        Objects.requireNonNull(seconds);
        IntSupplier bounded = () -> {
            int value = seconds.getAsInt();
            return value < 60 || value > 1800 ? MAX_PICKUP_SECONDS : value;
        };
        maxPickupSeconds = bounded;
        choice.pickupWithin(bounded);
    }

    private volatile BooleanSupplier driverRoadsApart = () -> false;

    /** True when the drivers' roads come from another service than the clients': the quote's shape is then never shown to a driver. */
    public void driverRoadsApart(boolean apart) { driverRoadsApart = () -> apart; }

    /** The same, read at each call: the two maps are chosen apart by the founder (20 December 2026). */
    public void driverRoadsApart(BooleanSupplier apart) { driverRoadsApart = Objects.requireNonNull(apart); }

    /**
     * The three route shapes of one of the driver's pending proposals, asked from the maps provider at most once
     * (three calls), then kept: refreshing the screen never asks again.
     */
    public ProposalPaths proposalPaths(char[] token, String client, UUID proposalId) {
        if (proposalId == null) throw invalid();
        record Stops(GeoPoint position, GeoPoint destination, GeoPoint pickup, GeoPoint dropoff, UUID quote) { }
        Stops stops = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            var rows = jdbc.query("SELECT s.quote_id,s.client_account_id FROM ride_proposal p JOIN ride_search s ON s.gate_hash=p.gate_hash AND s.id=p.search_id "
                    + "WHERE p.gate_hash=? AND p.id=? AND p.driver_account_id=? AND p.state='sent'",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, proposalId.toString(), actor);
            if (rows.isEmpty()) return new Out<Stops>(null, RideException.Code.NOT_FOUND);
            var quote = quotes.forRideLocked(UUID.fromString(rows.getFirst()[1]), UUID.fromString(rows.getFirst()[0]));
            var car = jdbc.query("SELECT account_id,key_id,position_cipher,destination_cipher FROM driver_presence WHERE gate_hash=? AND account_id=?",
                    (rs, n) -> candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4)), gate, actor)
                    .stream().filter(Objects::nonNull).findFirst().orElse(null);
            if (car == null || car.position() == null) return new Out<Stops>(null, RideException.Code.NOT_FOUND);
            return new Out<>(new Stops(car.position(), car.destination(), quote.origin(), quote.destination(), quote.quoteId()), null);
        }));
        String cacheKey = com.waka.geo.MapScreen.current().wire() + ";" + proposalId;
        ProposalPaths cached = pathCache.get(cacheKey);
        if (cached != null) return cached;
        try {
            String known = driverRoadsApart.getAsBoolean() ? null : quotes.route(stops.quote());
            String trip = known != null ? known : paths.encodedPath(List.of(stops.pickup(), stops.dropoff()));
            String normal = stops.destination() == null ? null : paths.encodedPath(List.of(stops.position(), stops.destination()));
            String combined = paths.encodedPath(stops.destination() == null
                    ? List.of(stops.position(), stops.pickup(), stops.dropoff())
                    : List.of(stops.position(), stops.pickup(), stops.dropoff(), stops.destination()));
            ProposalPaths found = new ProposalPaths(normal, trip, combined);
            pathCache.put(cacheKey, found);
            return found;
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            throw new RideException(RideException.Code.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * A13: before the proposal, search and quote deadlines, the driver accepts (a reservation is created, waiting
     * for payment for three minutes; R15: a driver with a direction may add shared ones while seats allow)
     * or refuses (the search goes on).
     */
    public RideView respond(char[] token, String client, UUID proposalId, boolean accept) {
        if (proposalId == null) throw invalid();
        // toTell: the client, only for the acceptance that found the driver, never for the same answer sent again.
        record Taken(String ride, String driver, UUID toTell) { }
        Taken taken = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            expireHolds(now);
            var rows = jdbc.query("SELECT search_id,state,expires_at,detour_seconds FROM ride_proposal WHERE gate_hash=? AND id=? AND driver_account_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class)), rs.getInt(4) },
                    gate, proposalId.toString(), actor);
            if (rows.isEmpty()) return new Out<Taken>(null, RideException.Code.NOT_FOUND);
            String searchId = (String) rows.getFirst()[0];
            var search = jdbc.query("SELECT state,expires_at,quote_id,client_account_id,reservation_id FROM ride_search WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3), rs.getString(4),
                            rs.getString(5) }, gate, searchId).getFirst();
            if ("accepted".equals(rows.getFirst()[1]) && search[4] != null) return new Out<>(new Taken((String) search[4], actor, null), null);
            if (!"sent".equals(rows.getFirst()[1]) || !now.isBefore((Instant) rows.getFirst()[2])) return new Out<Taken>(null, RideException.Code.PROPOSAL_EXPIRED);
            if (!accept) {
                jdbc.update("UPDATE ride_proposal SET state='refused',responded_at=? WHERE gate_hash=? AND id=?", sql(now), gate, proposalId.toString());
                // The client's phone reads its search again at once: the next driver is asked without waiting. Locked, the server does.
                if (phoneSilent(UUID.fromString(searchId), now)) wentOn.remove(UUID.fromString(searchId));
                signals.changedOnceKept(UUID.fromString((String) search[3]), ScreenSignals.Part.RIDES);
                return new Out<Taken>(null, null);
            }
            var quote = quotes.forRideLocked(UUID.fromString((String) search[3]), UUID.fromString((String) search[2]));
            if (!"searching".equals(search[0]) || !now.isBefore((Instant) search[1]) || !now.isBefore(quote.expiresAt())) {
                return new Out<Taken>(null, RideException.Code.PROPOSAL_EXPIRED);
            }
            // The presence row serializes the car's acceptances; its direction decides how many reservations it may hold.
            var me = presenceLocked(actor);
            // Founder, 7 December 2026: « le partage de position des chauffeurs est obligatoire ». A driver gets a ride
            // only with a position of less than a minute, as when the proposal was sent: turned off since, the proposal
            // is no longer his.
            if (me != null && !freshPosition(actor, now)) return new Out<Taken>(null, RideException.Code.PROPOSAL_EXPIRED);
            Integer seats = offeredSeats(actor, now);
            if (me == null || seats == null || !fits(me, quote.mode(), quote.passengerCount(), seats, now)) {
                return new Out<Taken>(null, RideException.Code.CAR_BUSY);
            }
            FareCalculation fare = fare(quote);
            if (fare.priceXaf() != quote.totalXaf()) return new Out<Taken>(null, RideException.Code.SERVICE_UNAVAILABLE);
            String id = UUID.randomUUID().toString(), code = String.format("%06d", random.nextInt(1_000_000));
            // K43: the client's launch offer, if any, is reserved now; Ouimoon pays it, the driver's share does not change.
            var offer = com.waka.finance.PromotionService.reserveLocked(jdbc, gate, (String) search[3], id, fare.priceXaf(), now);
            jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,discount_xaf,fare_version,state,active_marker,hold_expires_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,'awaiting_payment',1,?,?,?,?,?)", gate, id, searchId, search[3], actor, quote.mode(),
                    quote.passengerCount(), fare.priceXaf(), fare.commissionXaf(), fare.driverXaf(), offer == null ? 0 : offer.discountXaf(),
                    fare.fareVersion(), sql(now.plus(PAYMENT_WINDOW)),
                    crypto.keyId(), codeMac(id, code), crypto.encrypt(code.getBytes(StandardCharsets.US_ASCII), codeAad(id, crypto.keyId())), sql(now));
            com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.RIDE, id);
            jdbc.update("UPDATE ride_proposal SET state='accepted',responded_at=? WHERE gate_hash=? AND id=?", sql(now), gate, proposalId.toString());
            jdbc.update("UPDATE ride_search SET state='matched',reservation_id=? WHERE gate_hash=? AND id=?", id, gate, searchId);
            signals.rideOnceKept(UUID.fromString((String) search[3]), session.accountId());
            return new Out<>(new Taken(id, actor, UUID.fromString((String) search[3])), null);
        }));
        // The client may have locked the phone: three minutes to pay, so told at once.
        if (taken != null && taken.toTell() != null) tell(told -> told.driverFound(taken.toTell(), (int) PAYMENT_WINDOW.toMinutes()));
        // The ride is his: the screen is read after his turn, so the next person does not wait for it.
        return taken == null ? null : sessions.afterwards(() -> ride(taken.ride(), taken.driver()));
    }

    // ---- Nearby clients off the driver's way (R15, founder, 31 October 2026) ----

    /**
     * A client looking for a car near a driver who gave a direction, not proposed to him (his trip does not go that way):
     * drawn faint red, points rounded to about 300 m, no name, no price. The driver may still take him ({@link #take}).
     */
    public record NearbyView(UUID searchId, int seats, GeoPoint pickup, GeoPoint dropoff) {
        @Override public String toString() { return "NearbyView[REDACTED]"; }
    }
    /** Straight-line radius of the nearby clients shown (a pickup further away is beyond 10 minutes of road anyway). */
    private static final double NEARBY_METRES = 4000;
    private static final BigDecimal ROUNDING = new BigDecimal("0.003");

    /**
     * The passenger sees a few occupied map cells while choosing a fare or looking for a car.
     * No driver identity, heading, destination, timestamps or individual positions leave this boundary.
     * These hints do not reserve a seat or advance the search. Only DriverChoice decides whom to offer it to.
     */
    public List<GeoPoint> nearbyCars(char[] token, String client, UUID reference, boolean searching) {
        if (reference == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            String account = session.accountId().toString();
            UUID quoteId = reference;
            if (searching) {
                var ids = jdbc.queryForList("SELECT quote_id FROM ride_search WHERE gate_hash=? AND id=? AND client_account_id=? "
                        + "AND state='searching' AND expires_at>?", String.class, gate, reference.toString(), account, sql(now));
                if (ids.isEmpty()) return new Out<List<GeoPoint>>(List.of(), null);
                quoteId = UUID.fromString(ids.getFirst());
            } else if (!jdbc.queryForList("SELECT 1 FROM ride_search WHERE gate_hash=? AND quote_id=? AND client_account_id=? LIMIT 1",
                    Integer.class, gate, quoteId.toString(), account).isEmpty()) {
                return new Out<List<GeoPoint>>(List.of(), null);
            }
            // In withAuthenticatedRead, rowLock() is empty. The SQL also restricts the quote to its owner.
            // A live search has its own server deadline (the earlier of two minutes and the quote's expiry).
            var quote = quotes.forRideLocked(session.accountId(), quoteId);
            if (quote == null || (!searching && !now.isBefore(quote.expiresAt())) ||
                    !jdbc.queryForList("SELECT 1 FROM ride_reservation WHERE gate_hash=? AND client_account_id=? "
                            + "AND active_marker=1 LIMIT 1", Integer.class, gate, account).isEmpty()) {
                return new Out<List<GeoPoint>>(List.of(), null);
            }
            var cars = onlineDrivers.read(now, this::online);
            if (cars.isEmpty()) return new Out<List<GeoPoint>>(List.of(), null);
            var loaded = carsLoaded.read(now, this::loads);
            return new Out<>(nearbyCarCells(account, quote.origin(), cars, candidate -> {
                var seats = rightsOf.read(candidate.driver(), now, at -> rights(candidate.driver(), at)).seats();
                return seats != null && fits(candidate, loaded.getOrDefault(candidate.driver(), NOBODY),
                        quote.mode(), quote.passengerCount(), seats);
            }), null);
        }));
    }

    /** Filter and order by the rounded cell itself so successive quotes cannot reveal finer distances. */
    static List<GeoPoint> nearbyCarCells(String account, GeoPoint pickup, List<Candidate> cars,
                                         java.util.function.Predicate<Candidate> eligible) {
        record Cell(Candidate car, GeoPoint centre, double distance) { }
        List<Cell> near = new ArrayList<>();
        for (Candidate car : cars) {
            if (car.position() == null || account.equals(car.driver())) continue;
            GeoPoint centre = rounded(car.position());
            double distance = metres(pickup, centre);
            if (distance <= NEARBY_METRES) near.add(new Cell(car, centre, distance));
        }
        near.sort(Comparator.comparingDouble(Cell::distance).thenComparing(c -> c.centre().latitude())
                .thenComparing(c -> c.centre().longitude()));
        List<GeoPoint> cells = new ArrayList<>();
        int checked = 0;
        for (Cell cell : near) {
            if (cells.contains(cell.centre())) continue;
            if (++checked > 20) break; // Bound access checks even in a very busy neighbourhood.
            if (eligible.test(cell.car())) cells.add(cell.centre());
            if (cells.size() == 10) break;
        }
        return List.copyOf(cells);
    }

    /**
     * At most 10 nearby searches the driver could take, for a fresh driver online with a direction; none otherwise. Asked
     * every four seconds by half of the drivers: answered with the open searches, the positions and the rights read a
     * moment ago for everybody. Only shown: taking one of them reads everything again in the queue.
     */
    public List<NearbyView> nearby(char[] token, String client) {
        Instant asking = micros(clock.instant());
        // Time to read again for everybody: no glance first, it would be one question more for nothing.
        List<NearbyView> known = !onlineDrivers.known(asking) || !openSearches.known(asking) ? null
                : sessions.withAuthenticatedGlance(token, client, session -> {
                    Instant now = micros(session.serverTime());
                    String actor = session.accountId().toString();
                    // Just arrived, or his turn to read one of the lists again for everybody: below.
                    var cars = onlineDrivers.seen(now);
                    Candidate me = cars == null ? null : cars.stream().filter(car -> car.driver().equals(actor)).findFirst().orElse(null);
                    if (me == null || me.position() == null || me.destination() == null) return null;
                    var searches = openSearches.seen(now);
                    if (searches == null) return null;
                    var near = onHisWay(me, session.accountId(), searches, now);
                    if (near.isEmpty()) return List.<NearbyView>of();
                    Rights rights = rightsOf.seen(actor, now);
                    var loaded = carsLoaded.seen(now);
                    return rights == null || loaded == null ? null : room(me, rights, loaded, near);
                });
        if (known != null) return known;
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            onlineDrivers.keep(now, this::online);
            var me = onlineDriver(actor, now);
            if (me == null || me.destination() == null) return new Out<List<NearbyView>>(List.of(), null);
            var near = onHisWay(me, session.accountId(), openSearches.read(now, this::openSearches), now);
            return new Out<>(near.isEmpty() ? List.<NearbyView>of()
                    : room(me, rightsOf.read(actor, now, at -> rights(actor, at)), carsLoaded.read(now, this::loads), near), null);
        }));
    }
    private static List<Open> onHisWay(Candidate me, UUID account, List<Open> searches, Instant now) {
        List<Open> near = new ArrayList<>();
        for (Open s : searches) {
            if (s.client().equals(account) || !now.isBefore(s.expiresAt()) || !now.isBefore(s.quote().expiresAt())) continue;
            // Proposed to nobody now, and not to him lately: the same two rules as liveProposal and proposedRecently.
            if (s.heldUntil() != null && now.isBefore(s.heldUntil())) continue;
            Instant answered = s.answered().get(me.driver());
            if (answered != null && answered.isAfter(now.minus(REPROPOSE))) continue;
            if (metres(me.position(), s.quote().origin()) <= NEARBY_METRES) near.add(s);
        }
        return near;
    }
    private static List<NearbyView> room(Candidate me, Rights rights, Map<String, Load> loaded, List<Open> near) {
        if (rights.seats() == null) return List.of();
        Load load = loaded.getOrDefault(me.driver(), NOBODY);
        return near.stream().filter(s -> fits(me, load, s.quote().mode(), s.quote().passengerCount(), rights.seats())).limit(10)
                .map(s -> new NearbyView(s.id(), s.quote().passengerCount(), rounded(s.quote().origin()), rounded(s.quote().destination()))).toList();
    }

    /** {@code heldUntil}: while it is offered to a driver. {@code answered}: when each driver it was offered to answered, or will have had to. */
    private record Open(UUID id, UUID client, PersistentQuoteService.QuoteForRide quote, Instant expiresAt, Instant heldUntil, Map<String, Instant> answered) {
        @Override public String toString() { return "Open[REDACTED]"; }
    }

    /** The open searches, newest first, with their price and what was already proposed. */
    private List<Open> openSearches(Instant now) {
        record Searching(UUID id, UUID quote, UUID client, Instant expiresAt) { }
        var searches = jdbc.query("SELECT id,quote_id,client_account_id,expires_at FROM ride_search WHERE gate_hash=? AND state='searching' AND expires_at>? "
                + "ORDER BY created_at DESC LIMIT 500", (rs, n) -> new Searching(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)),
                UUID.fromString(rs.getString(3)), instant(rs.getObject(4, LocalDateTime.class))), gate, sql(now));
        if (searches.isEmpty()) return List.of();
        Map<UUID, UUID> clients = new java.util.HashMap<>();
        for (Searching s : searches) clients.put(s.quote(), s.client());
        var asked = quotes.forSearches(clients);
        Map<String, Instant> held = new java.util.HashMap<>();
        Map<String, Map<String, Instant>> answered = new java.util.HashMap<>();
        List<Object> args = new ArrayList<>(List.of(gate));
        for (Searching s : searches) args.add(s.id().toString());
        jdbc.query("SELECT search_id,driver_account_id,state,expires_at,responded_at FROM ride_proposal WHERE gate_hash=? AND search_id IN ("
                + String.join(",", java.util.Collections.nCopies(searches.size(), "?")) + ")", rs -> {
            Instant expires = instant(rs.getObject(4, LocalDateTime.class));
            LocalDateTime responded = rs.getObject(5, LocalDateTime.class);
            String state = rs.getString(3);
            if ("sent".equals(state)) held.merge(rs.getString(1), expires, (a, b) -> a.isAfter(b) ? a : b);
            answered.computeIfAbsent(rs.getString(1), id -> new java.util.HashMap<>()).merge(rs.getString(2),
                    "accepted".equals(state) ? Instant.MAX : responded == null ? expires : instant(responded), (a, b) -> a.isAfter(b) ? a : b);
        }, args.toArray());
        List<Open> open = new ArrayList<>();
        for (Searching s : searches) {
            var quote = asked.get(s.quote());
            if (quote != null) open.add(new Open(s.id(), s.client(), quote, s.expiresAt(), held.get(s.id().toString()), answered.getOrDefault(s.id().toString(), Map.of())));
        }
        return List.copyOf(open);
    }

    /**
     * The driver takes a nearby client off his way: within 10 minutes of road, still searching and proposed to nobody,
     * room in the car. A proposal is recorded for him, then accepted like any other (same price, payment, code).
     */
    public RideView take(char[] token, String client, UUID searchId) {
        if (searchId == null) throw invalid();
        record Trip(GeoPoint position, GeoPoint destination, GeoPoint pickup, GeoPoint dropoff, Integer seconds) { }
        Trip trip = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            var me = onlineDriver(actor, now);
            if (me == null || me.destination() == null) return new Out<Trip>(null, RideException.Code.DRIVER_NOT_ALLOWED);
            var rows = jdbc.query("SELECT quote_id,client_account_id,state,expires_at FROM ride_search WHERE gate_hash=? AND id=?",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)) },
                    gate, searchId.toString());
            if (rows.isEmpty() || actor.equals(rows.getFirst()[1])) return new Out<Trip>(null, RideException.Code.NOT_FOUND);
            if (!"searching".equals(rows.getFirst()[2]) || !now.isBefore((Instant) rows.getFirst()[3]) || liveProposal(searchId, now)) {
                return new Out<Trip>(null, RideException.Code.PROPOSAL_EXPIRED);
            }
            var quote = quotes.forRideLocked(UUID.fromString((String) rows.getFirst()[1]), UUID.fromString((String) rows.getFirst()[0]));
            return new Out<>(new Trip(me.position(), me.destination(), quote.origin(), quote.destination(), quotes.tripSeconds(quote.quoteId())), null);
        }));
        // Road times outside any transaction, like every maps call.
        int seconds, detour;
        try {
            Integer pickup = pickupTimes.pickupSeconds(trip.position(), trip.pickup());
            if (pickup == null || pickup > maxPickupSeconds.getAsInt()) throw new RideException(RideException.Code.TOO_FAR);
            Integer ride = trip.seconds() != null ? trip.seconds() : pickupTimes.pickupSeconds(trip.pickup(), trip.dropoff());
            Integer onward = pickupTimes.pickupSeconds(trip.dropoff(), trip.destination());
            Integer direct = pickupTimes.pickupSeconds(trip.position(), trip.destination());
            seconds = pickup;
            detour = ride == null || onward == null || direct == null ? 0
                    : Math.min(DriverChoice.DETOUR_RECORD_LIMIT, Math.max(0, pickup + ride + onward - direct));
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            if (unavailable instanceof RideException known) throw known;
            throw new RideException(RideException.Code.SERVICE_UNAVAILABLE);
        }
        String proposal = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            var search = jdbc.query("SELECT state,expires_at,quote_id FROM ride_search WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3) },
                    gate, searchId.toString());
            if (search.isEmpty() || !"searching".equals(search.getFirst()[0]) || !now.isBefore((Instant) search.getFirst()[1])
                    || liveProposal(searchId, now) || proposedRecently(searchId, actor, now)) {
                return new Out<String>(null, RideException.Code.PROPOSAL_EXPIRED);
            }
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO ride_proposal (gate_hash,id,search_id,driver_account_id,pickup_seconds,detour_seconds,state,sent_at,expires_at) VALUES (?,?,?,?,?,?,'sent',?,?)",
                    gate, id, searchId.toString(), actor, seconds, detour, sql(now), sql(earliest(now.plus(PROPOSAL), (Instant) search.getFirst()[1])));
            signals.changedOnceKept(session.accountId(), ScreenSignals.Part.PROPOSALS);
            return new Out<>(id, null);
        }));
        try {
            return respond(token, client, UUID.fromString(proposal), true);
        } catch (RideException refused) {
            // Taking failed (car now full, quote over): release the client at once instead of holding him 30 s.
            sessions.withAuthenticatedSession(token, client, session -> jdbc.update(
                    "UPDATE ride_proposal SET state='refused',responded_at=? WHERE gate_hash=? AND id=? AND state='sent'",
                    sql(micros(session.serverTime())), gate, proposal));
            throw refused;
        }
    }

    /** About 300 m: shows where demand is without giving a stranger's exact address. */
    private static GeoPoint rounded(GeoPoint p) {
        return new GeoPoint(snap(p.latitude()), snap(p.longitude()));
    }
    private static BigDecimal snap(BigDecimal v) {
        return v.divide(ROUNDING, 0, java.math.RoundingMode.HALF_UP).multiply(ROUNDING).setScale(6, java.math.RoundingMode.HALF_UP);
    }
    private static double metres(GeoPoint a, GeoPoint b) {
        double dLat = (a.latitude().doubleValue() - b.latitude().doubleValue()) * 111_000;
        double dLon = (a.longitude().doubleValue() - b.longitude().doubleValue()) * 111_000 * Math.cos(Math.toRadians(a.latitude().doubleValue()));
        return Math.sqrt(dLat * dLat + dLon * dLon);
    }

    // ---- The ride (A18, A21, A22) ----

    public RideView ride(char[] token, String client, UUID rideId) {
        if (rideId == null) throw invalid();
        return readRides(token, client, session -> {
            String actor = session.accountId().toString();
            return rideOf(rideId.toString(), actor).map(ride -> new Out<>(ride, null)).orElseGet(() -> new Out<>(null, RideException.Code.NOT_FOUND));
        });
    }

    /** The way the driver still has to his client (encoded polyline, display only), or a null path when none is known. */
    public record DriverWay(String path) {
        @Override public String toString() { return "DriverWay[REDACTED]"; }
    }

    /** The maps service of the clients' map: what Google draws may not be shown on another map. */
    public void clientsSeeRoadsOf(RoutePathProvider paths) {
        clientPaths = Objects.requireNonNull(paths);
        var ways = new java.util.EnumMap<com.waka.geo.MapProvider, DriverRoads>(com.waka.geo.MapProvider.class);
        for (com.waka.geo.MapProvider screen : com.waka.geo.MapProvider.values()) ways.put(screen, new DriverRoads(paths));
        waysToClients = ways;
    }

    /**
     * Founder, 17 December 2026 (« met un tracé jaune entre lui et le passager qui disparait au fur et à mesure qu'il se
     * rapproche vu du client »): the road from the car to the meeting point, for the client of a paid ride whose driver is on
     * his way; nobody else, and no other moment. It starts where this client already sees the car. One maps call per ride,
     * a new one only when the car took another road or the meeting point moved, within the limits of {@link DriverRoads};
     * none at all once the day's comfort share is spent, the rest being for the prices.
     * Founder, 19 December 2026 (« il faut que la route prise par le chauffeur pour arriver à destination se mette à jour
     * en fonction de celle du chauffeur pour un meilleur suivi »): once the client is in the car, the same road goes from
     * the car to his destination, under the same limits.
     */
    public DriverWay driverWay(char[] token, String client, UUID rideId) {
        // Asked outside every transaction, like every maps call.
        RideView ride = ride(token, client, rideId);
        Instant now = micros(clock.instant());
        var screen = com.waka.geo.MapScreen.current();
        return wayOf(ride, waysToClients.get(screen), clientPaths, now, onboardRoutes, driverRoadsApart);
    }

    static DriverWay wayOf(RideView ride, DriverRoads ways, RoutePathProvider maps, Instant now,
            OnboardRoutes onboard, BooleanSupplier apart) {
        var section = onboard.forRide(ride, now);
        if (section == null) return wayOf(ride, ways, maps, now);
        if (com.waka.geo.MapScreen.current() == section.screen() && section.path() != null && !apart.getAsBoolean()) {
            return new DriverWay(section.path());
        }
        // Different map, or no leg boundaries from the provider. Ask only for the authorized
        // prefix, using the passenger's own map and the existing per-reservation allowance.
        if (!maps.spare()) return new DriverWay(null);
        return new DriverWay(ways.road(ride.reservationId().toString(), ride.driverPosition(), section.through(), null, now));
    }
    static DriverWay wayOf(RideView ride, DriverRoads ways, RoutePathProvider maps, Instant now) {
        if (!"client".equals(ride.viewerRole())) throw new RideException(RideException.Code.NOT_FOUND);
        boolean aboard = "boarded".equals(ride.state());
        if (!(aboard || "confirmed".equals(ride.state())) || ride.driverPosition() == null || !maps.spare()) return new DriverWay(null);
        StopView next = aboard ? new StopView("dropoff", ride.reservationId(), ride.dropoff())
                : new StopView("pickup", ride.reservationId(), ride.pickup());
        return new DriverWay(ways.road(ride.reservationId().toString(), ride.driverPosition(), List.of(next), null, now));
    }

    /**
     * The account's ride still in progress, as client or as driver (the most recent one), or null: lets a phone that was
     * closed find its ride again.
     */
    public RideView activeRide(char[] token, String client) {
        return readRides(token, client, session -> {
            String actor = session.accountId().toString();
            var ids = jdbc.queryForList("SELECT id FROM ride_reservation WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
                    + "AND state IN ('awaiting_payment','confirmed','driver_arrived','boarded') ORDER BY created_at DESC LIMIT 1",
                    String.class, gate, actor, actor);
            return new Out<>(ids.isEmpty() ? null : ride(ids.getFirst(), actor), null);
        });
    }

    /**
     * One of the client's past city rides, for his history: the drop-off point (his own data, to name it on his phone),
     * the price, the outcome and any refund. {@code endedAt}: when it ended. {@code disputeUntil} (founder, 6 December 2026):
     * until when its payment may be disputed, frozen when it finished (its end plus the window then in force, 1 to 4 hours;
     * 48 hours for the rides finished before); null for a ride that did not finish.
     */
    public record PastRide(UUID reservationId, String mode, int seats, long priceXaf, Long refundXaf, String state, Instant createdAt,
            GeoPoint dropoff, Instant endedAt, Instant disputeUntil) {
        @Override public String toString() { return "PastRide[REDACTED]"; }
    }

    /**
     * What came back to the client of a ride: what its end gave back, and what FINANCE approved since (founder, 29 December
     * 2026: « si il y'a un problème son argent sera re crédité sur son compte »). Null when nothing did.
     */
    private static final String GIVEN_BACK = "COALESCE(r.refund_xaf+COALESCE((SELECT SUM(f.amount_xaf) FROM refund_request f WHERE f.gate_hash=r.gate_hash "
            + "AND f.ride_reservation_id=r.id AND f.state='approved'),0),(SELECT SUM(f.amount_xaf) FROM refund_request f WHERE f.gate_hash=r.gate_hash "
            + "AND f.ride_reservation_id=r.id AND f.state='approved'))";
    /** What is left to its driver of the share of a finished ride, once what an approved refund took back is out of it. */
    private static final String SHARE_LEFT = "GREATEST(0,r.driver_xaf-COALESCE((SELECT SUM(f.driver_taken_xaf) FROM refund_request f "
            + "WHERE f.gate_hash=r.gate_hash AND f.ride_reservation_id=r.id AND f.state='approved'),0))";

    /** The account's 20 latest ended city rides as client, newest first (rides in progress are in active-ride). */
    public List<PastRide> pastRides(char[] token, String client) {
        return readRides(token, client, session -> {
            UUID actor = session.accountId();
            var rows = jdbc.query("SELECT r.id,r.mode,r.seats,r.price_xaf-r.discount_xaf," + GIVEN_BACK + ",r.state,r.created_at,s.quote_id,r.ended_at,r.dispute_until FROM ride_reservation r "
                    + "JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id WHERE r.gate_hash=? AND r.client_account_id=? "
                    + "AND r.state NOT IN ('awaiting_payment','confirmed','driver_arrived','boarded') ORDER BY r.created_at DESC LIMIT 20",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getInt(3), rs.getLong(4), rs.getObject(5, Long.class),
                            rs.getString(6), instant(rs.getObject(7, LocalDateTime.class)), rs.getString(8),
                            rs.getObject(9, LocalDateTime.class) == null ? null : instant(rs.getObject(9, LocalDateTime.class)),
                            disputeUntil(rs.getString(6), rs.getObject(9, LocalDateTime.class), rs.getObject(10, LocalDateTime.class)) },
                    gate, actor.toString());
            List<PastRide> past = new ArrayList<>();
            for (Object[] r : rows) {
                var quote = quotes.forRideLocked(actor, UUID.fromString((String) r[7]));
                past.add(new PastRide(UUID.fromString((String) r[0]), (String) r[1], (Integer) r[2], (Long) r[3], (Long) r[4],
                        (String) r[5], (Instant) r[6], quote == null ? null : quote.destination(), (Instant) r[8], (Instant) r[9]));
            }
            return new Out<>(List.copyOf(past), null);
        });
    }

    /**
     * A finished ride's deadline for a payment dispute, never null: the stored one, or 48 hours after its end for a ride
     * that has none (as the dispute itself is then judged). Null for a ride that did not finish.
     */
    private static Instant disputeUntil(String state, LocalDateTime endedAt, LocalDateTime stored) {
        if (!"finished".equals(state) || endedAt == null) return null;
        return stored != null ? instant(stored) : instant(endedAt).plus(com.waka.mobility.incident.DisputeWindow.VOYAGE);
    }

    /**
     * A city ride this account drove, for his history (founder, 22 December 2026, K84): what he earned with it, never the
     * client's price nor what the client got back. {@code clientFirstName}: the first name or nickname the client chose, as
     * during the ride, for the 30 minutes the two may still reach each other; then null (founder, 31 December 2026: « Faut pas
     * garder [...] les pseudos des gens »), as for a ride nobody made or an account closed since. {@code paid}: the client had paid, so a problem may be
     * reported. {@code shareHeld}: its money still waits for « Es-tu bien arrivé ? » or for the assistance.
     */
    public record DrivenRide(UUID reservationId, String mode, int seats, long driverXaf, String state, Instant createdAt,
            Instant endedAt, String clientFirstName, boolean paid, boolean shareHeld) {
        @Override public String toString() { return "DrivenRide[REDACTED]"; }
    }
    static final int DRIVEN_RIDES = 30;

    /**
     * The 30 latest city rides the caller drove, finished or cancelled, newest first; those in progress are in {@code
     * driverRides}, and one its client let expire without paying never happened. A share taken back by an approved refund
     * is no longer his: it is left out of the amount.
     */
    public List<DrivenRide> drivenRides(char[] token, String client) {
        return readRides(token, client, session -> {
            Instant contact = micros(session.serverTime()).minus(com.waka.identity.files.RideChatService.AFTER_RIDE);
            var rows = jdbc.query("SELECT r.id,r.mode,r.seats,r.state,r.created_at,r.ended_at,r.client_account_id,"
                    + "a.status IN ('ACTIVE','DISABLED'),r.state IN ('finished','client_absent') OR r.refund_xaf IS NOT NULL,"
                    + "COALESCE(r.arrival_held,0)=1,CASE WHEN r.state='finished' THEN " + SHARE_LEFT + " ELSE 0 END "
                    + "FROM ride_reservation r JOIN identity_account a ON a.gate_hash=r.gate_hash AND a.id=r.client_account_id "
                    + "WHERE r.gate_hash=? AND r.driver_account_id=? AND r.state IN ('finished','client_absent','cancelled_by_client','cancelled_by_driver') "
                    + "ORDER BY r.created_at DESC,r.id LIMIT " + DRIVEN_RIDES,
                    (rs, n) -> {
                        LocalDateTime ended = rs.getObject(6, LocalDateTime.class);
                        boolean named = rs.getBoolean(8) && "finished".equals(rs.getString(4)) && ended != null && instant(ended).isAfter(contact);
                        return new Object[] { UUID.fromString(rs.getString(1)), rs.getString(2), rs.getInt(3), rs.getString(4),
                                instant(rs.getObject(5, LocalDateTime.class)), ended == null ? null : instant(ended),
                                named ? UUID.fromString(rs.getString(7)) : null, rs.getBoolean(9), rs.getBoolean(10), rs.getLong(11) };
                    }, gate, session.accountId().toString());
            // Each client's name is read once, however many rides they took with this driver.
            Map<UUID, String> called = new java.util.HashMap<>();
            List<DrivenRide> driven = new ArrayList<>();
            for (Object[] r : rows) {
                UUID who = (UUID) r[6];
                if (who != null && profiles != null && !called.containsKey(who)) called.put(who, nameShown(who));
                driven.add(new DrivenRide((UUID) r[0], (String) r[1], (Integer) r[2], (Long) r[9], (String) r[3], (Instant) r[4],
                        (Instant) r[5], who == null ? null : called.get(who), (Boolean) r[7], (Boolean) r[8]));
            }
            return new Out<>(List.copyOf(driven), null);
        });
    }

    /** R15: every ride the driver carries now (several shared clients with a direction), oldest first. */
    public List<RideView> driverRides(char[] token, String client) { return driverRides(token, client, false); }

    /** The same, saying which paying clients had their identity video accepted (K84), only for an app that asks. */
    public List<RideView> driverRides(char[] token, String client, boolean identity) {
        return readRides(token, client, session -> {
            String actor = session.accountId().toString();
            var ids = jdbc.queryForList("SELECT id FROM ride_reservation WHERE gate_hash=? AND driver_account_id=? "
                    + "AND active_marker=1 AND state IN ('awaiting_payment','confirmed','driver_arrived','boarded') ORDER BY created_at LIMIT 10",
                    String.class, gate, actor);
            var verified = !identity ? Set.<String>of() : Set.copyOf(jdbc.queryForList("SELECT DISTINCT r.id FROM ride_reservation r "
                    + "JOIN identity_video v ON v.gate_hash=r.gate_hash AND v.account_id=r.client_account_id AND v.state='accepted' "
                    + "WHERE r.gate_hash=? AND r.driver_account_id=? AND r.active_marker=1 AND r.state IN ('confirmed','driver_arrived','boarded')",
                    String.class, gate, actor));
            return new Out<>(ids.stream().map(id -> verified.contains(id) ? ride(id, actor).verified() : ride(id, actor)).toList(), null);
        });
    }

    /** The driver at the agreed point: arrive, board (client code), finish, or declare the client absent after five minutes. */
    public RideView driverAction(char[] token, String client, UUID rideId, String action, String code) {
        if (rideId == null || !Set.of("arrive", "board", "finish", "client_absent", "cancel").contains(action)) throw invalid();
        if ("board".equals(action) && (code == null || !code.matches("[0-9]{6}"))) throw invalid();
        // Who is told once the transaction is over: nobody when the action had already been done.
        List<java.util.function.Consumer<ClientAlerts>> news = new ArrayList<>();
        String driver = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear();
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            if ("finish".equals(action)) {
                // Lock order of a finish (see ReferralBonuses): the driver's own account (session), the client's account,
                // then the ride's row; a payment settling for this client takes his account before the ride's row too.
                var payer = jdbc.queryForList("SELECT client_account_id FROM ride_reservation WHERE gate_hash=? AND id=? AND driver_account_id=?",
                        String.class, gate, rideId.toString(), actor);
                if (!payer.isEmpty()) {
                    jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, payer.getFirst());
                }
            }
            expireHolds(now);
            var rows = jdbc.query("SELECT state,arrived_at,boarding_code_mac,price_xaf,boarding_failures,client_account_id FROM ride_reservation WHERE gate_hash=? AND id=? AND driver_account_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2, LocalDateTime.class), rs.getString(3), rs.getLong(4), rs.getInt(5), rs.getString(6) },
                    gate, rideId.toString(), actor);
            if (rows.isEmpty()) return new Out<String>(null, RideException.Code.NOT_FOUND);
            String state = (String) rows.getFirst()[0];
            String id = rideId.toString();
            UUID passenger = UUID.fromString((String) rows.getFirst()[5]);
            switch (action) {
                case "arrive" -> {
                    if ("driver_arrived".equals(state)) break;
                    if (!"confirmed".equals(state)) return new Out<String>(null, RideException.Code.NOT_PAID);
                    jdbc.update("UPDATE ride_reservation SET state='driver_arrived',arrived_at=?,near_alert_at=COALESCE(near_alert_at,?) WHERE gate_hash=? AND id=?",
                            sql(now), sql(now), gate, id);
                    signals.rideOnceKept(passenger, session.accountId());
                    news.add(a -> a.driverArrived(passenger));
                }
                case "board" -> {
                    if ("boarded".equals(state)) break;
                    if (!"driver_arrived".equals(state) && !"confirmed".equals(state)) return new Out<String>(null, RideException.Code.NOT_PAID);
                    // Wrong codes are counted under the row lock; after ten the code can no longer be tried (no brute force).
                    if ((Integer) rows.getFirst()[4] >= MAX_BOARDING_FAILURES) return new Out<String>(null, RideException.Code.BOARDING_LOCKED);
                    if (!same((String) rows.getFirst()[2], codeMac(id, code))) {
                        jdbc.update("UPDATE ride_reservation SET boarding_failures=boarding_failures+1 WHERE gate_hash=? AND id=?", gate, id);
                        return new Out<String>(null, RideException.Code.WRONG_CODE);
                    }
                    jdbc.update("UPDATE ride_reservation SET state='boarded',boarded_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
                    signals.rideOnceKept(passenger, session.accountId());
                }
                case "finish" -> {
                    if ("finished".equals(state)) break;
                    if (!"boarded".equals(state)) return new Out<String>(null, RideException.Code.NOT_BOARDED);
                    Integer metres = metresFromArrival(id, actor, now);
                    if (finishAsking(id, actor, now, metres, now.minus(CLIENT_BEFORE_END))) {
                        Instant until = answerUntil(id);
                        news.add(a -> a.arrivalAsked(passenger, metres, now, until));
                    }
                }
                case "client_absent" -> {
                    if ("client_absent".equals(state)) break;
                    LocalDateTime arrived = (LocalDateTime) rows.getFirst()[1];
                    if (!"driver_arrived".equals(state) || arrived == null) return new Out<String>(null, RideException.Code.NOT_ARRIVED);
                    if (now.isBefore(instant(arrived).plus(WAIT))) return new Out<String>(null, RideException.Code.TOO_EARLY);
                    // R08/R13: no automatic penalty; the client is refunded and a human review stays possible.
                    long refund = end(id, "client_absent", now, (Long) rows.getFirst()[3]);
                    news.add(a -> a.declaredAbsent(passenger, refund));
                }
                default -> {
                    if ("cancelled_by_driver".equals(state)) break;
                    if (!Set.of("awaiting_payment", "confirmed", "driver_arrived").contains(state)) return new Out<String>(null, RideException.Code.ALREADY_BOARDED);
                    long refund = end(id, "cancelled_by_driver", now, "awaiting_payment".equals(state) ? null : (Long) rows.getFirst()[3]);
                    news.add(a -> a.driverCancelled(passenger, refund));
                }
            }
            return new Out<>(actor, null);
        }));
        news.forEach(this::tell);
        // Done and kept: the screen is read after his turn, so the next person does not wait for it.
        return sessions.afterwards(() -> ride(rideId.toString(), driver));
    }

    /** A21: the client cancels before boarding; R08: full refund of what was paid, no penalty. */
    public RideView cancelByClient(char[] token, String client, UUID rideId) {
        if (rideId == null) throw invalid();
        UUID[] driver = new UUID[1];
        RideView done = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            driver[0] = null;
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            expireHolds(now);
            var rows = jdbc.query("SELECT state,price_xaf,driver_account_id FROM ride_reservation WHERE gate_hash=? AND id=? AND client_account_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getLong(2), rs.getString(3) }, gate, rideId.toString(), actor);
            if (rows.isEmpty()) return new Out<RideView>(null, RideException.Code.NOT_FOUND);
            String state = (String) rows.getFirst()[0];
            if (Set.of("awaiting_payment", "confirmed", "driver_arrived").contains(state)) {
                end(rideId.toString(), "cancelled_by_client", now, "awaiting_payment".equals(state) ? null : (Long) rows.getFirst()[1]);
                driver[0] = UUID.fromString((String) rows.getFirst()[2]);
            } else if (!state.startsWith("cancelled") && !"expired".equals(state)) {
                return new Out<RideView>(null, RideException.Code.ALREADY_BOARDED);
            }
            return new Out<>(ride(rideId.toString(), actor), null);
        }));
        if (driver[0] != null) tell(a -> a.clientCancelled(driver[0]));
        return done;
    }

    // ---- What the server tells and ends by itself (founder, 15 December 2026) ----

    // ---- « Es-tu bien arrivé ? » (founder, 16 December 2026, « Demander au client ») ----
    // Founder, 29 December 2026 (« c'est uniquement à l'arrivé validé par les deux parties que l'argent arrive instantanément
    // sur le compte chauffeur »): every ride its driver ends asks its client, near the arrival or far from it.

    // Founder, 31 December 2026 (« GPS du client s'il est au bon endroit et en plus on lui pose la question de s'il est bien
    // arrivé après 10min ca valide automatiquement »): the short time follows the client's phone, no longer the driver's.

    /** With the client's phone this near the arrival, a ride that ended waits for its client {@link #NEAR_ANSWER} only. */
    public static final int ARRIVAL_METRES = 500;
    /** Founder, 29 December 2026 (« Payé après 10 min »). The time to dispute the payment is not shortened. */
    public static final Duration NEAR_ANSWER = Duration.ofMinutes(10);
    /**
     * Where the client is at the end of the ride: at the arrival when their phone said so on board, no longer ago than the first
     * one; otherwise the first thing it says after the end, within the second one. Later, they may have walked.
     */
    public static final Duration CLIENT_BEFORE_END = Duration.ofMinutes(2), CLIENT_AFTER_END = Duration.ofMinutes(10);
    /**
     * « Elsewhere » is only believed this long after the end when the driver ended it at the arrival: the question that rings five
     * minutes later makes people open Ouimoon from wherever they went since. When the driver was not there, or when his place is
     * unknown, it is believed as long as « at the arrival ».
     */
    public static final Duration ELSEWHERE_AFTER_END = Duration.ofMinutes(3);

    // Founder, 1 January 2027 (« une alerte insistante est envoyé au client [...] si il ne réponds toujours pas une analyse se
    // lance avec un message au chauffeur pour lui dire ce qui se passe et que son argent arrive sous 1h max [...] et si il ne
    // réponds tjrs pas l'argent va au chauffeur »; by form « Payé en 1 h au plus » and « L'assistance décide » when the
    // client's phone is elsewhere).

    /** Without the client's phone at the arrival, the answer is awaited this long after the end, no longer for hours. */
    public static final Duration ANSWER = Duration.ofMinutes(60);
    /** The question rings at the end of the ride, then {@link #RINGS} times more, this far apart, as long as nobody answers. */
    public static final Duration RING_EVERY = Duration.ofMinutes(5);
    public static final int RINGS = 2;
    /** Still no answer this long after the end: the silence is looked into, its driver told, its client written to. */
    public static final Duration CHECK_AFTER = Duration.ofMinutes(15);
    /**
     * Until when the client answers, for a ride {@code r}: {@link #NEAR_ANSWER} after its end (or after their phone was
     * found, when that came later) near the arrival, otherwise (far from it, or the client's position unknown) {@link #ANSWER}
     * after it. Nobody having answered by then, {@link #settleArrivals} pays or asks the assistance.
     */
    static final String ANSWER_UNTIL = "LEAST(r.dispute_until,IF(r.arrival_client_near=1,TIMESTAMPADD(MINUTE,"
            + NEAR_ANSWER.toMinutes() + ",GREATEST(r.ended_at,r.arrival_client_at)),TIMESTAMPADD(MINUTE," + ANSWER.toMinutes() + ",r.ended_at)))";
    /** A ride {@code r} whose client was asked and has neither answered nor disputed the payment: its money waits. */
    public static final String SILENT = "r.arrival_held=1 AND r.state='finished' AND r.arrival_answer IS NULL AND NOT EXISTS (SELECT 1 FROM incident i "
            + "WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND i.category='payment' AND i.reporter_role='client')";

    private Instant answerUntil(String id) {
        return instant(jdbc.queryForObject("SELECT " + ANSWER_UNTIL + " FROM ride_reservation r WHERE r.gate_hash=? AND r.id=?", LocalDateTime.class, gate, id));
    }

    /** At the arrival: {@link #ARRIVAL_METRES} at most, never more than half of the ride, or a short one would never leave it. */
    private static boolean atArrival(int metres, double ride) { return metres <= Math.min(ARRIVAL_METRES, ride / 2); }

    /**
     * Writes the client's « no » among the payment disputes ({@code answered}), or their silence when their phone was elsewhere
     * ({@code clientMetres} from the arrival), inside the caller's transaction; gives its incident, or null when the assistance
     * has already closed this payment for good (the driver had disputed it): nothing is left to decide.
     */
    @FunctionalInterface public interface ArrivalReports {
        UUID notArrivedLocked(String rideId, String client, String driver, Integer metres, Integer clientMetres, boolean answered, Instant now);
    }
    private volatile ArrivalReports arrivalReports;
    public void useArrivalReports(ArrivalReports reports) { this.arrivalReports = reports; }

    /**
     * A finished ride whose money waits. {@code state}: {@code asked} (the client may answer until {@code answerBefore}),
     * {@code disputed} (the assistance decides, {@code incidentId}) or, in the answer to a « yes » only, {@code confirmed}.
     * {@code metres}: how far the driver's phone was from the arrival, null when its position was not known (the time to
     * answer follows the client's).
     * {@code driverXaf}: for the driver only, the share that waits (the client never sees it, 9 December 2026).
     */
    public record ArrivalView(UUID reservationId, Instant createdAt, String viewerRole, String state, Instant answerBefore, Integer metres, long driverXaf,
            UUID incidentId) { }
    /**
     * {@code paid}: drivers paid in this round; {@code busy} and {@code blocked} as in {@link Closed}; {@code referred}: rides
     * given to the assistance, their client silent and their phone elsewhere.
     */
    public record Arrived(int paid, int busy, List<Blocked> blocked, int referred) {
        public Arrived(int paid, int busy, List<Blocked> blocked) { this(paid, busy, blocked, 0); }
    }

    private record Waiting(String id, Instant createdAt, String client, String driver, String state, boolean held, Instant until, Integer metres, String answer, long driverXaf) { }
    private static final String WAITING = "SELECT r.id,r.client_account_id,r.driver_account_id,r.state,r.arrival_held," + ANSWER_UNTIL
            + ",r.arrival_distance_m,r.arrival_answer,r.driver_xaf,r.created_at FROM ride_reservation r WHERE r.gate_hash=? AND ";
    private static Waiting waiting(java.sql.ResultSet rs) throws java.sql.SQLException {
        LocalDateTime until = rs.getObject(6, LocalDateTime.class);
        return new Waiting(rs.getString(1), instant(rs.getObject(10, LocalDateTime.class)), rs.getString(2), rs.getString(3), rs.getString(4), rs.getInt(5) == 1, until == null ? null : instant(until),
                rs.getObject(7, Integer.class), rs.getString(8), rs.getLong(9));
    }

    /** The account's own finished rides whose money still waits, as client or as driver, newest first. */
    public List<ArrivalView> arrivals(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            var views = jdbc.query(WAITING + "arrival_held=1 AND (client_account_id=? OR driver_account_id=?) ORDER BY ended_at DESC,id LIMIT 50",
                    (rs, n) -> waiting(rs), gate, actor, actor).stream().map(ride -> arrival(ride, actor, now)).filter(Objects::nonNull).toList();
            return new Out<>(views, null);
        }));
    }
    /**
     * In the minute between the last second to answer and the round that pays the driver, nothing is asked any more of the
     * client (null); the driver's share still waits, and he goes on reading it: never earned before it is his.
     */
    private ArrivalView arrival(Waiting ride, String viewer, Instant now) {
        boolean isClient = viewer.equals(ride.client);
        UUID dispute = clientDispute(ride);
        String state = dispute != null ? "disputed" : !isClient || ride.answer == null && !now.isAfter(ride.until) ? "asked" : null;
        return state == null ? null : new ArrivalView(UUID.fromString(ride.id), ride.createdAt, isClient ? "client" : "driver", state,
                "asked".equals(state) ? ride.until : null, ride.metres, isClient ? 0 : ride.driverXaf, dispute);
    }
    /** The payment dispute the client opened on this ride, by a « no » or from Activity; both see it. */
    private UUID clientDispute(Waiting ride) {
        return jdbc.queryForList("SELECT id FROM incident WHERE gate_hash=? AND ride_reservation_id=? AND reporter_account_id=? AND category='payment'",
                String.class, gate, ride.id, ride.client).stream().findFirst().map(UUID::fromString).orElse(null);
    }

    /**
     * The client's answer, once: « yes » pays the driver at once, « no » gives it to the assistance and the money goes on
     * waiting. The same answer again changes nothing; another one is refused, and so is any answer once the time to dispute
     * is over or, for a « yes », once the client disputes the payment. Only the ride's client: for anyone else, its driver
     * included, the ride does not exist.
     */
    public ArrivalView answerArrival(char[] token, String client, UUID rideId, boolean arrived) {
        if (rideId == null) throw invalid();
        List<java.util.function.Consumer<ClientAlerts>> news = new ArrayList<>();
        ArrivalView done = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear();
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString(), id = rideId.toString();
            var parties = jdbc.queryForList("SELECT driver_account_id FROM ride_reservation WHERE gate_hash=? AND id=? AND client_account_id=?",
                    String.class, gate, id, actor);
            if (parties.isEmpty()) return new Out<ArrivalView>(null, RideException.Code.NOT_FOUND);
            // The two accounts, then the ride's row, as when a ride ends.
            jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id IN (?,?) ORDER BY id FOR UPDATE", String.class, gate,
                    parties.getFirst(), actor);
            Waiting ride = jdbc.query(WAITING + "id=? AND arrival_asked_at IS NOT NULL FOR UPDATE", (rs, n) -> waiting(rs), gate, id).stream().findFirst().orElse(null);
            if (ride == null) return new Out<ArrivalView>(null, RideException.Code.ARRIVAL_NOT_ASKED);
            UUID driver = UUID.fromString(ride.driver);
            if (ride.answer != null && !ride.answer.equals(arrived ? "yes" : "no")) return new Out<ArrivalView>(null, RideException.Code.ALREADY_ANSWERED);
            UUID dispute = clientDispute(ride);
            if (ride.answer == null) {
                if (!ride.held || now.isAfter(ride.until) || (arrived && dispute != null)) return new Out<ArrivalView>(null, RideException.Code.ANSWER_CLOSED);
                if (!arrived && dispute == null) {
                    dispute = Objects.requireNonNull(arrivalReports, "ARRIVAL_REPORTS_MISSING").notArrivedLocked(id, ride.client, ride.driver, ride.metres, null, true, now);
                    if (dispute == null) return new Out<ArrivalView>(null, RideException.Code.ANSWER_CLOSED);
                }
                jdbc.update("UPDATE ride_reservation SET arrival_answer=?,arrival_answered_at=? WHERE gate_hash=? AND id=?", arrived ? "yes" : "no", sql(now), gate, id);
                if (arrived) {
                    settleHeldLocked(id, now);
                    news.add(a -> a.arrivalConfirmed(driver, ride.driverXaf));
                } else {
                    signals.rideOnceKept(session.accountId(), driver);
                    news.add(a -> a.arrivalDenied(driver, ride.driverXaf));
                }
            }
            return new Out<>(new ArrivalView(rideId, ride.createdAt, "client", arrived ? "confirmed" : "disputed", null, ride.metres, 0, arrived ? null : dispute), null);
        }));
        news.forEach(this::tell);
        return done;
    }

    /**
     * The phone of the ride's client says where it is: on board near the arrival, or just after the end. Only its distance
     * from the arrival is kept. On board, the last one replaces the others; after the end, only the first one counts, and
     * none when the server ended a forgotten ride (nobody knows when the client got out), nor « elsewhere » too late
     * ({@link #ELSEWHERE_AFTER_END}). Anything else changes nothing and is not an error. For anyone but the client, the driver included, the ride does not exist.
     */
    public void clientAtArrival(char[] token, String client, UUID rideId, GeoPoint here) {
        if (rideId == null || here == null) throw invalid();
        unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString(), id = rideId.toString();
            record Asked(String quote, boolean ended, boolean counts, boolean elsewhereCounts) { }
            var rows = jdbc.query("SELECT s.quote_id,r.state='finished',r.state='boarded' OR (r.state='finished' AND r.arrival_held=1 AND r.arrival_answer IS NULL "
                    + "AND r.arrival_client_at IS NULL AND r.closed_by_system=0 AND r.ended_at>=?),r.state='boarded' OR r.ended_at>=? OR r.arrival_distance_m IS NULL "
                    + "OR r.arrival_distance_m>" + ARRIVAL_METRES + " FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash "
                    + "AND s.id=r.search_id WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? FOR UPDATE",
                    (rs, n) -> new Asked(rs.getString(1), rs.getBoolean(2), rs.getBoolean(3), rs.getBoolean(4)), sql(now.minus(CLIENT_AFTER_END)),
                    sql(now.minus(ELSEWHERE_AFTER_END)), gate, id, actor);
            if (rows.isEmpty()) return new Out<Boolean>(null, RideException.Code.NOT_FOUND);
            boolean ended = rows.getFirst().ended;
            var quote = rows.getFirst().counts ? quotes.forRideLocked(session.accountId(), UUID.fromString(rows.getFirst().quote)) : null;
            if (quote == null) return new Out<>(false, null);
            int away = (int) Math.round(metres(here, quote.destination()));
            boolean near = atArrival(away, metres(quote.origin(), quote.destination()));
            if (!near && !rows.getFirst().elsewhereCounts) return new Out<>(false, null);
            // On board, only « at the arrival » is worth keeping: far from it, the ride simply goes on.
            jdbc.update("UPDATE ride_reservation SET arrival_client_near=?,arrival_client_distance_m=?,arrival_client_at=? WHERE gate_hash=? AND id=?",
                    near ? (Integer) 1 : ended ? (Integer) 0 : null, near || ended ? (Integer) away : null, near || ended ? sql(now) : null, gate, id);
            if (!ended) return new Out<>(true, null);
            // After the end, the time to answer may have changed: the driver's open screen reads it again.
            signals.rideOnceKept(jdbc, gate, id);
            return new Out<>(true, null);
        }));
    }

    /** Run every minute with {@link #closeForgotten}, in the same way: one turn of the queue per ride, its rows never waited for. */
    public Arrived settleArrivals(Instant at) {
        Instant now = micros(at);
        int paid = 0, busy = 0, given = 0;
        var blocked = new ArrayList<Blocked>();
        blockedUntil.values().removeIf(until -> !now.isBefore(until));
        for (String id : jdbc.queryForList("SELECT r.id FROM ride_reservation r WHERE r.gate_hash=? AND " + ARRIVAL_OVER + " ORDER BY r.ended_at,r.id LIMIT "
                + (ROUND + blockedUntil.size()), String.class, gate, sql(now))) {
            if (blockedUntil.containsKey(id)) continue;
            boolean[] referred = new boolean[1];
            RuntimeException[] cause = new RuntimeException[1];
            try {
                var news = sessions.throughGate(turn -> {
                    referred[0] = false;
                    try { return settleArrival(id, now, referred); }
                    catch (RuntimeException failure) { cause[0] = failure; throw failure; }
                });
                if (news == null) continue;
                if (referred[0]) given++; else paid++;
                tell(news);
            } catch (RuntimeException failure) {
                if (cause[0] == null || com.waka.referrals.ReferralPayouts.busy(cause[0])) { busy++; continue; }
                blockedUntil.put(id, now.plus(BLOCKED_RETRY));
                blocked.add(new Blocked(UUID.fromString(id), reason(cause[0])));
            }
        }
        return new Arrived(paid, busy, List.copyOf(blocked), given);
    }
    private java.util.function.Consumer<ClientAlerts> settleArrival(String id, Instant now, boolean[] referred) {
        lockPartiesAndRide(id);
        var share = jdbc.query("SELECT r.driver_account_id,r.driver_xaf FROM ride_reservation r WHERE r.gate_hash=? AND " + ARRIVAL_OVER + " AND r.id=?",
                (rs, n) -> Map.entry(UUID.fromString(rs.getString(1)), rs.getLong(2)), gate, sql(now), id);
        if (share.isEmpty()) return null;
        if (referLocked(id, now)) {
            var client = UUID.fromString(jdbc.queryForObject("SELECT client_account_id FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, id));
            referred[0] = true;
            return a -> a.arrivalUnanswered(client, share.getFirst().getKey(), share.getFirst().getValue());
        }
        settleHeldLocked(id, now);
        return a -> a.arrivalPaid(share.getFirst().getKey(), share.getFirst().getValue());
    }

    /**
     * Nobody answered and the client's phone was elsewhere: the assistance decides, as after a « no ». False when the driver is
     * to be paid: the phone was at the arrival, or nobody knows where it was (founder, 1 January 2027: the silence of a client
     * never keeps a driver waiting for the assistance), or the assistance has already answered about this payment.
     */
    private boolean referLocked(String id, Instant now) {
        record Silent(String client, String driver, Integer metres, Integer clientMetres) { }
        var silent = jdbc.query("SELECT r.client_account_id,r.driver_account_id,r.arrival_distance_m,r.arrival_client_distance_m FROM ride_reservation r "
                + "WHERE r.gate_hash=? AND r.id=? AND " + SILENT + " AND r.arrival_client_near=0",
                (rs, n) -> new Silent(rs.getString(1), rs.getString(2), rs.getObject(3, Integer.class), rs.getObject(4, Integer.class)), gate, id)
                .stream().findFirst().orElse(null);
        if (silent == null) return false;
        if (Objects.requireNonNull(arrivalReports, "ARRIVAL_REPORTS_MISSING").notArrivedLocked(id, silent.client, silent.driver, silent.metres,
                silent.clientMetres, false, now) == null) return false;
        jdbc.update("UPDATE ride_reservation SET arrival_referred_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
        signals.rideOnceKept(jdbc, gate, id);
        return true;
    }

    /** {@code rung}: clients asked again in this round; {@code checked}: rides looked into, their client to be written to. */
    public record Chased(int rung, List<Checked> checked) { }
    /** A ride nobody answered about {@link #CHECK_AFTER} after its end. */
    public record Checked(UUID ride, UUID client) {
        @Override public String toString() { return "Checked[REDACTED]"; }
    }

    /**
     * Run every minute after {@link #settleArrivals}: the question rings again, then the silence is looked into and its driver
     * told. One statement marks each ride, only while it still waits, so each message leaves once. A server that was stopped
     * does not catch up: the client is rung once, for what should have been said meanwhile.
     */
    public Chased chaseArrivals(Instant at) {
        Instant now = micros(at);
        int rung = 0;
        record Asked(String id, UUID client, int rings, int due, Instant until, boolean near) { }
        for (Asked ride : jdbc.query("SELECT r.id,r.client_account_id,r.arrival_rings,LEAST(" + RINGS + ",TIMESTAMPDIFF(MINUTE,r.ended_at,?) DIV "
                + RING_EVERY.toMinutes() + ")," + ANSWER_UNTIL + ",r.arrival_client_near=1 FROM ride_reservation r WHERE r.gate_hash=? AND " + SILENT
                + " AND r.arrival_rings<" + RINGS + " AND r.ended_at<=TIMESTAMPADD(MINUTE,-" + RING_EVERY.toMinutes() + "*(r.arrival_rings+1),?) AND "
                + ANSWER_UNTIL + ">? ORDER BY r.ended_at,r.id LIMIT " + ROUND,
                (rs, n) -> new Asked(rs.getString(1), UUID.fromString(rs.getString(2)), rs.getInt(3), rs.getInt(4),
                        instant(rs.getObject(5, LocalDateTime.class)), rs.getBoolean(6)), sql(now), gate, sql(now), sql(now))) {
            if (!marked("arrival_rings=" + ride.due, ride.id, "r.arrival_rings=" + ride.rings)) continue;
            rung++;
            tell(a -> a.arrivalAskedAgain(ride.client, now, ride.until, ride.near));
        }
        var checked = new ArrayList<Checked>();
        record Silent(String id, UUID client, UUID driver, long driverXaf, Instant until, boolean elsewhere) { }
        for (Silent ride : jdbc.query("SELECT r.id,r.client_account_id,r.driver_account_id,r.driver_xaf," + ANSWER_UNTIL + ",r.arrival_client_near IS NOT NULL "
                + "FROM ride_reservation r WHERE r.gate_hash=? AND " + SILENT + " AND r.arrival_rings IS NOT NULL AND r.arrival_checked_at IS NULL "
                + "AND (r.arrival_client_near IS NULL OR r.arrival_client_near=0) AND r.ended_at<=? AND " + ANSWER_UNTIL + ">? ORDER BY r.ended_at,r.id LIMIT " + ROUND,
                (rs, n) -> new Silent(rs.getString(1), UUID.fromString(rs.getString(2)), UUID.fromString(rs.getString(3)), rs.getLong(4),
                        instant(rs.getObject(5, LocalDateTime.class)), rs.getBoolean(6)), gate, sql(now.minus(CHECK_AFTER)), sql(now))) {
            if (!marked("arrival_checked_at=?", ride.id, "r.arrival_checked_at IS NULL", sql(now))) continue;
            checked.add(new Checked(UUID.fromString(ride.id), ride.client));
            tell(a -> a.arrivalChecked(ride.driver, ride.driverXaf, now, ride.until, ride.elsewhere));
        }
        return new Chased(rung, List.copyOf(checked));
    }
    /** {@code change} on this ride, only while its client is still silent and {@code still} holds. */
    private boolean marked(String change, String id, String still, Object... values) {
        var all = new ArrayList<>(List.of(values));
        all.add(gate);
        all.add(id);
        try {
            return jdbc.update("UPDATE ride_reservation r SET r." + change + " WHERE r.gate_hash=? AND r.id=? AND " + SILENT + " AND " + still, all.toArray()) == 1;
        } catch (RuntimeException busy) { return false; /* its row is taken: the next minute tries again */ }
    }

    /**
     * Shares out the money of a ride that was waiting for its client, as its end would have done, and only once; also called
     * by a refund of the finance, which then takes it back. Behind the locks of the two accounts and of the ride's row.
     */
    public void settleHeldLocked(String id, Instant now) {
        var row = jdbc.query("SELECT driver_account_id,ended_at,dispute_until FROM ride_reservation WHERE gate_hash=? AND id=? AND state='finished' AND arrival_held=1",
                (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), instant(rs.getObject(3, LocalDateTime.class)) }, gate, id);
        if (row.isEmpty()) return;
        settle(id, (String) row.getFirst()[0], (Instant) row.getFirst()[1], (Instant) row.getFirst()[2], now);
        jdbc.update("UPDATE ride_reservation SET arrival_held=NULL WHERE gate_hash=? AND id=?", gate, id);
        // His driver's open screen says that the share waits: it reads again as soon as the money has moved.
        signals.rideOnceKept(jdbc, gate, id);
    }

    /** How far the driver's phone is from the ride's arrival; null without a position of less than a minute. */
    private Integer metresFromArrival(String id, String driver, Instant now) {
        GeoPoint here = freshDriverPositionLocked(UUID.fromString(driver), now, POSITION_FRESHNESS);
        if (here == null) return null;
        var row = jdbc.queryForObject("SELECT r.client_account_id,s.quote_id FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash "
                + "AND s.id=r.search_id WHERE r.gate_hash=? AND r.id=?", (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, id);
        var quote = quotes.forRideLocked(UUID.fromString(row[0]), UUID.fromString(row[1]));
        return quote == null ? null : (int) Math.round(metres(here, quote.destination()));
    }

    /** This ride was just paid (called by the payments, outside their transaction): its driver may go. */
    public void paid(UUID rideId) {
        if (rideId == null) return;
        jdbc.query("SELECT driver_account_id,driver_xaf FROM ride_reservation WHERE gate_hash=? AND id=? AND state='confirmed'",
                (rs, n) -> Map.entry(UUID.fromString(rs.getString(1)), rs.getLong(2)), gate, rideId.toString())
                .forEach(ride -> tell(a -> a.ridePaid(ride.getKey(), ride.getValue())));
    }

    /**
     * {@code finished}: drivers paid; {@code refunded}: clients refunded; {@code busy}: in use at that moment, taken at the
     * next round; {@code blocked}: the server cannot settle them, so somebody must look.
     */
    public record Closed(int reminded, int finished, int refunded, int busy, List<Blocked> blocked) { }
    /** A ride whose money cannot leave its hold, and why: no person, no place, no amount. */
    public record Blocked(UUID ride, String reason) { }
    /** The blocked rides and when each is tried again: said once an hour, and never in the way of the others. */
    private final Map<String, Instant> blockedUntil = new java.util.concurrent.ConcurrentHashMap<>();
    private static final Duration BLOCKED_RETRY = Duration.ofHours(1);
    private static final int ROUND = 200;

    private static final String OPEN_RIDES = " FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id "
            + "JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id WHERE r.gate_hash=? AND ";
    /** Boarded, its expected end before the given time. */
    private static final String LEFT_OPEN = "r.state='boarded' AND TIMESTAMPADD(SECOND,CEIL(q.distance_metres/" + TOWN_METRES_PER_SECOND
            + "),r.boarded_at)<=?";
    /** Paid, nobody boarded, its payment time over before the given time. */
    private static final String NEVER_BOARDED = "r.state IN ('confirmed','driver_arrived') AND r.hold_expires_at<=?";
    /** Paid before the given time, its client's code not entered. */
    private static final String CODE_MISSING = "r.state IN ('confirmed','driver_arrived') AND EXISTS (SELECT 1 FROM payment p "
            + "WHERE p.gate_hash=r.gate_hash AND p.target_id=r.id AND p.purpose='ride' AND p.applied=1 AND p.settled_at<=?)";
    /** A report of one of the two that the assistance has not answered yet: nothing moves by itself meanwhile. */
    private static final String NOT_REPORTED = " AND NOT EXISTS (SELECT 1 FROM incident i WHERE i.gate_hash=r.gate_hash "
            + "AND i.ride_reservation_id=r.id AND i.state<>'decided' AND NOT "
            + com.waka.mobility.incident.PersistentIncidentService.ANSWERED_EMERGENCY + ")";
    private static final String DISPUTED = "EXISTS (SELECT 1 FROM incident i WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND i.category='payment' "
            + "AND i.reporter_role='client' AND i.state<>'decided')";
    private static final String REFUND_ASKED = "EXISTS (SELECT 1 FROM refund_request f WHERE f.gate_hash=r.gate_hash AND f.ride_reservation_id=r.id AND f.state='pending')";
    /**
     * The waiting rides nothing holds any more: the client said no and the assistance decided, or the time to answer is over.
     * Only the client's own payment dispute holds the money. A report about anything else does not: the driver would see his
     * share wait and guess a report he must never learn of (« Assistance seule », 12 December 2026).
     */
    private static final String ARRIVAL_OVER = "r.arrival_held=1 AND r.state='finished' AND (r.arrival_answer='no' OR " + ANSWER_UNTIL + "<?) "
            + "AND NOT " + DISPUTED + " AND NOT " + REFUND_ASKED;
    /**
     * The rides of a client whose money waits: id, time of the order, what he had to pay, and what it waits for. A dispute
     * already decided is never asked again: a « yes » would be refused. Three values: now, the gate, the client.
     */
    public static final String KEPT_FOR_CLIENT = "SELECT r.id,r.created_at,r.price_xaf-r.discount_xaf,CASE WHEN r.state='boarded' THEN 'riding' "
            + "WHEN r.state<>'finished' THEN 'paid' WHEN " + DISPUTED + " OR " + REFUND_ASKED + " THEN 'disputed' "
            + "WHEN r.arrival_answer IS NULL AND " + ANSWER_UNTIL + ">=? AND NOT EXISTS (SELECT 1 FROM incident i WHERE i.gate_hash=r.gate_hash "
            + "AND i.ride_reservation_id=r.id AND i.category='payment' AND i.reporter_role='client') THEN 'asked' "
            // Silent and their phone elsewhere: within the minute the assistance has it, never « paid to your driver ».
            + "WHEN r.arrival_client_near=0 AND " + SILENT + " THEN 'disputed' ELSE 'leaving' END "
            + "FROM ride_reservation r WHERE r.gate_hash=? AND r.client_account_id=? AND (r.state IN ('confirmed','driver_arrived','boarded') OR r.arrival_held=1)";

    /**
     * Founder, 15 December 2026: no ride keeps its money for ever. Run every minute. A boarded ride left open finishes
     * exactly as when its driver touches « Terminer » (its client asked, same time to dispute, counted from now); a paid ride
     * nobody boarded is cancelled as when its driver cancels, its client refunded in full. Each ride in its own turn of
     * the common queue, read again there: whoever of the driver, the client and this round comes first decides, once.
     */
    public Closed closeForgotten(Instant at) {
        Instant now = micros(at);
        LocalDateTime limit = sql(now.minus(CLOSED_AFTER));
        int finished = 0, refunded = 0, busy = 0;
        var blocked = new ArrayList<Blocked>();
        blockedUntil.values().removeIf(until -> !now.isBefore(until));
        for (String condition : List.of(LEFT_OPEN, NEVER_BOARDED)) {
            for (String id : jdbc.queryForList("SELECT r.id" + OPEN_RIDES + condition + NOT_REPORTED + " ORDER BY r.created_at,r.id LIMIT "
                    + (ROUND + blockedUntil.size()), String.class, gate, limit)) {
                if (blockedUntil.containsKey(id)) continue;
                RuntimeException[] cause = new RuntimeException[1];
                try {
                    var news = sessions.throughGate(turn -> {
                        try { return close(id, condition, limit, now); }
                        catch (RuntimeException failure) { cause[0] = failure; throw failure; }
                    });
                    if (news == null) continue;
                    if (LEFT_OPEN.equals(condition)) finished++; else refunded++;
                    tell(news);
                } catch (RuntimeException failure) {
                    // Its own row or account in use, or the queue itself unavailable: the next minute takes it.
                    if (cause[0] == null || com.waka.referrals.ReferralPayouts.busy(cause[0])) { busy++; continue; }
                    blockedUntil.put(id, now.plus(BLOCKED_RETRY));
                    blocked.add(new Blocked(UUID.fromString(id), reason(cause[0])));
                }
            }
        }
        int reminded = remind(now, CODE_MISSING, "code_reminder_at", "state IN ('confirmed','driver_arrived')", sql(now.minus(CODE_REMINDER)),
                (driver, share) -> tell(a -> a.codeReminder(driver, share)))
                + remind(now, LEFT_OPEN, "finish_reminder_at", "state='boarded'", sql(now.minus(FINISH_REMINDER)),
                (driver, share) -> tell(a -> a.finishReminder(driver, share)));
        return new Closed(reminded, finished, refunded, busy, List.copyOf(blocked));
    }

    /** The service's own codes as they are; of anything else only its class: a message could hold a value. */
    private static String reason(RuntimeException failure) {
        String message = failure.getMessage();
        return message != null && message.matches("[A-Z][A-Z_]{2,59}") ? message : failure.getClass().getSimpleName();
    }

    /**
     * One ride, behind the locks of a finish; null when it no longer waits. The whole town waits behind this turn, so a row
     * already taken is never waited for.
     */
    private java.util.function.Consumer<ClientAlerts> close(String id, String condition, LocalDateTime limit, Instant now) {
        String[] parties = lockPartiesAndRide(id);
        var waiting = jdbc.query("SELECT r.price_xaf,r.driver_xaf" + OPEN_RIDES + condition + NOT_REPORTED + " AND r.id=?",
                (rs, n) -> new long[] { rs.getLong(1), rs.getLong(2) }, gate, limit, id);
        if (waiting.isEmpty()) return null;
        long price = waiting.getFirst()[0], share = waiting.getFirst()[1];
        UUID driver = UUID.fromString(parties[0]), rider = UUID.fromString(parties[1]);
        java.util.function.Consumer<ClientAlerts> news;
        if (LEFT_OPEN.equals(condition)) {
            // Founder, 29 December 2026 (« c'est uniquement à l'arrivé validé par les deux parties »): ended by the server, its
            // client is asked as well, in the same way. Where the two phones are then says nothing any more.
            if (finishAsking(id, parties[0], now, null, null)) {
                Instant until = answerUntil(id);
                news = a -> a.rideClosed(rider, driver, share, now, until);
            } else news = a -> { };
        } else {
            long refund = end(id, "cancelled_by_driver", now, price);
            news = a -> a.rideNeverStarted(rider, driver, refund);
        }
        jdbc.update("UPDATE ride_reservation SET closed_by_system=1 WHERE gate_hash=? AND id=?", gate, id);
        return news;
    }

    /** The two accounts, then the ride's row, none of them waited for; gives the driver and the client. */
    private String[] lockPartiesAndRide(String id) {
        String[] parties = jdbc.queryForObject("SELECT driver_account_id,client_account_id FROM ride_reservation WHERE gate_hash=? AND id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, id);
        jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id IN (?,?) ORDER BY id FOR UPDATE NOWAIT", String.class,
                gate, parties[0], parties[1]);
        jdbc.queryForList("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR UPDATE NOWAIT", String.class, gate, id);
        return parties;
    }

    /** Reminds, once each ({@code mark} is when), the drivers of the rides {@code waiting} since {@code before}; how many. */
    private int remind(Instant now, String waiting, String mark, String still, LocalDateTime before, java.util.function.BiConsumer<UUID, Long> alert) {
        int reminded = 0;
        for (var ride : jdbc.query("SELECT r.id,r.driver_account_id,r.driver_xaf" + OPEN_RIDES + waiting + " AND r." + mark
                + " IS NULL ORDER BY r.created_at,r.id LIMIT " + ROUND,
                (rs, n) -> new Object[] { rs.getString(1), UUID.fromString(rs.getString(2)), rs.getLong(3) }, gate, before)) {
            try {
                // One statement marks the ride, only while it still waits: the reminder leaves once.
                if (jdbc.update("UPDATE ride_reservation SET " + mark + "=? WHERE gate_hash=? AND id=? AND " + mark + " IS NULL AND " + still,
                        sql(now), gate, ride[0]) != 1) continue;
            } catch (RuntimeException busy) { continue; /* its row is taken: the next minute reminds him */ }
            reminded++;
            alert.accept((UUID) ride[1], (Long) ride[2]);
        }
        return reminded;
    }

    // ---- Helpers ----

    /**
     * A boarded ride ends carried out: behind the locks of the driver, of the client and of the ride's row. Its money stays in
     * the ride's hold until the client has answered. False, and nobody is asked, for a ride that holds no money (never paid
     * through the ledger). What the client's phone said on board is forgotten unless it is no older than {@code since} (null:
     * always forgotten).
     */
    private boolean finishAsking(String id, String driver, Instant now, Integer metres, Instant since) {
        finished(id, driver, now);
        if (com.waka.finance.Ledger.balance(jdbc, gate, com.waka.finance.Ledger.hold("ride", id)) == 0) return false;
        // Written from left to right: the time of the client's word, which decides, is the last of the three to be forgotten.
        LocalDateTime kept = sql(since == null ? now.plusSeconds(1) : since);
        jdbc.update("UPDATE ride_reservation SET arrival_asked_at=?,arrival_distance_m=?,arrival_held=1,arrival_rings=0,arrival_client_near=IF(arrival_client_at<?,NULL,arrival_client_near),"
                + "arrival_client_distance_m=IF(arrival_client_at<?,NULL,arrival_client_distance_m),arrival_client_at=IF(arrival_client_at<?,NULL,arrival_client_at) "
                + "WHERE gate_hash=? AND id=?", sql(now), metres, kept, kept, kept, gate, id);
        return true;
    }
    /** Records the end and gives the ride's own deadline for a payment dispute. */
    private Instant finished(String id, String driver, Instant now) {
        // Founder, 6 December 2026: the ride's own deadline for a payment dispute, frozen now with the window in force.
        Instant deadline = com.waka.mobility.incident.DisputeWindow.rideDeadline(jdbc, gate, now);
        jdbc.update("UPDATE ride_reservation SET state='finished',ended_at=?,dispute_until=?,active_marker=NULL WHERE gate_hash=? AND id=?",
                sql(now), sql(deadline), gate, id);
        com.waka.finance.PromotionService.usedLocked(jdbc, gate, id, now);
        com.waka.drivers.SubscriptionService.startTrialIfFirst(jdbc, gate, driver, now, "ride_reservation", id);
        signals.rideOnceKept(jdbc, gate, id);
        return deadline;
    }

    /**
     * The rides nobody paid in time, ended even when neither phone asks again: the launch offer reserved on one goes back to
     * its budget. Called every few seconds; the queue is entered only when there is one to end. Returns how many.
     */
    public int endUnpaidRides() {
        Integer over = jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND state='awaiting_payment' AND hold_expires_at<=?",
                Integer.class, gate, sql(micros(clock.instant())));
        return over == null || over == 0 ? 0 : sessions.throughGate(now -> expireHolds(micros(now)));
    }

    /** An unpaid reservation past its payment window frees the car, at the latest when somebody books or answers. */
    private int expireHolds(Instant now) {
        int ended = jdbc.update("UPDATE ride_reservation SET state='expired',active_marker=NULL,ended_at=? WHERE gate_hash=? AND state='awaiting_payment' AND hold_expires_at<=?",
                sql(now), gate, sql(now));
        if (ended == 0) return 0;
        // K43: a launch offer reserved on a ride that will never be paid goes back to its budget. Only the rides really ended
        // just above: one whose payment was being confirmed at that very second is paid, and keeps its offer.
        for (Object[] over : jdbc.query("SELECT id,discount_xaf FROM ride_reservation WHERE gate_hash=? AND state='expired' AND ended_at=?",
                (rs, n) -> new Object[] { rs.getString(1), rs.getLong(2) }, gate, sql(now))) {
            if ((Long) over[1] > 0) com.waka.finance.PromotionService.releaseLocked(jdbc, gate, (String) over[0], now);
            signals.rideOnceKept(jdbc, gate, (String) over[0]);
        }
        return ended;
    }
    /**
     * R03/R05/R14, at the end of a ride just recorded as finished: the paid price leaves the ride's hold in one journal,
     * which cannot be posted twice. The driver's share goes to his earnings, the whole commission to Ouimoon. Founder,
     * 6 December 2026: the bonuses owed to the eligible referrers of the client (Bclient) and of the driver (Bchauffeur)
     * are held ({@link com.waka.referrals.ReferralBonuses#hold}), nothing posted for them yet; they are paid out of the
     * commission the next day at 04:00 Douala (« Tout le jour versé à 4 h ») with no payment dispute open. The amounts
     * come from the pricing engine with the real eligibility and must give back the price, commission and share stored at
     * acceptance, otherwise the whole transaction is aborted. A launch offer changes none of them: Ouimoon's promotion
     * account completed the hold up to the full price. A ride never paid through the ledger moves nothing. {@code endedAt}
     * and {@code deadline} are the ride's own, which its bonuses follow; {@code now} is when the money moves: later than its
     * end when the client was asked whether they arrived.
     */
    private void settle(String id, String driver, Instant endedAt, Instant deadline, Instant now) {
        String hold = com.waka.finance.Ledger.hold("ride", id);
        if (com.waka.finance.Ledger.balance(jdbc, gate, hold) == 0) return;
        var row = jdbc.queryForList("SELECT r.client_account_id,r.price_xaf,r.commission_xaf,r.driver_xaf,r.discount_xaf,s.quote_id FROM ride_reservation r "
                + "JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id WHERE r.gate_hash=? AND r.id=?", gate, id).getFirst();
        String payer = (String) row.get("client_account_id");
        var quote = quotes.forRideLocked(UUID.fromString(payer), UUID.fromString((String) row.get("quote_id")));
        if (quote == null) throw new IllegalStateException("RIDE_SETTLEMENT_MISMATCH");
        // The referees' rows, then the referrers' rows, each pair in ascending id order (lock order in ReferralBonuses).
        long paidByClient = ((Number) row.get("price_xaf")).longValue() - ((Number) row.get("discount_xaf")).longValue();
        var referrers = com.waka.referrals.ReferralBonuses.eligibleReferrersLocked(jdbc, gate, payer, driver, paidByClient, endedAt);
        String clientReferrer = referrers.client(), driverReferrer = referrers.driver();
        FareCalculation fare = fare(quote, clientReferrer != null, driverReferrer != null);
        if (fare.priceXaf() != ((Number) row.get("price_xaf")).longValue() || fare.commissionXaf() != ((Number) row.get("commission_xaf")).longValue()
                || fare.driverXaf() != ((Number) row.get("driver_xaf")).longValue()) {
            throw new IllegalStateException("RIDE_SETTLEMENT_MISMATCH");
        }
        jdbc.update("UPDATE ride_reservation SET client_referrer_bonus_xaf=?,driver_referrer_bonus_xaf=? WHERE gate_hash=? AND id=?",
                fare.payerReferrerXaf(), fare.driverReferrerXaf(), gate, id);
        long held = (clientReferrer != null ? fare.payerReferrerXaf() : 0) + (driverReferrer != null ? fare.driverReferrerXaf() : 0);
        // The commission stays whole with Ouimoon until the bonuses are paid from it.
        com.waka.finance.Ledger.release(jdbc, gate, hold, now, com.waka.finance.Ledger.parts(com.waka.finance.Ledger.earnings(driver), fare.driverXaf(),
                com.waka.finance.Ledger.REVENUE, fare.wakaBeforeCostsXaf() + held), genuine(id));
        // One person who referred both the client and the driver is owed both parts, in one bonus.
        com.waka.referrals.ReferralBonuses.hold(jdbc, gate, id, clientReferrer, fare.payerReferrerXaf(), driverReferrer, fare.driverReferrerXaf(),
                endedAt, deadline);
    }
    /** Whether the price, the parts and the two people of the ride are those the server wrote when the driver accepted. */
    private boolean genuine(String id) {
        return com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.RIDE, id);
    }
    /**
     * Ends a ride that was not carried out. {@code refund} is its full price when it was paid: the client gets back what
     * he paid (the price less his launch offer) and the offer's part returns to Ouimoon's promotion account. Returns what
     * the client got back, 0 when he had not paid.
     */
    private long end(String id, String state, Instant now, Long refund) {
        var row = jdbc.queryForList("SELECT client_account_id,discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", gate, id).getFirst();
        String payer = (String) row.get("client_account_id");
        long discount = ((Number) row.get("discount_xaf")).longValue();
        Long paid = refund == null ? null : refund - discount;
        jdbc.update("UPDATE ride_reservation SET state=?,ended_at=?,active_marker=NULL,refund_xaf=? WHERE gate_hash=? AND id=?",
                state, sql(now), paid, gate, id);
        if (paid != null) {
            // R08/R14: the refund lands in the client's WAKA credit at once.
            com.waka.finance.Ledger.release(jdbc, gate, com.waka.finance.Ledger.hold("ride", id), now,
                    com.waka.finance.Ledger.parts(com.waka.finance.Ledger.account(payer), paid, com.waka.finance.PromotionService.ACCOUNT, discount),
                    genuine(id));
        }
        com.waka.finance.PromotionService.releaseLocked(jdbc, gate, id, now);
        signals.rideOnceKept(jdbc, gate, id);
        return paid == null ? 0 : paid;
    }
    /**
     * Road reports (security review of 10 December 2026): this driver's own position, when he is online and sent it less
     * than {@code freshness} ago, otherwise null. When he reports, a locking read of his presence row, so his own
     * simultaneous reports wait for each other. To be called inside the caller's session transaction.
     */
    public GeoPoint freshDriverPositionLocked(UUID driver, Instant now, Duration freshness) {
        return jdbc.query("SELECT account_id,key_id,position_cipher,destination_cipher FROM driver_presence WHERE gate_hash=? AND account_id=? "
                + "AND online=1 AND position_cipher IS NOT NULL AND position_at>=?" + PersistentSessionService.rowLock(),
                (rs, n) -> candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4)),
                gate, driver.toString(), sql(now.minus(freshness)))
                .stream().filter(Objects::nonNull).map(Candidate::position).filter(Objects::nonNull).findFirst().orElse(null);
    }
    /** How many drivers are online in one cell of about 1.1 km (0.01 degree, as for the driver alerts). */
    public record DriverCell(int lat, int lng, int drivers) { }
    /**
     * Founder, 13 December 2026 (« Chauffeurs près de toi », only when at least three drivers are online around the
     * client's last departure): the drivers online with a fresh position, counted per cell of about 1.1 km. Only the
     * cells and their counts leave this method, never a driver nor his position.
     */
    public List<DriverCell> onlineDriverCells(Instant now) {
        Map<Long, Integer> counts = new java.util.HashMap<>();
        for (Candidate c : online(now)) {
            if (c.position() == null) continue;
            int lat = cell(c.position().latitude()), lng = cell(c.position().longitude());
            counts.merge(((long) lat << 32) | (lng & 0xffffffffL), 1, Integer::sum);
        }
        List<DriverCell> cells = new ArrayList<>();
        counts.forEach((key, n) -> cells.add(new DriverCell((int) (key >> 32), (int) (long) key, n)));
        return List.copyOf(cells);
    }
    private static int cell(BigDecimal degrees) {
        return degrees.movePointRight(2).setScale(0, java.math.RoundingMode.FLOOR).intValueExact();
    }
    private List<Candidate> online(Instant now) {
        return jdbc.query("SELECT account_id,key_id,position_cipher,destination_cipher FROM driver_presence WHERE gate_hash=? AND online=1 AND position_at>=?",
                (rs, n) -> candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4)),
                gate, sql(now.minus(POSITION_FRESHNESS))).stream().filter(Objects::nonNull).toList();
    }
    /** One driver as online(now) would list him, or null: the proposal's recheck reads his row only. */
    private Candidate onlineDriver(String driver, Instant now) {
        return jdbc.query("SELECT account_id,key_id,position_cipher,destination_cipher FROM driver_presence WHERE gate_hash=? AND online=1 AND position_at>=? AND account_id=?",
                (rs, n) -> candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4)),
                gate, sql(now.minus(POSITION_FRESHNESS)), driver).stream().filter(Objects::nonNull).findFirst().orElse(null);
    }
    /**
     * Online with a position of less than a minute (POSITION_FRESHNESS), as every driver a search may reach. A locking
     * read, as the presence row is already locked: the latest position, never the transaction's older snapshot.
     */
    private boolean freshPosition(String driver, Instant now) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM driver_presence WHERE gate_hash=? AND account_id=? AND online=1 "
                + "AND position_cipher IS NOT NULL AND position_at>=? FOR UPDATE", Integer.class, gate, driver, sql(now.minus(POSITION_FRESHNESS)));
        return n != null && n > 0;
    }
    /** The driver's presence row, locked: it serializes the car's acceptances. Null without a row or with an old key. */
    private Candidate presenceLocked(String driver) {
        return jdbc.query("SELECT account_id,key_id,position_cipher,destination_cipher FROM driver_presence WHERE gate_hash=? AND account_id=? FOR UPDATE",
                (rs, n) -> candidate(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getBytes(4)), gate, driver)
                .stream().filter(Objects::nonNull).findFirst().orElse(null);
    }
    private Candidate candidate(String driver, String keyId, byte[] position, byte[] destination) {
        if (!crypto.keyId().equals(keyId)) return null;
        return new Candidate(driver, position == null ? null : point(crypto.decrypt(position, positionAad(driver, keyId))),
                destination == null ? null : point(crypto.decrypt(destination, destinationAad(driver, keyId))));
    }
    private static GeoPoint point(byte[] canonical) {
        String[] p = new String(canonical, StandardCharsets.US_ASCII).split(",");
        return new GeoPoint(new BigDecimal(p[0]), new BigDecimal(p[1]));
    }
    /** A ride whose three minutes to pay are over holds no seat, even before the queue has ended it. */
    private static final Load NOBODY = new Load(0, 0, false);
    /** The same for every car that carries somebody, in one question (the index by state: the rides in progress only). */
    private Map<String, Load> loads(Instant now) {
        Map<String, Load> all = new HashMap<>();
        jdbc.query("SELECT r.driver_account_id,COUNT(*),SUM(r.seats),SUM(r.mode='vip') FROM ride_reservation r WHERE r.gate_hash=? "
                + "AND r.state IN ('awaiting_payment','confirmed','driver_arrived','boarded') AND r.active_marker=1 "
                + "AND (r.state<>'awaiting_payment' OR r.hold_expires_at>?) GROUP BY r.driver_account_id",
                rs -> { all.put(rs.getString(1), new Load(rs.getInt(2), rs.getInt(3), rs.getInt(4) > 0)); }, gate, sql(now));
        return Map.copyOf(all);
    }
    private Load load(String driver, Instant now) {
        return jdbc.queryForObject("SELECT COUNT(*),COALESCE(SUM(r.seats),0),COALESCE(SUM(r.mode='vip'),0) "
                + "FROM ride_reservation r WHERE r.gate_hash=? AND r.driver_account_id=? AND r.active_marker=1 "
                + "AND (r.state<>'awaiting_payment' OR r.hold_expires_at>?)",
                (rs, n) -> new Load(rs.getInt(1), rs.getInt(2), rs.getInt(3) > 0), gate, driver, sql(now));
    }
    /** A ride of his is under way, its client already on board or awaited. */
    private boolean carries(String driver) {
        return !jdbc.queryForList("SELECT 1 FROM ride_reservation WHERE gate_hash=? AND driver_account_id=? AND active_marker=1 "
                + "AND state IN ('awaiting_payment','confirmed','driver_arrived','boarded') LIMIT 1", Integer.class, gate, driver).isEmpty();
    }
    /** Whether he may drive, as read less than half a minute ago: for what is shown to him, never for a decision. */
    public boolean mayDriveForReading(UUID driver, Instant now) {
        return rightsOf.read(driver.toString(), now, at -> rights(driver.toString(), at)).drives();
    }
    /** Seats the driver's approved vehicle offers, when his access is effective; null otherwise. */
    private Integer offeredSeats(String driver, Instant now) { return rights(driver, now).seats(); }
    private Rights rights(String driver, Instant now) {
        // Founder, 19 December 2026: a suspended (or closed) account drives nobody, whatever its file says.
        // K116: whether he is paid to bring something back is read with it, never one more question to the database.
        var active = jdbc.queryForList("SELECT EXISTS(" + BRINGS_BACK + ") FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", Integer.class,
                gate, driver, gate, driver);
        if (active.isEmpty()) return new Rights(false, null);
        var basis = applications.accessBasisLocked(UUID.fromString(driver), now);
        boolean drives = Set.of("active", "provisional").contains(DriverAccessService.evaluate(basis, now).access());
        // He may drive, but his car offers no seat before he has handed it over.
        return new Rights(drives, drives && active.getFirst() == 0 ? basis.offeredSeats() : null);
    }
    /**
     * R13/R15: a driver without direction takes one reservation at a time (shared group or VIP); a driver with a
     * direction takes only shared ones, several while seats last. Founder, 30 December 2026 (« baisser le nombre de place de
     * partagé à 3 places »): the groups of a car make three people at most together, even when its file offers five seats. A group
     * alone is held by its quote, so a search of four or five ordered before still finds its car.
     */
    private boolean fits(Candidate car, String mode, int seats, int offeredSeats, Instant now) {
        return seats <= offeredSeats && fits(car, load(car.driver(), now), mode, seats, offeredSeats);
    }
    private static boolean fits(Candidate car, Load load, String mode, int seats, int offeredSeats) {
        if (seats > offeredSeats) return false;
        if (car.destination() == null) return load.active() == 0;
        if (!"shared".equals(mode) || load.vip()) return false;
        return load.active() == 0 || load.seats() + seats <= Math.min(PersistentQuoteService.MAX_SHARED_SEATS, offeredSeats);
    }
    private record Seen(GeoPoint position, Instant at) { }
    /** The driver's own fresh position (online, less than a minute old) with its server time, or null. */
    private Seen driverPosition(String driver) {
        Instant since = micros(clock.instant()).minus(POSITION_FRESHNESS);
        return jdbc.query("SELECT account_id,key_id,position_cipher,position_at FROM driver_presence WHERE gate_hash=? AND account_id=? AND online=1 AND position_at>=?",
                (rs, n) -> {
                    if (!crypto.keyId().equals(rs.getString(2))) return null;
                    String[] p = new String(crypto.decrypt(rs.getBytes(3), positionAad(rs.getString(1), rs.getString(2))), StandardCharsets.US_ASCII).split(",");
                    return new Seen(new GeoPoint(new BigDecimal(p[0]), new BigDecimal(p[1])), instant(rs.getObject(4, LocalDateTime.class)));
                }, gate, driver, sql(since)).stream().filter(Objects::nonNull).findFirst().orElse(null);
    }
    private boolean liveProposal(UUID searchId, Instant now) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=? AND search_id=? AND state='sent' AND expires_at>?",
                Integer.class, gate, searchId.toString(), sql(now));
        return n != null && n > 0;
    }
    /**
     * Revised R15 (1 Nov 2026): a refusal is not final. A client still searching comes back to a driver who refused him,
     * or let the 30 s run out, one minute after that answer: the driver may have come closer, or changed his mind.
     */
    private Set<String> answeredRecently(UUID searchId, Instant now) {
        return Set.copyOf(jdbc.queryForList("SELECT DISTINCT driver_account_id FROM ride_proposal WHERE gate_hash=? AND search_id=? "
                + "AND (state='accepted' OR COALESCE(responded_at,expires_at)>?)", String.class, gate, searchId.toString(), sql(now.minus(REPROPOSE))));
    }
    private boolean proposedRecently(UUID searchId, String driver, Instant now) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=? AND search_id=? AND driver_account_id=? "
                + "AND (state='accepted' OR COALESCE(responded_at,expires_at)>?)",
                Integer.class, gate, searchId.toString(), driver, sql(now.minus(REPROPOSE)));
        return n != null && n > 0;
    }
    /** Price, commission and share of a quote; bonuses are only established at the end of the paid ride ({@link #settle}). */
    private FareCalculation fare(PersistentQuoteService.QuoteForRide quote) { return fare(quote, false, false); }
    private FareCalculation fare(PersistentQuoteService.QuoteForRide quote, boolean payerReferrerEligible, boolean driverReferrerEligible) {
        var schedule = fares.findByVersion(quote.fareVersion());
        BigDecimal metres = BigDecimal.valueOf(quote.distanceMetres());
        return "vip".equals(quote.mode()) ? engine.vip(schedule, metres, payerReferrerEligible, driverReferrerEligible)
                : engine.shared(schedule, metres, quote.passengerCount(), payerReferrerEligible, driverReferrerEligible);
    }
    private SearchView searchView(String id, String actor, Instant now, boolean replay) {
        var row = jdbc.query("SELECT state,expires_at,reservation_id FROM ride_search WHERE gate_hash=? AND id=?",
                (rs, n) -> new Object[] { rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3) }, gate, id).getFirst();
        String state = (String) row[0];
        if ("searching".equals(state) && !now.isBefore((Instant) row[1])) state = "expired";
        return new SearchView(UUID.fromString(id), state, (Instant) row[1], "searching".equals(state) && liveProposal(UUID.fromString(id), now),
                row[2] == null ? null : ride((String) row[2], actor), replay);
    }
    /** The client sees the price, the driver only his share; only the client sees the boarding code; points come from the quote. */
    private RideView ride(String id, String viewer) {
        return rideOf(id, viewer).orElseThrow(() -> new RideException(RideException.Code.NOT_FOUND));
    }
    /** Only for its client and its driver: for anybody else, the ride does not exist. */
    private Optional<RideView> rideOf(String id, String viewer) {
        return jdbc.query("SELECT r.*,s.quote_id," + GIVEN_BACK + " AS given_back," + SHARE_LEFT + " AS share_left," + com.waka.identity.files.RideChatService.FROM_OTHER + " AS from_other FROM ride_reservation r "
                + "JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id WHERE r.gate_hash=? AND r.id=? AND (r.client_account_id=? OR r.driver_account_id=?)", (rs, n) -> {
            String clientId = rs.getString("client_account_id");
            boolean isClient = viewer.equals(clientId);
            String state = rs.getString("state");
            String code = null;
            if (isClient && ACTIVE.contains(state)) {
                if (!crypto.keyId().equals(rs.getString("key_id"))) throw new RideException(RideException.Code.SERVICE_UNAVAILABLE);
                code = new String(crypto.decrypt(rs.getBytes("boarding_code_cipher"), codeAad(id, rs.getString("key_id"))), StandardCharsets.US_ASCII);
            }
            var quote = ordered(UUID.fromString(clientId), UUID.fromString(rs.getString("quote_id")));
            LocalDateTime arrived = rs.getObject("arrived_at", LocalDateTime.class);
            Seen driver = isClient && FOLLOWED.contains(state) ? driverPosition(rs.getString("driver_account_id")) : null;
            DriverCard card = isClient && PAID.contains(state) ? cardShown(UUID.fromString(rs.getString("driver_account_id"))) : null;
            // Founder, 12 December 2026: the first name or nickname the client chose, never his full name.
            String clientName = !isClient && PAID.contains(state) && profiles != null ? nameShown(UUID.fromString(clientId)) : null;
            byte[] proposed = rs.getBytes("proposal_cipher");
            String rideKey = rs.getString("key_id");
            boolean keyOk = crypto.keyId().equals(rideKey);
            GeoPoint pickup = pickup(id, rs.getBytes("meeting_cipher"), rideKey, quote);
            Integer eta = !isClient ? null : "driver_arrived".equals(state) ? Integer.valueOf(0) : driver == null ? null
                    : etaSeconds(driver.position(), "boarded".equals(state) ? quote.destination() : pickup,
                            roadFactor(quote.origin(), quote.destination(), quote.distanceMetres()));
            MeetingProposal proposal = proposed != null && keyOk && MEETING_STATES.contains(state)
                    ? new MeetingProposal(point(crypto.decrypt(proposed, meetingAad(id, rideKey, "proposed"))), rs.getString("proposal_by"),
                            instant(rs.getObject("proposal_at", LocalDateTime.class)))
                    : null;
            // Founder, 31 December 2026: nothing of the client stays with the driver once the contact is over. He finds the
            // district again in his history, not the door.
            boolean over = !ACTIVE.contains(state) && !("finished".equals(state)
                    && micros(clock.instant()).isBefore(instant(rs.getObject("ended_at", LocalDateTime.class)).plus(com.waka.identity.files.RideChatService.AFTER_RIDE)));
            boolean far = !isClient && over;
            // Founder, 9 December 2026: « le chauffeur ne voit que sa part et le client que son net à payer ». The client
            // gets the price (with his launch offer below), never the driver's share; the driver his share, never the price.
            return new RideView(UUID.fromString(id), rs.getString("mode"), rs.getInt("seats"),
                    isClient ? rs.getLong("price_xaf") : 0, isClient ? 0 : rs.getLong("finished".equals(state) ? "share_left" : "driver_xaf"),
                    state, instant(rs.getObject("hold_expires_at", LocalDateTime.class)), arrived == null ? null : instant(arrived),
                    isClient ? "client" : "driver", code, (Long) rs.getObject(isClient ? "given_back" : "refund_xaf", Long.class),
                    far ? district(pickup) : pickup, far ? district(quote.destination()) : quote.destination(),
                    driver == null ? null : driver.position(), driver == null ? null : driver.at(),
                    isClient || !far && !driverRoadsApart.getAsBoolean() ? quotes.route(quote.quoteId()) : null, card, clientName,
                    // K43: only the client sees his launch offer; the driver sees his normal price and share.
                    isClient ? rs.getLong("discount_xaf") : 0, proposal,
                    // Founder, 9 December 2026: how many messages the other party sent, so the screen shows a new one.
                    over ? 0 : rs.getInt("from_other"), eta);
        }, viewer, gate, id, viewer, viewer).stream().findFirst();
    }
    /** To about a kilometre. */
    private static GeoPoint district(GeoPoint exact) {
        return new GeoPoint(exact.latitude().setScale(2, java.math.RoundingMode.HALF_UP), exact.longitude().setScale(2, java.math.RoundingMode.HALF_UP));
    }
    /** The meeting point agreed since, or the departure ordered. */
    private GeoPoint pickup(String ride, byte[] meeting, String keyId, PersistentQuoteService.QuoteForRide quote) {
        return meeting != null && crypto.keyId().equals(keyId) ? point(crypto.decrypt(meeting, meetingAad(ride, keyId, "agreed"))) : quote.origin();
    }

    /**
     * Founder, 9 December 2026: the one who ordered set the base point; the client or the driver of the ride may propose
     * another meeting point, at most {@link #MEETING_RADIUS_METRES} from the ordered departure, before the driver arrives.
     * A new proposal replaces the pending one; the same point again by the same party changes nothing.
     */
    public RideView proposeMeetingPoint(char[] token, String client, UUID rideId, GeoPoint point) {
        if (rideId == null || point == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString(), id = rideId.toString();
            expireHolds(now);
            Meeting m = meetingLocked(id, actor);
            if (m == null) return new Out<RideView>(null, RideException.Code.NOT_FOUND);
            if (!MEETING_STATES.contains(m.state)) return new Out<RideView>(null, RideException.Code.MEETING_CLOSED);
            if (!crypto.keyId().equals(m.keyId)) return new Out<RideView>(null, RideException.Code.SERVICE_UNAVAILABLE);
            var quote = quotes.forRideLocked(UUID.fromString(m.client), UUID.fromString(m.quote));
            if (metres(point, quote.origin()) > MEETING_RADIUS_METRES) return new Out<RideView>(null, RideException.Code.MEETING_TOO_FAR);
            String role = actor.equals(m.client) ? "client" : "driver";
            if (m.proposal != null && role.equals(m.by)
                    && point(crypto.decrypt(m.proposal, meetingAad(id, m.keyId, "proposed"))).canonical().equals(point.canonical())) {
                return new Out<>(ride(id, actor), null);
            }
            if (m.changes >= MAX_MEETING_CHANGES) return new Out<RideView>(null, RideException.Code.TOO_MANY_CHANGES);
            jdbc.update("UPDATE ride_reservation SET proposal_cipher=?,proposal_by=?,proposal_at=?,meeting_changes=meeting_changes+1 WHERE gate_hash=? AND id=?",
                    crypto.encrypt(point.canonical().getBytes(StandardCharsets.US_ASCII), meetingAad(id, m.keyId, "proposed")), role, sql(now), gate, id);
            signals.rideOnceKept(jdbc, gate, id);
            return new Out<>(ride(id, actor), null);
        }));
    }

    /**
     * The other party answers the proposal it saw ({@code point} must be the pending one, or PROPOSAL_CHANGED): accepted,
     * it becomes the meeting point; refused, the point stays as it was. The proposer cannot answer his own proposal.
     */
    public RideView answerMeetingPoint(char[] token, String client, UUID rideId, boolean accept, GeoPoint point) {
        if (rideId == null || point == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString(), id = rideId.toString();
            expireHolds(now);
            Meeting m = meetingLocked(id, actor);
            if (m == null) return new Out<RideView>(null, RideException.Code.NOT_FOUND);
            if (!MEETING_STATES.contains(m.state)) return new Out<RideView>(null, RideException.Code.MEETING_CLOSED);
            String role = actor.equals(m.client) ? "client" : "driver";
            if (m.proposal == null || role.equals(m.by)) return new Out<RideView>(null, RideException.Code.NO_PROPOSAL);
            if (!crypto.keyId().equals(m.keyId)) return new Out<RideView>(null, RideException.Code.SERVICE_UNAVAILABLE);
            byte[] plain = crypto.decrypt(m.proposal, meetingAad(id, m.keyId, "proposed"));
            if (!point(plain).canonical().equals(point.canonical())) return new Out<RideView>(null, RideException.Code.PROPOSAL_CHANGED);
            if (accept) {
                jdbc.update("UPDATE ride_reservation SET meeting_cipher=?,proposal_cipher=NULL,proposal_by=NULL,proposal_at=NULL WHERE gate_hash=? AND id=?",
                        crypto.encrypt(plain, meetingAad(id, m.keyId, "agreed")), gate, id);
            } else {
                jdbc.update("UPDATE ride_reservation SET proposal_cipher=NULL,proposal_by=NULL,proposal_at=NULL WHERE gate_hash=? AND id=?", gate, id);
            }
            signals.rideOnceKept(jdbc, gate, id);
            return new Out<>(ride(id, actor), null);
        }));
    }
    private record Meeting(String client, String state, String keyId, byte[] proposal, String by, int changes, String quote) { }
    /** The ride's meeting fields under its row lock, for its client or its driver only (anyone else: not found). */
    private Meeting meetingLocked(String id, String actor) {
        var rows = jdbc.query("SELECT r.client_account_id,r.state,r.key_id,r.proposal_cipher,r.proposal_by,r.meeting_changes,s.quote_id "
                + "FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id "
                + "WHERE r.gate_hash=? AND r.id=? AND (r.client_account_id=? OR r.driver_account_id=?) FOR UPDATE OF r",
                (rs, n) -> new Meeting(rs.getString(1), rs.getString(2), rs.getString(3), rs.getBytes(4), rs.getString(5), rs.getInt(6), rs.getString(7)),
                gate, id, actor, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** Paid and not yet dropped off: the client looks for his car. */
    private static final Set<String> PAID = Set.of("confirmed", "driver_arrived", "boarded");
    /** The first word of the account's name, or null (no name, or no profile service assembled). */
    private String firstName(UUID account) {
        String name = profiles == null ? null : profiles.displayNameLocked(account);
        return name == null ? null : name.trim().split("\\s+")[0];
    }
    // Shown only. In the queue, the rows are read and held as before, never behind somebody who only reads.
    private DriverCard cardShown(UUID driver) {
        return PersistentSessionService.rowLock().isEmpty() ? cards.read(driver, micros(clock.instant()), at -> card(driver)) : card(driver);
    }
    /** What the two parties of a ride called each other, for the thirty minutes after it (founder, 30 December 2026). */
    public com.waka.identity.files.RideChatService.Names calledDuringTheRide() {
        return new com.waka.identity.files.RideChatService.Names() {
            @Override public String ofDriver(UUID driver) { return firstName(driver); }
            @Override public String ofClient(UUID client) { return profiles == null ? null : nameShown(client); }
        };
    }
    private String nameShown(UUID client) {
        return PersistentSessionService.rowLock().isEmpty()
                ? names.read(client, micros(clock.instant()), at -> Optional.ofNullable(profiles.callNameLocked(client))).orElse(null) : profiles.callNameLocked(client);
    }
    private PersistentQuoteService.QuoteForRide ordered(UUID client, UUID quote) {
        return PersistentSessionService.rowLock().isEmpty()
                ? orders.read(new Order(client, quote), micros(clock.instant()), at -> quotes.forRideLocked(client, quote)) : quotes.forRideLocked(client, quote);
    }
    private DriverCard card(UUID driver) {
        var vehicle = applications.vehicleLocked(driver, micros(clock.instant()));
        // Founder, 11 December 2026: shown to the client only, it changes nothing in prices, commissions or assignment.
        Integer condition = vehicle == null ? null
                : com.waka.drivers.VehicleConditionService.validatedLevel(jdbc, gate, driver, applications.vehicleKeyOf(driver, vehicle));
        return DriverCard.of(firstName(driver), vehicle, condition, applications.taxiLocked(driver));
    }
    private String codeMac(String rideId, String code) { return crypto.requestMac(rideId, "ride-boarding-code-v1", code); }
    private byte[] meetingAad(String rideId, String keyId, String use) { return ProfileCrypto.aad("waka-ride-meeting-point-v1", gate, rideId, keyId, use); }
    private byte[] codeAad(String rideId, String keyId) { return ProfileCrypto.aad("waka-ride-boarding-code-v1", gate, rideId, keyId); }
    private byte[] positionAad(String driver, String keyId) { return ProfileCrypto.aad("waka-driver-position-v1", gate, driver, keyId); }
    private byte[] destinationAad(String driver, String keyId) { return ProfileCrypto.aad("waka-driver-destination-v1", gate, driver, keyId); }
    private static boolean same(String a, String b) {
        return MessageDigest.isEqual(a.getBytes(StandardCharsets.US_ASCII), b.getBytes(StandardCharsets.US_ASCII));
    }
    private static Instant earliest(Instant a, Instant b) { return a.isBefore(b) ? a : b; }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static RideException invalid() { return new RideException(RideException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out == null) return null;
        if (out.refusal != null) throw new RideException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "PersistentRideService[REDACTED]"; }
}
