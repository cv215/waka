package com.waka.mobility.quote;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.ServiceArea;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * A08: a five-minute quote for the authenticated client. The distance comes only from the server's
 * route provider and the price only from the explicitly configured fare version; the client sends
 * neither. Nothing is reserved. Construct explicitly once the provider, the served territory and the
 * sale version are adopted; not assembled by default.
 */
public final class PersistentQuoteService {
    public static final Duration VALIDITY = Duration.ofMinutes(5);
    public enum Mode { SHARED, VIP }
    /**
     * {@code route}: the trip's road shape (encoded polyline, display only) from the same maps call as the distance;
     * kept in memory only, so it may be null (provider without shape, or a replay after a restart).
     */
    public record QuoteView(UUID quoteId, String mode, int passengerCount, int distanceMetres, String fareVersion,
            String bandCode, long placePriceXaf, long totalXaf, String currency, Instant createdAt, Instant expiresAt,
            boolean idempotentReplay, String route) { }
    private record Lookup(QuoteView view, QuoteException.Code refusal) { }

    /**
     * City rides. Founder, 30 December 2026: « baisser le nombre de place de partagé à 3 places », the shared seats of one booking as
     * those of a whole car, and the VIP for « un groupe de 4 » (three behind, one in front). A ride of four or five shared seats
     * ordered before still ends; the seats of a voyage between towns have their own rule.
     */
    public static final int MAX_SHARED_SEATS = 3, MAX_VIP_GROUP = 4;

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto crypto;
    private final JdbcFareScheduleRepository fares;
    /** The grid of the next quotes: fixed, or the one the founder chose (21 December 2026). A quote kept keeps its own. */
    private volatile java.util.function.Supplier<String> fareVersion;
    /** Refuses a new price while the founder keeps the rides, or the VIP, on hold. */
    private volatile java.util.function.Consumer<com.waka.controls.AppService> open = service -> { };
    private final RouteDistanceProvider routes;
    private final ServiceArea area;
    private final Clock clock;
    private final PricingEngine engine = new PricingEngine();
    private final String gate;
    /**
     * The same trip asked again within five minutes (the other mode, more seats) reuses the road already measured: showing
     * Partagé and VIP side by side costs one maps call. Exact points only; a missing road is never kept.
     */
    private record KeptRoad(RouteDistanceProvider.RoadRoute road, java.time.Instant at) { }
    /** A road and the map whose service measured it (null for a service that is not switched: local trials). */
    private record Measured(RouteDistanceProvider.RoadRoute road, com.waka.geo.MapProvider by) { }
    /** A quote's line, the map whose service drew it, and its two ends to draw it again for another map. */
    private record KeptRoute(String path, com.waka.geo.MapProvider by, GeoPoint origin, GeoPoint destination) { }
    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): a road measured is kept half a day for both points rounded to about
     * 110 m (three decimals), so the next client of the same neighbourhood towards the same place costs no maps call. The
     * distance of a road does not change with the hour (no traffic is asked); the price is calculated again each time.
     */
    static final Duration ROAD_KEPT = Duration.ofHours(12);
    private final java.util.Map<String, KeptRoad> roads = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(java.util.Map.Entry<String, KeptRoad> eldest) { return size() > 5000; }
    });
    /**
     * New roads measured per account (a maps call each, on the day's allowance shared by everybody): one account cannot use
     * it up and stop the prices of all the others. A road already kept costs nothing and is not counted.
     */
    public static final int ROADS_PER_TEN_MINUTES = 10, ROADS_PER_DAY = 30;
    private static final Duration ASKED_KEPT = Duration.ofHours(24);
    private final java.util.Map<UUID, java.util.ArrayDeque<Instant>> asked = new java.util.HashMap<>();
    private Instant askedSwept = Instant.EPOCH;
    /** Trip shapes by quote, reused for the ride (client's map) and the driver's proposal: never asked twice. */
    private final java.util.Map<String, KeptRoute> routeCache = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(java.util.Map.Entry<String, KeptRoute> eldest) { return size() > 1000; }
    });
    /** Google's lines drawn again by our engine for a screen showing our map (empty: no road), by quote and map. */
    private final java.util.Map<String, String> redrawn = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(java.util.Map.Entry<String, String> eldest) { return size() > 1000; }
    });
    /** Who draws for each map's screen; null: a Google line is never drawn again, it is simply not shown elsewhere. */
    private volatile java.util.function.Function<com.waka.geo.MapProvider, com.waka.geo.RoutePathProvider> drawing;

    /** Founder, 21 December 2026 (« Les trois blocs »): the prices he chose and the services he put on hold. */
    public void follow(java.util.function.Supplier<String> fareVersion, java.util.function.Consumer<com.waka.controls.AppService> open) {
        this.fareVersion = Objects.requireNonNull(fareVersion);
        this.open = Objects.requireNonNull(open);
    }

    /** Founder, 20 December 2026: who draws a quote's line again for a screen that does not show Google's map. */
    public void drawWith(java.util.function.Function<com.waka.geo.MapProvider, com.waka.geo.RoutePathProvider> drawing) {
        this.drawing = drawing;
    }
    /**
     * Final review of 20 December 2026: a line asked during a read (a ride read inside its transaction, locks held) is
     * never drawn there; it is drawn beside, one drawing at a time per line, and given at the next view.
     */
    private static final java.util.concurrent.Executor REDRAWING = new java.util.concurrent.ThreadPoolExecutor(1, 2, 30,
            java.util.concurrent.TimeUnit.SECONDS, new java.util.concurrent.ArrayBlockingQueue<>(64), work -> {
                Thread thread = new Thread(work, "quote-redraw");
                thread.setDaemon(true);
                return thread;
            });
    /** A line our engine could not draw again is asked again after this, never at each view. */
    static final Duration REDRAW_RETRY = Duration.ofMinutes(1);
    private volatile java.util.concurrent.Executor redrawing = REDRAWING;
    private final java.util.Set<String> redrawingNow = java.util.concurrent.ConcurrentHashMap.newKeySet();
    private final java.util.Map<String, Instant> redrawFailed = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(java.util.Map.Entry<String, Instant> eldest) { return size() > 1000; }
    });
    /** For trials: where the lines asked during a read are drawn. */
    void redrawOn(java.util.concurrent.Executor executor) { this.redrawing = Objects.requireNonNull(executor); }
    /** Trip times by quote, measured by the same call as its distance: the drivers' detours never ask for them again. */
    private final java.util.Map<UUID, Integer> tripSeconds = java.util.Collections.synchronizedMap(new java.util.LinkedHashMap<>(64, 0.75f, true) {
        @Override protected boolean removeEldestEntry(java.util.Map.Entry<UUID, Integer> eldest) { return size() > 5000; }
    });

    public PersistentQuoteService(PersistentSessionService sessions, JdbcTemplate jdbc, ProfileCrypto crypto,
            JdbcFareScheduleRepository fares, String fareVersion, RouteDistanceProvider routes, ServiceArea area, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.fares = Objects.requireNonNull(fares);
        this.routes = Objects.requireNonNull(routes);
        this.area = Objects.requireNonNull(area);
        this.clock = Objects.requireNonNull(clock);
        if (fareVersion == null || !fareVersion.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,63}")) {
            throw new IllegalArgumentException("QUOTE_FARE_VERSION_REQUIRED");
        }
        this.fareVersion = () -> fareVersion;
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock)) {
            throw new IllegalArgumentException("QUOTE_DEPENDENCIES_MISMATCH");
        }
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("QUOTE_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
    }

    /**
     * Shared: {@code passengerCount} paid seats (1 to {@link #MAX_SHARED_SEATS}). VIP: occupants (1 to {@link #MAX_VIP_GROUP}) that
     * never change the price of the whole car. The same key with the same request returns the same quote, even expired; with
     * another request it is refused. The provider is called outside the session transaction, after an
     * authenticated replay check, so a lost answer never costs a second provider call.
     */
    public QuoteView create(char[] token, String client, UUID key, Mode mode, int passengerCount,
            GeoPoint origin, GeoPoint destination) {
        if (key == null || mode == null || origin == null || destination == null || passengerCount < 1
                || passengerCount > (mode == Mode.SHARED ? MAX_SHARED_SEATS : MAX_VIP_GROUP) || origin.equals(destination)) {
            throw new QuoteException(QuoteException.Code.INVALID_REQUEST);
        }
        String payloadFields = mode.name() + "|" + passengerCount + "|" + origin.canonical() + "|" + destination.canonical();
        // Beside the queue from start to end (15 December 2026): a quote commits nobody to anything, and the search reads it
        // again in the queue before deciding.
        var session = new PersistentSessionService.AuthenticatedSession[1];
        Lookup first = sessions.withAuthenticatedRead(token, client, opened -> {
            session[0] = opened;
            return lookup(opened.accountId(), key, payloadFields);
        });
        if (first != null) return unwrap(first);
        open.accept(com.waka.controls.AppService.RIDES);
        if (mode == Mode.VIP) open.accept(com.waka.controls.AppService.VIP);
        UUID account = session[0].accountId();
        Measured measured = road(origin, destination, account);
        RouteDistanceProvider.RoadRoute road = measured.road();
        FareCalculation calculation = fare(fareVersion.get(), mode, passengerCount, road.metres());
        QuoteView[] kept = new QuoteView[1];
        sessions.writeOwn(session[0], () -> {
            try { kept[0] = keep(account.toString(), key, payloadFields, mode, passengerCount, origin, destination, road, calculation); }
            catch (org.springframework.dao.DuplicateKeyException won) { kept[0] = null; }
        });
        if (kept[0] == null) {
            // The same request, sent twice at once: the other one kept the single quote, given here too.
            Lookup again = sessions.withAuthenticatedRead(token, client, opened -> lookup(opened.accountId(), key, payloadFields));
            if (again == null) throw new QuoteException(QuoteException.Code.SERVICE_UNAVAILABLE);
            return unwrap(again);
        }
        QuoteView created = kept[0];
        if (created.route() != null) routeCache.put(created.quoteId().toString(), new KeptRoute(created.route(), measured.by(), origin, destination));
        if (road.seconds() != null) tripSeconds.put(created.quoteId(), road.seconds());
        // Outside every transaction: the line may be drawn here, before the quote is shown.
        return withRoute(created, route(created.quoteId(), true));
    }

    /** Inside {@link PersistentSessionService#writeOwn}: one quote for one key, held by {@code uq_quote_request}. */
    private QuoteView keep(String actor, UUID key, String payloadFields, Mode mode, int passengerCount, GeoPoint origin,
            GeoPoint destination, RouteDistanceProvider.RoadRoute road, FareCalculation calculation) {
        UUID id = UUID.randomUUID();
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS), expires = now.plus(VALIDITY);
        byte[] points = (origin.canonical() + ";" + destination.canonical()).getBytes(StandardCharsets.US_ASCII);
        byte[] cipher = crypto.encrypt(points, pointsAad(actor, id, crypto.keyId()));
        // Founder, 6 December 2026: the city of the departure, in clear, for the active clients city by city. Since
        // 11 December every city of Cameroon is served: the town of the list, else AUTRE (elsewhere in Cameroon).
        // Since 18 December 2026 the Nord in France too: the town of its circle (LILLE, DUNKERQUE...); since 20 December
        // 2026, while the founder keeps all of France open, FRANCE elsewhere in it.
        String city = cityOf(origin);
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,"
                + "fare_version,band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at,city_code) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                gate, id.toString(), actor, requestMac(actor, key), payloadMac(actor, payloadFields), mode.name().toLowerCase(),
                passengerCount, calculation.distanceMetres(), calculation.fareVersion(), calculation.band().id(),
                calculation.band().unitPriceXaf(), calculation.priceXaf(), crypto.keyId(), cipher, sql(now), sql(expires), city);
        return new QuoteView(id, mode.name().toLowerCase(), passengerCount, calculation.distanceMetres(),
                calculation.fareVersion(), calculation.band().id(), calculation.band().unitPriceXaf(), calculation.priceXaf(),
                calculation.currency(), now, expires, false, road.path());
    }

    /**
     * K44, « Voir, puis compte rapide » (founder, 4 December 2026): the two prices of a trip for someone without an account
     * yet. Same road, same fare schedule and same rounding as {@link #create}; nothing is stored and nothing can be ordered
     * with it: ordering asks for an account and a real quote. The caller limits how often it is asked (maps cost).
     * {@code sharedXaf} is null beyond {@link #MAX_SHARED_SEATS} people: a group of four goes in the VIP.
     */
    public record Preview(int distanceMetres, int passengerCount, Long sharedXaf, long vipXaf, String currency, String fareVersion) { }

    /** The map whose service would measure a new road now, as {@link #road} picks it; null for one that is not switched (local trials). */
    public com.waka.geo.MapProvider measuredBy() {
        return routes instanceof com.waka.geo.MapsRouter.Switched switched ? switched.pick().provider() : null;
    }

    public Preview preview(int passengerCount, GeoPoint origin, GeoPoint destination) {
        if (origin == null || destination == null || passengerCount < 1 || passengerCount > MAX_VIP_GROUP || origin.equals(destination)) {
            throw new QuoteException(QuoteException.Code.INVALID_REQUEST);
        }
        RouteDistanceProvider.RoadRoute road = road(origin, destination, null).road();
        String version = fareVersion.get();
        FareCalculation vip = fare(version, Mode.VIP, passengerCount, road.metres());
        Long shared = passengerCount > MAX_SHARED_SEATS ? null : fare(version, Mode.SHARED, passengerCount, road.metres()).priceXaf();
        return new Preview(vip.distanceMetres(), passengerCount, shared, vip.priceXaf(), vip.currency(), vip.fareVersion());
    }

    /** What a paid return costs, one way, the whole car: distance, time without traffic (null when the maps give none), the price and its parts. */
    public record ReturnPrice(int distanceMetres, Integer seconds, long priceXaf, long commissionXaf, long driverXaf, String fareVersion) {
        @Override public String toString() { return "ReturnPrice[REDACTED]"; }
    }

    /**
     * K116 (founder, 31 December 2026: « c'est l'application qui va se charger de calculer »): the VIP price, one way, of the
     * driver's return with something forgotten, with the grid in force now, and beyond its last metre at the same pace per
     * kilometre. The measure counts against the client's own limit. Outside every transaction, like every maps call.
     */
    public ReturnPrice returnPrice(UUID account, GeoPoint from, GeoPoint to) {
        if (account == null || from == null || to == null) throw new QuoteException(QuoteException.Code.INVALID_REQUEST);
        // He is already there: no road to measure, the smallest price.
        RouteDistanceProvider.RoadRoute road = neighbourhood(from).equals(neighbourhood(to))
                ? new RouteDistanceProvider.RoadRoute(BigDecimal.ZERO, null, 0) : road(from, to, account).road();
        String version = fareVersion.get();
        try {
            var fare = engine.vipAnyDistance(fares.findByVersion(version), road.metres());
            return new ReturnPrice(fare.distanceMetres(), road.seconds(), fare.priceXaf(), fare.commissionXaf(), fare.driverXaf(), version);
        } catch (PricingException error) {
            throw new QuoteException(error.code() == PricingException.Code.DISTANCE_OUT_OF_RANGE
                    ? QuoteException.Code.DISTANCE_OUT_OF_RANGE : QuoteException.Code.SERVICE_UNAVAILABLE);
        } catch (RuntimeException hidden) {
            throw new QuoteException(QuoteException.Code.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * The road between two points of the service area, measured once per half day for the same two neighbourhoods.
     * {@code account}: whose limit a new measure counts against; null for a preview, limited by its controller.
     */
    private Measured road(GeoPoint origin, GeoPoint destination, UUID account) {
        if (!area.joins(origin, destination)) throw new QuoteException(QuoteException.Code.OUTSIDE_SERVICE_AREA);
        String trip = neighbourhood(origin) + ";" + neighbourhood(destination);
        // Founder, 20 December 2026 (« Accepter l'écart »): a road measured for one map is never reused for the other.
        RouteDistanceProvider measuring = routes;
        com.waka.geo.MapProvider by = null;
        if (routes instanceof com.waka.geo.MapsRouter.Switched switched) {
            var pick = switched.pick();
            measuring = pick.roads();
            by = pick.provider();
            trip = by.wire() + ";" + trip;
        }
        KeptRoad kept = roads.get(trip);
        RouteDistanceProvider.RoadRoute road;
        if (kept != null && clock.instant().isBefore(kept.at().plus(ROAD_KEPT))) {
            road = kept.road();
        } else {
            if (account != null && !allowed(account)) throw new QuoteException(QuoteException.Code.TOO_MANY_REQUESTS);
            try { road = measuring.roadRoute(origin, destination); }
            catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException hidden) {
                throw new QuoteException(QuoteException.Code.ROUTE_UNAVAILABLE);
            }
            if (road != null && road.metres() != null) roads.put(trip, new KeptRoad(road, clock.instant()));
        }
        if (road == null || road.metres() == null) throw new QuoteException(QuoteException.Code.NO_ROUTE);
        // Founder, 21 December 2026: « la navigation d'une ville à l'autre doit rester possible tant qu'elle est sous la barre
        // des 60km ». The grid's own last metre (60 000 m for launch-v5) is the only limit, inside a city or between two towns;
        // a ride still starts and ends in one region (area.joins above).
        return new Measured(road, by);
    }

    /** The city of a departure, in clear: the Nord's circle, FRANCE elsewhere in France, else Cameroon's town (or AUTRE). */
    private String cityOf(GeoPoint origin) {
        if (area instanceof com.waka.geo.CircleServiceArea circles) return circles.city(origin);
        if (area instanceof com.waka.geo.ServedAreas served) {
            var region = served.region(origin);
            if (region == com.waka.geo.ServedAreas.Region.NORD) return com.waka.geo.ServedAreas.NORD.city(origin);
            if (region == com.waka.geo.ServedAreas.Region.FRANCE) return "FRANCE";
        }
        return com.waka.identity.admin.CameroonCities.nearest(origin.latitude().doubleValue(), origin.longitude().doubleValue());
    }

    /** A point rounded to three decimals: about 110 m at Douala and in the Nord. */
    public static String neighbourhood(GeoPoint point) {
        return point.latitude().setScale(3, java.math.RoundingMode.HALF_UP).toPlainString() + ","
                + point.longitude().setScale(3, java.math.RoundingMode.HALF_UP).toPlainString();
    }

    private boolean allowed(UUID account) {
        Instant now = clock.instant();
        synchronized (asked) {
            if (!now.isBefore(askedSwept.plus(Duration.ofHours(1)))) {
                askedSwept = now;
                asked.values().removeIf(mine -> !mine.peekLast().isAfter(now.minus(ASKED_KEPT)));
            }
            var mine = asked.computeIfAbsent(account, a -> new java.util.ArrayDeque<>());
            while (!mine.isEmpty() && !mine.peekFirst().isAfter(now.minus(ASKED_KEPT))) mine.removeFirst();
            if (mine.size() >= ROADS_PER_DAY
                    || mine.stream().filter(at -> at.isAfter(now.minus(Duration.ofMinutes(10)))).count() >= ROADS_PER_TEN_MINUTES) return false;
            mine.addLast(now);
            return true;
        }
    }

    private FareCalculation fare(String version, Mode mode, int passengerCount, BigDecimal distance) {
        try {
            FareSchedule schedule = fares.findByVersion(version);
            return mode == Mode.VIP ? engine.vip(schedule, distance, false, false)
                    : engine.shared(schedule, distance, passengerCount, false, false);
        } catch (PricingException error) {
            throw new QuoteException(switch (error.code()) {
                case DISTANCE_OUT_OF_RANGE -> QuoteException.Code.DISTANCE_OUT_OF_RANGE;
                case INVALID_DISTANCE -> QuoteException.Code.ROUTE_UNAVAILABLE;
                default -> QuoteException.Code.SERVICE_UNAVAILABLE;
            });
        } catch (RuntimeException hidden) {
            throw new QuoteException(QuoteException.Code.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * The trip shape kept for this quote, or null (none given, or forgotten since). Display only. Founder, 20 December
     * 2026: a line drawn by Google goes only to a screen that shows Google's map; any other screen gets it drawn again by
     * our engine (on this machine: never an outside call), once per quote, or none.
     */
    public String route(UUID quoteId) { return route(quoteId, false); }

    /** {@code wait}: drawn here when needed (only outside a transaction); otherwise drawn beside, for the next view. */
    private String route(UUID quoteId, boolean wait) {
        if (quoteId == null) return null;
        KeptRoute kept = routeCache.get(quoteId.toString());
        if (kept == null) return null;
        com.waka.geo.MapProvider screen = com.waka.geo.MapScreen.current();
        if (kept.by() != com.waka.geo.MapProvider.GOOGLE || screen == com.waka.geo.MapProvider.GOOGLE) return kept.path();
        var drawer = drawing;
        if (drawer == null) return null;
        String key = quoteId + ";" + screen.wire();
        String known = redrawn.get(key);
        if (known != null) return known.isEmpty() ? null : known;
        Instant failed = redrawFailed.get(key);
        if (failed != null && clock.instant().isBefore(failed.plus(REDRAW_RETRY))) return null;
        if (wait) return redraw(key, drawer, screen, kept);
        if (redrawingNow.add(key)) {
            try {
                redrawing.execute(() -> {
                    try { redraw(key, drawer, screen, kept); } finally { redrawingNow.remove(key); }
                });
            } catch (java.util.concurrent.RejectedExecutionException busy) {
                redrawingNow.remove(key); // asked again at the next view
            }
        }
        return null;
    }

    private String redraw(String key, java.util.function.Function<com.waka.geo.MapProvider, com.waka.geo.RoutePathProvider> drawer,
            com.waka.geo.MapProvider screen, KeptRoute kept) {
        String path;
        try {
            com.waka.geo.RoutePathProvider ours = drawer.apply(screen);
            path = ours == null ? null : ours.encodedPath(java.util.List.of(kept.origin(), kept.destination()));
        } catch (RouteDistanceProvider.RouteUnavailableException | RuntimeException unavailable) {
            redrawFailed.put(key, clock.instant());
            return null;
        }
        redrawFailed.remove(key);
        redrawn.put(key, path == null ? "" : path);
        return path;
    }

    private static QuoteView withRoute(QuoteView view, String route) {
        return new QuoteView(view.quoteId(), view.mode(), view.passengerCount(), view.distanceMetres(), view.fareVersion(),
                view.bandCode(), view.placePriceXaf(), view.totalXaf(), view.currency(), view.createdAt(), view.expiresAt(),
                view.idempotentReplay(), route);
    }

    /** The trip's time by road without traffic kept for this quote, or null (none given, or forgotten since). */
    public Integer tripSeconds(UUID quoteId) { return quoteId == null ? null : tripSeconds.get(quoteId); }

    /** {@code null} when the key is new for this account. */
    private Lookup lookup(UUID account, UUID key, String payloadFields) {
        String actor = account.toString();
        var rows = jdbc.query("SELECT * FROM quote WHERE gate_hash=? AND request_mac=?" + PersistentSessionService.rowLock(), (rs, n) -> new Object[] {
                rs.getString("payload_mac"), new QuoteView(UUID.fromString(rs.getString("id")), rs.getString("mode"),
                        rs.getInt("passenger_count"), rs.getInt("distance_metres"), rs.getString("fare_version"),
                        rs.getString("band_code"), rs.getLong("place_price_xaf"), rs.getLong("total_xaf"), "XAF",
                        instant(rs.getObject("created_at", LocalDateTime.class)),
                        instant(rs.getObject("expires_at", LocalDateTime.class)), true, route(UUID.fromString(rs.getString("id")))) },
                gate, requestMac(actor, key));
        if (rows.isEmpty()) return null;
        if (!MessageDigest.isEqual(((String) rows.getFirst()[0]).getBytes(StandardCharsets.US_ASCII),
                payloadMac(actor, payloadFields).getBytes(StandardCharsets.US_ASCII))) {
            return new Lookup(null, QuoteException.Code.IDEMPOTENCY_KEY_REUSED);
        }
        return new Lookup((QuoteView) rows.getFirst()[1], null);
    }

    private String requestMac(String actor, UUID key) { return crypto.requestMac(actor, "quote-create-v1", key.toString()); }
    // The payload mac reuses the profile primitive's domain-separated encoding with a quote-specific field.
    private String payloadMac(String actor, String fields) { return crypto.requestMac(actor, "quote-payload-v1", fields); }
    /** What a city ride needs from its quote, read inside the caller's transaction (R13). */
    public record QuoteForRide(UUID quoteId, String mode, int passengerCount, int distanceMetres, long totalXaf, String fareVersion,
            Instant expiresAt, GeoPoint origin, GeoPoint destination) {
        @Override public String toString() { return "QuoteForRide[REDACTED]"; }
    }

    /** The client's own quote with its decrypted points, or null when unknown or another account's. */
    public QuoteForRide forRideLocked(UUID client, UUID quoteId) {
        var rows = jdbc.query("SELECT * FROM quote WHERE gate_hash=? AND id=? AND account_id=?" + PersistentSessionService.rowLock(),
                (rs, n) -> forRide(rs), gate, quoteId.toString(), client.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /**
     * The quotes of several searches, read together: quote to its client. One that is not his, or that a former key
     * wrote, is left out.
     */
    public java.util.Map<UUID, QuoteForRide> forSearches(java.util.Map<UUID, UUID> clients) {
        java.util.Map<UUID, QuoteForRide> found = new java.util.HashMap<>();
        if (clients.isEmpty()) return found;
        java.util.List<Object> args = new java.util.ArrayList<>(java.util.List.of(gate));
        for (UUID quote : clients.keySet()) args.add(quote.toString());
        jdbc.query("SELECT * FROM quote WHERE gate_hash=? AND id IN (" + String.join(",", java.util.Collections.nCopies(clients.size(), "?")) + ")", rs -> {
            UUID quote = UUID.fromString(rs.getString("id"));
            if (clients.get(quote).toString().equals(rs.getString("account_id")) && crypto.keyId().equals(rs.getString("key_id"))) {
                found.put(quote, forRide(rs));
            }
        }, args.toArray());
        return found;
    }
    private QuoteForRide forRide(java.sql.ResultSet rs) throws java.sql.SQLException {
        if (!crypto.keyId().equals(rs.getString("key_id"))) throw new QuoteException(QuoteException.Code.SERVICE_UNAVAILABLE);
        UUID quoteId = UUID.fromString(rs.getString("id"));
        String[] points = new String(crypto.decrypt(rs.getBytes("points_cipher"),
                pointsAad(rs.getString("account_id"), quoteId, rs.getString("key_id"))), StandardCharsets.US_ASCII).split(";");
        return new QuoteForRide(quoteId, rs.getString("mode"), rs.getInt("passenger_count"), rs.getInt("distance_metres"),
                rs.getLong("total_xaf"), rs.getString("fare_version"), instant(rs.getObject("expires_at", LocalDateTime.class)),
                point(points[0]), point(points[1]));
    }
    /**
     * Founder, 13 December 2026 (« Chauffeurs près de toi »): the cell of about 1.1 km (0.01 degree) of the client's last
     * departure since {@code since}: his last ride with a boarding, else his last search. Null when there is none or its
     * key was rotated. Only the cell leaves this method, never the point.
     */
    public int[] lastDepartureCell(UUID client, Instant since) {
        java.util.List<String> quotes = jdbc.queryForList("SELECT s.quote_id FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash "
                + "AND s.id=r.search_id WHERE r.gate_hash=? AND r.client_account_id=? AND r.created_at>? AND r.boarded_at IS NOT NULL "
                + "ORDER BY r.created_at DESC LIMIT 1", String.class, gate, client.toString(), sql(since));
        if (quotes.isEmpty()) {
            quotes = jdbc.queryForList("SELECT quote_id FROM ride_search WHERE gate_hash=? AND client_account_id=? AND created_at>? "
                    + "ORDER BY created_at DESC LIMIT 1", String.class, gate, client.toString(), sql(since));
        }
        if (quotes.isEmpty()) return null;
        String quote = quotes.getFirst();
        var rows = jdbc.query("SELECT key_id,points_cipher FROM quote WHERE gate_hash=? AND id=? AND account_id=?", (rs, n) -> {
            if (!crypto.keyId().equals(rs.getString(1))) return null;
            String origin = new String(crypto.decrypt(rs.getBytes(2), pointsAad(client.toString(), UUID.fromString(quote),
                    rs.getString(1))), StandardCharsets.US_ASCII).split(";")[0];
            GeoPoint point = point(origin);
            return new int[] { point.latitude().movePointRight(2).setScale(0, java.math.RoundingMode.FLOOR).intValueExact(),
                    point.longitude().movePointRight(2).setScale(0, java.math.RoundingMode.FLOOR).intValueExact() };
        }, gate, quote, client.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private static GeoPoint point(String canonical) {
        String[] parts = canonical.split(",");
        return new GeoPoint(new BigDecimal(parts[0]), new BigDecimal(parts[1]));
    }

    private byte[] pointsAad(String actor, UUID id, String keyId) {
        return ProfileCrypto.aad("waka-quote-points-v1", gate, actor, id.toString(), keyId);
    }
    private static QuoteView unwrap(Lookup lookup) {
        if (lookup.refusal != null) throw new QuoteException(lookup.refusal);
        return lookup.view;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "PersistentQuoteService[REDACTED]"; }
}
