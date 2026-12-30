package com.waka.mobility.voyage;

import com.waka.drivers.DriverAccessService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.text.Normalizer;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * R11 intercity listings: an approved driver with effective access (no subscription needed) publishes a
 * voyage with 2 to 6 stops and a seat price for every pair of stops; authenticated clients browse the
 * upcoming ones without seeing who the driver is; the driver may cancel. Reservations and payments are
 * not part of this service yet. Not assembled by default.
 */
public final class PersistentVoyageService {
    /** Technical bounds, adjustable: published 1 h to 60 days ahead, at most 48 h from first to last stop. */
    public static final Duration MIN_NOTICE = Duration.ofHours(1), MAX_ADVANCE = Duration.ofDays(60), MAX_LENGTH = Duration.ofHours(48);
    public record Stop(String place, Instant plannedAt) { }
    /** {@code driverFirstName}, {@code vehicle}: who drives and with what (make and model), nothing more; each may be null. */
    public record VoyageView(UUID voyageId, String category, int seats, String state, List<Stop> stops,
            Map<String, Integer> prices, Map<String, Integer> availableSeats, Instant createdAt, boolean idempotentReplay,
            String driverFirstName, String vehicle,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) List<StopTimes> times) {
        public VoyageView(UUID voyageId, String category, int seats, String state, List<Stop> stops, Map<String, Integer> prices,
                Map<String, Integer> availableSeats, Instant createdAt, boolean idempotentReplay, String driverFirstName, String vehicle) {
            this(voyageId, category, seats, state, stops, prices, availableSeats, createdAt, idempotentReplay, driverFirstName, vehicle, null);
        }
        public VoyageView(UUID voyageId, String category, int seats, String state, List<Stop> stops, Map<String, Integer> prices,
                Map<String, Integer> availableSeats, Instant createdAt, boolean idempotentReplay) {
            this(voyageId, category, seats, state, stops, prices, availableSeats, createdAt, idempotentReplay, null, null, null);
        }
        /** The same voyage for an app from before 22 December 2026, which knows nothing of the times (it refuses a field more). */
        public VoyageView withoutTimes() {
            return times == null ? this : new VoyageView(voyageId, category, seats, state, stops, prices, availableSeats, createdAt,
                    idempotentReplay, driverFirstName, vehicle, null);
        }
    }
    /**
     * Founder, 22 December 2026: when the car reaches each stop and how long it waits there; it leaves at the stop's
     * {@code plannedAt}. A voyage published before has no calculated arrival: its typed time, without any wait.
     */
    public record StopTimes(Instant arrivesAt, int waitMinutes) { }
    /**
     * A seat reservation on one section. {@code state} is awaiting_payment, expired (payment window over),
     * confirmed, boarded, cancelled_by_client or cancelled_by_driver; the settlement amounts are set on a
     * cancellation of a paid reservation and on boarding.
     */
    public record ReservationView(UUID reservationId, UUID voyageId, int fromIndex, int toIndex, int seats, int seatPriceXaf,
            int totalXaf, String state, Instant holdExpiresAt, Instant boardingAt, Integer refundXaf, Integer driverXaf,
            Integer wakaXaf, Integer feePercent, String boardingCode, boolean idempotentReplay,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) String fromPlace,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) String toPlace,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Arrival arrival) {
        public ReservationView(UUID reservationId, UUID voyageId, int fromIndex, int toIndex, int seats, int seatPriceXaf, int totalXaf,
                String state, Instant holdExpiresAt, Instant boardingAt, Integer refundXaf, Integer driverXaf, Integer wakaXaf,
                Integer feePercent, String boardingCode, boolean idempotentReplay) {
            this(reservationId, voyageId, fromIndex, toIndex, seats, seatPriceXaf, totalXaf, state, holdExpiresAt, boardingAt, refundXaf,
                    driverXaf, wakaXaf, feePercent, boardingCode, idempotentReplay, null, null, null);
        }
        /** The same seat for an app from before the payment at arrival, which refuses a field more. */
        public ReservationView withoutArrival() {
            return arrival == null ? this : new ReservationView(reservationId, voyageId, fromIndex, toIndex, seats, seatPriceXaf, totalXaf,
                    state, holdExpiresAt, boardingAt, refundXaf, driverXaf, wakaXaf, feePercent, boardingCode, idempotentReplay, fromPlace, toPlace, null);
        }
        /** The same reservation with the two places of its section (K84), only for an app that asks for them. */
        ReservationView between(String from, String to) {
            return new ReservationView(reservationId, voyageId, fromIndex, toIndex, seats, seatPriceXaf, totalXaf, state, holdExpiresAt,
                    boardingAt, refundXaf, driverXaf, wakaXaf, feePercent, boardingCode, idempotentReplay, from, to, arrival);
        }
        @Override public String toString() { return "ReservationView[REDACTED]"; }
    }
    /**
     * Founder, 22 December 2026: where the money of a seat on board is. {@code state}: riding (nobody said the car has
     * arrived), asked (its driver did, or its time has come: « Es-tu bien arrivé ? ») or paid. {@code dueAt}: when the driver
     * is paid if the passenger says nothing, null before his driver spoke. {@code confirmable}: whether the passenger may
     * already say yes. For the driver, {@code advanceXaf} is what he received at boarding, null for the passenger. A report of the passenger
     * is never told here: the driver only sees that the money still waits.
     */
    public record Arrival(String state, Instant declaredAt, Instant dueAt,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Boolean confirmable,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Integer advanceXaf) { }
    /** What the driver sees of a passenger: the section and seats, never who it is nor the code. */
    public record PassengerView(UUID reservationId, int fromIndex, int toIndex, int seats, String state, Instant boardingAt,
            Integer driverXaf,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Arrival arrival) {
        public PassengerView(UUID reservationId, int fromIndex, int toIndex, int seats, String state, Instant boardingAt, Integer driverXaf) {
            this(reservationId, fromIndex, toIndex, seats, state, boardingAt, driverXaf, null);
        }
        public PassengerView withoutArrival() {
            return arrival == null ? this : new PassengerView(reservationId, fromIndex, toIndex, seats, state, boardingAt, driverXaf);
        }
        private static PassengerView from(Reservation r) {
            Integer left = r.shareLeft();
            return new PassengerView(UUID.fromString(r.id), r.from, r.to, r.seats, r.state, r.boardingAt, left,
                    "boarded".equals(r.state) ? new Arrival(r.waits() ? r.declaredAt == null ? "riding" : "asked" : "paid", r.declaredAt,
                            r.dueAt, null, r.advance == null || left != null && r.advance > left ? left : r.advance) : null);
        }
    }
    /** Wrong codes accepted per voyage before boarding is locked (guessing protection). */
    public static final int MAX_BOARDING_FAILURES = 10;
    /** R10 payment window, reused for voyages until a payment provider exists. */
    public static final Duration PAYMENT_WINDOW = Duration.ofMinutes(3);
    private record Out<T>(T value, VoyageException.Code refusal, long retryAfterSeconds) {
        private Out(T value, VoyageException.Code refusal) { this(value, refusal, 0); }
    }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final ProfileCrypto crypto;
    private final String gate;
    /**
     * Founder, 13 December 2026: the voyages of a driver whose approval was withdrawn leave the search and take no new
     * booking; those already booked stay for the assistance. A driver still approved has an approved file, open or still
     * serving during a change of situation. Founder, 19 December 2026: and an account that is not suspended.
     */
    private static final String DRIVER_STILL_APPROVED = "EXISTS (SELECT 1 FROM driver_application a WHERE a.gate_hash=v.gate_hash "
            + "AND a.account_id=v.driver_account_id AND a.state='approved' AND (a.open_marker=1 OR a.serving_marker=1)) "
            + "AND EXISTS (SELECT 1 FROM identity_account i WHERE i.gate_hash=v.gate_hash AND i.id=v.driver_account_id AND i.status='ACTIVE')";
    private final SecureRandom random = new SecureRandom();
    /** For {@link #settleUnsettled}, which nobody's session opens. */
    private final TransactionTemplate settlements;

    /** Far above what fingers ask, so one account cannot keep the server busy. */
    private final com.waka.identity.session.RateWindows searches;

    /** The driver's name for the trip cards; null when not assembled. */
    private final com.waka.identity.profile.PersistentProfileService profiles;

    public PersistentVoyageService(PersistentSessionService sessions, JdbcTemplate jdbc,
            PersistentDriverApplicationService applications, ProfileCrypto crypto, Clock clock) {
        this(sessions, jdbc, applications, null, crypto, clock);
    }

    public PersistentVoyageService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            com.waka.identity.profile.PersistentProfileService profiles, ProfileCrypto crypto, Clock clock) {
        this.profiles = profiles;
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(Objects.requireNonNull(clock))) {
            throw new IllegalArgumentException("VOYAGE_DEPENDENCIES_MISMATCH");
        }
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("VOYAGE_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
        searches = new com.waka.identity.session.RateWindows(clock::millis, new com.waka.identity.session.RateWindows.Window(60, Duration.ofMinutes(1)),
                new com.waka.identity.session.RateWindows.Window(3_000, Duration.ofDays(1)));
        settlements = new TransactionTemplate(new DataSourceTransactionManager(jdbc.getDataSource()));
        settlements.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
    }

    /** Tells the clients whose intercity request a new voyage answers; null when not assembled. */
    private volatile com.waka.notifications.DriverAlerts alerts;
    public void useAlerts(com.waka.notifications.DriverAlerts alerts) { this.alerts = alerts; }

    /** Founder, 22 December 2026: the times calculated from the places; null when not assembled. */
    private volatile VoyageSchedule schedule;
    public void useSchedule(VoyageSchedule schedule) { this.schedule = schedule; }

    /** The breaks a driver may announce: short ones and meals. */
    public static final int MAX_SHORT_BREAKS = 6, MAX_MEAL_BREAKS = 3;

    /** Founder, 21 December 2026: no new voyage and no new booking while he keeps them on hold; those made go on. */
    private volatile java.util.function.Consumer<com.waka.controls.AppService> open = service -> { };
    public void askingFirst(java.util.function.Consumer<com.waka.controls.AppService> open) { this.open = Objects.requireNonNull(open); }

    /** A voyage without announced break. */
    public VoyageView publish(char[] token, String client, UUID key, List<Stop> stopsInput, int seats, Map<String, Integer> prices) {
        return publish(token, client, key, stopsInput, seats, prices, 0, 0);
    }

    /**
     * Same key and same listing: the same voyage; same key with another listing: refused. The breaks (founder, 15 December
     * 2026) are told to the clients with the road time.
     */
    public VoyageView publish(char[] token, String client, UUID key, List<Stop> stopsInput, int seats, Map<String, Integer> prices,
            int shortBreaks, int mealBreaks) {
        if (shortBreaks < 0 || shortBreaks > MAX_SHORT_BREAKS || mealBreaks < 0 || mealBreaks > MAX_MEAL_BREAKS) throw invalid();
        if (key == null || stopsInput == null || seats < 1 || seats > VoyageRules.MAX_VEHICLE_SEATS) throw invalid();
        List<Stop> stops = new ArrayList<>();
        for (Stop stop : stopsInput) {
            if (stop == null || stop.plannedAt == null) throw invalid();
            stops.add(new Stop(place(stop.place), stop.plannedAt.truncatedTo(ChronoUnit.SECONDS)));
        }
        if (stops.size() < VoyageRules.MIN_STOPS || stops.size() > VoyageRules.MAX_STOPS || !VoyageRules.validPrices(stops.size(), prices)) {
            throw invalid();
        }
        String canonical = stops.stream().map(s -> s.place + "@" + s.plannedAt.getEpochSecond()).collect(Collectors.joining("|"))
                + "#" + seats + "#" + VoyageRules.pairs(stops.size()).stream().map(p -> p + "=" + prices.get(p)).collect(Collectors.joining(","))
                + (shortBreaks + mealBreaks == 0 ? "" : "#" + shortBreaks + "+" + mealBreaks);
        return publish(token, client, key, stops, null, canonical, seats, prices, shortBreaks, mealBreaks);
    }

    /**
     * Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »): the driver gives the
     * departure, the places chosen in the list and the length of each stopover; the server calculates every other time (with
     * our own engine, outside any transaction) and keeps them. Same key and same choices: the same voyage, even if the road
     * read since has changed; same key with other choices: refused.
     */
    public VoyageView publishPlanned(char[] token, String client, UUID key, Instant departure, List<VoyageSchedule.StopInput> input,
            int seats, Map<String, Integer> prices, int shortBreaks, int mealBreaks) {
        VoyageSchedule calculation = schedule;
        if (calculation == null) throw new VoyageException(VoyageException.Code.SERVICE_UNAVAILABLE);
        if (key == null || departure == null || input == null || seats < 1 || seats > VoyageRules.MAX_VEHICLE_SEATS
                || input.size() < VoyageRules.MIN_STOPS || input.size() > VoyageRules.MAX_STOPS || !VoyageRules.validPrices(input.size(), prices)) {
            throw invalid();
        }
        String account = sessions.withAuthenticatedRead(token, client, session -> session.accountId().toString());
        List<VoyageSchedule.PlannedStop> planned = calculation.plan(account, departure, input, shortBreaks, mealBreaks).stops();
        List<Stop> stops = planned.stream().map(p -> new Stop(p.text(), p.leavesAt())).toList();
        String canonical = "planned-v1@" + planned.getFirst().leavesAt().getEpochSecond() + "|"
                + planned.stream().map(p -> p.place().id() + "~" + p.text() + "~" + p.waitMinutes()).collect(Collectors.joining("|"))
                + "#" + seats + "#" + VoyageRules.pairs(stops.size()).stream().map(p -> p + "=" + prices.get(p)).collect(Collectors.joining(","))
                + "#" + shortBreaks + "+" + mealBreaks;
        return publish(token, client, key, stops, planned, canonical, seats, prices, shortBreaks, mealBreaks);
    }

    /** {@code planned}: the calculated stops (same order as {@code stops}), null for a voyage whose times were typed. */
    private VoyageView publish(char[] token, String client, UUID key, List<Stop> stops, List<VoyageSchedule.PlannedStop> planned,
            String canonical, int seats, Map<String, Integer> prices, int shortBreaks, int mealBreaks) {
        for (int i = 1; i < stops.size(); i++) {
            if (!stops.get(i).plannedAt.isAfter(stops.get(i - 1).plannedAt)) throw invalid();
        }
        if (Duration.between(stops.getFirst().plannedAt, stops.getLast().plannedAt).compareTo(MAX_LENGTH) > 0) throw invalid();
        VoyageView published = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "voyage-publish-v1", key.toString());
            String payload = crypto.requestMac(actor, "voyage-payload-v1", canonical);
            var previous = jdbc.query("SELECT id,payload_mac FROM voyage WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!MessageDigest.isEqual(previous.getFirst()[1].getBytes(StandardCharsets.US_ASCII), payload.getBytes(StandardCharsets.US_ASCII))) {
                    return new Out<VoyageView>(null, VoyageException.Code.IDEMPOTENCY_KEY_REUSED);
                }
                return new Out<>(view(UUID.fromString(previous.getFirst()[0]), true, session.serverTime()), null);
            }
            open.accept(com.waka.controls.AppService.VOYAGES);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            Instant departure = stops.getFirst().plannedAt;
            if (departure.isBefore(now.plus(MIN_NOTICE)) || departure.isAfter(now.plus(MAX_ADVANCE))) {
                return new Out<VoyageView>(null, VoyageException.Code.INVALID_REQUEST);
            }
            var basis = applications.accessBasisLocked(session.accountId(), now);
            var access = DriverAccessService.evaluate(basis, now);
            // R11: voyages need no subscription, so an ended trial does not block them (documents still do).
            if (!Set.of("active", "provisional", "subscription_required").contains(access.access())) return new Out<VoyageView>(null, VoyageException.Code.DRIVER_NOT_ALLOWED);
            // Founder, 11 December 2026: the seats an examiner set for this very car (up to 30), otherwise those of the file.
            UUID driverId = session.accountId();
            var car = applications.vehicleLocked(driverId, now);
            Integer allowed = com.waka.drivers.VoyageSeatsService.voyageSeats(jdbc, gate, driverId,
                    applications.vehicleKeyOf(driverId, car), car, basis.offeredSeats());
            if (allowed == null || seats > allowed) return new Out<VoyageView>(null, VoyageException.Code.TOO_MANY_SEATS);
            UUID id = UUID.randomUUID();
            jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at,short_breaks,meal_breaks) VALUES (?,?,?,?,?,?,'published',?,?,?,?,?,?)",
                    gate, id.toString(), actor, basis.applicationId().toString(), basis.category(), seats, sql(departure), request, payload, sql(now),
                    shortBreaks, mealBreaks);
            com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.VOYAGE, id.toString());
            for (int i = 0; i < stops.size(); i++) {
                if (planned == null) {
                    jdbc.update("INSERT INTO voyage_stop (gate_hash,voyage_id,stop_index,place,planned_at) VALUES (?,?,?,?,?)",
                            gate, id.toString(), i, stops.get(i).place, sql(stops.get(i).plannedAt));
                    continue;
                }
                var stop = planned.get(i);
                jdbc.update("INSERT INTO voyage_stop (gate_hash,voyage_id,stop_index,place,planned_at,place_id,latitude,longitude,arrives_at,"
                        + "wait_minutes) VALUES (?,?,?,?,?,?,?,?,?,?)", gate, id.toString(), i, stops.get(i).place, sql(stops.get(i).plannedAt),
                        stop.place().id(), degrees(stop.place().latitude()), degrees(stop.place().longitude()), sql(stop.arrivesAt()),
                        stop.waitMinutes());
            }
            for (String pair : VoyageRules.pairs(stops.size())) {
                String[] ends = pair.split("-");
                jdbc.update("INSERT INTO voyage_price (gate_hash,voyage_id,from_index,to_index,seat_price_xaf) VALUES (?,?,?,?,?)",
                        gate, id.toString(), Integer.parseInt(ends[0]), Integer.parseInt(ends[1]), prices.get(pair));
            }
            return new Out<>(view(id, false, now), null);
        }));
        // Founder, 4 December 2026: the clients whose request this voyage answers are told (outside the transaction).
        var alerting = alerts;
        if (alerting != null && !published.idempotentReplay()) {
            try { alerting.voyagePublished(published.voyageId(), published.createdAt()); }
            catch (RuntimeException ignored) { /* the voyage is published; only the alerts are lost */ }
        }
        return published;
    }

    /** Upcoming published voyages, earliest first; the driver's identity is never shown. */
    public List<VoyageView> upcoming(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> new Out<>(
                jdbc.query("SELECT v.id FROM voyage v WHERE v.gate_hash=? AND v.state='published' AND v.departure_at>? AND " + DRIVER_STILL_APPROVED
                        + " ORDER BY v.departure_at,v.id LIMIT 50",
                        (rs, n) -> UUID.fromString(rs.getString(1)), gate, sql(session.serverTime()))
                        .stream().map(id -> view(id, false, session.serverTime())).toList(), null)));
    }

    /** A voyage that goes the way searched: from its stop {@code fromIndex} to its stop {@code toIndex}. */
    public record Found(int fromIndex, int toIndex, VoyageView voyage) { }
    /** One page of a search; {@code next} asks for the following one, null at the end. */
    public record SearchPage(List<Found> voyages, String next) { }
    /** A page, the voyages read from the database at once, and those one request may read before it asks for the next page. */
    static final int PAGE = 20, READ = 200, SCANNED = 2_000;

    /**
     * Audit of 21 December 2026: {@link #upcoming} stops at the 50 first departures, so a published voyage could stay unknown to
     * everybody. The same voyages, earliest first, filtered here by the places (a part of a stop's name, or the same town;
     * null: any) and by the day of the boarding in Cameroon (null: any), page after page.
     */
    public SearchPage search(char[] token, String client, String fromText, String toText, java.time.LocalDate day, String cursor) {
        String from = fromText == null ? null : place(fromText), to = toText == null ? null : place(toText);
        VoyageSearch.Cursor after = cursor == null ? null : VoyageSearch.Cursor.read(cursor);
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            long wait = searches.acquire(session.accountId().toString());
            if (wait > 0) return new Out<SearchPage>(null, VoyageException.Code.RATE_LIMITED, wait);
            Instant now = session.serverTime();
            Instant dayStart = day == null ? null : day.atStartOfDay(CAMEROON).toInstant(), dayEnd = day == null ? null : dayStart.plus(Duration.ofDays(1));
            // No voyage is published so far ahead, and none that has left is listed.
            if (day != null && (!dayEnd.isAfter(now) || dayStart.isAfter(now.plus(MAX_ADVANCE).plus(MAX_LENGTH)))) {
                return new Out<>(new SearchPage(List.of(), null), null);
            }
            record Match(UUID voyage, int from, int to, VoyageSearch.Cursor at) { }
            List<Match> matches = new ArrayList<>();
            VoyageSearch.Cursor last = after;
            int scanned = 0;
            boolean more = true;
            while (more && matches.size() <= PAGE && scanned < SCANNED) {
                List<Listed> read = listed(now, dayStart, dayEnd, last);
                for (Listed voyage : read) {
                    last = new VoyageSearch.Cursor(voyage.departureAt(), voyage.id());
                    scanned++;
                    int[] section = VoyageSearch.section(voyage.stops().stream().map(Stop::place).toList(), from, to);
                    if (section == null) continue;
                    Instant boarding = voyage.stops().get(section[0]).plannedAt();
                    if (day != null && (boarding.isBefore(dayStart) || !boarding.isBefore(dayEnd))) continue;
                    matches.add(new Match(voyage.id(), section[0], section[1], last));
                    if (matches.size() > PAGE) break;
                }
                more = read.size() == READ;
            }
            String next = matches.size() > PAGE ? matches.get(PAGE - 1).at().text() : more ? last.text() : null;
            return new Out<>(new SearchPage(matches.stream().limit(PAGE).map(m -> new Found(m.from(), m.to(), view(m.voyage(), false, now))).toList(),
                    next), null);
        }));
    }
    private static final java.time.ZoneId CAMEROON = java.time.ZoneId.of("Africa/Douala");

    private record Listed(UUID id, Instant departureAt, List<Stop> stops) { }
    /** The next {@link #READ} upcoming voyages after {@code after}, with their stops; those that may board on the day asked. */
    private List<Listed> listed(Instant now, Instant dayStart, Instant dayEnd, VoyageSearch.Cursor after) {
        List<Object> values = new ArrayList<>(List.of(gate, sql(now)));
        String where = "";
        if (dayStart != null) {
            where += " AND v.departure_at>=? AND v.departure_at<?";
            values.addAll(List.of(sql(dayStart.minus(MAX_LENGTH)), sql(dayEnd)));
        }
        if (after != null) {
            where += " AND (v.departure_at>? OR v.departure_at=? AND v.id>?)";
            values.addAll(List.of(sql(after.departureAt()), sql(after.departureAt()), after.voyage().toString()));
        }
        values.add(READ);
        Map<UUID, Listed> read = new LinkedHashMap<>();
        jdbc.query("SELECT p.id,p.departure_at,s.place,s.planned_at FROM (SELECT v.gate_hash,v.id,v.departure_at FROM voyage v WHERE v.gate_hash=? "
                + "AND v.state='published' AND v.departure_at>?" + where + " AND " + DRIVER_STILL_APPROVED + " ORDER BY v.departure_at,v.id LIMIT ?) p "
                + "JOIN voyage_stop s ON s.gate_hash=p.gate_hash AND s.voyage_id=p.id ORDER BY p.departure_at,p.id,s.stop_index", rs -> {
                    UUID id = UUID.fromString(rs.getString(1));
                    Instant departure = instant(rs.getObject(2, LocalDateTime.class));
                    read.computeIfAbsent(id, voyage -> new Listed(voyage, departure, new ArrayList<>())).stops()
                            .add(new Stop(rs.getString(3), instant(rs.getObject(4, LocalDateTime.class))));
                }, values.toArray());
        return List.copyOf(read.values());
    }

    /** What the passenger of a paid seat needs to find his car: the car, its driver's first name, where and when. */
    public record CarView(com.waka.mobility.ride.PersistentRideService.DriverCard driver, String meetingPlace, Instant meetingAt) {
        @Override public String toString() { return "CarView[REDACTED]"; }
    }
    /**
     * Audit of 21 December 2026: his own paid seat only, until a day after his planned arrival. Unpaid, cancelled, absent or
     * somebody else's, it is answered as if it did not exist: the plate of a car is told to nobody else.
     */
    public CarView car(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = session.serverTime();
            record Seat(UUID driver, UUID application, boolean taxi, String place, Instant at) { }
            var seats = jdbc.query("SELECT v.driver_account_id,v.application_id,v.category,f.place,f.planned_at FROM voyage_reservation r "
                    + "JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                    + "JOIN voyage_stop f ON f.gate_hash=r.gate_hash AND f.voyage_id=r.voyage_id AND f.stop_index=r.from_index "
                    + "JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                    + "WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? AND r.state IN ('confirmed','boarded') AND v.state='published' "
                    + "AND t.planned_at>?", (rs, n) -> new Seat(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)),
                            "taxi".equals(rs.getString(3)), rs.getString(4), instant(rs.getObject(5, LocalDateTime.class))),
                    gate, reservationId.toString(), session.accountId().toString(), sql(now.minus(UNSETTLED)));
            if (seats.isEmpty()) return new Out<CarView>(null, VoyageException.Code.NOT_FOUND);
            Seat seat = seats.getFirst();
            // The car of the voyage's own file, as on its card in the list.
            var car = applications.vehicleOfLocked(seat.driver(), seat.application(), now);
            String name = profiles == null ? null : profiles.displayNameLocked(seat.driver());
            Integer condition = car == null ? null : com.waka.drivers.VehicleConditionService.validatedLevel(jdbc, gate, seat.driver(),
                    applications.vehicleKeyOf(seat.driver(), car));
            return new Out<>(new CarView(com.waka.mobility.ride.PersistentRideService.DriverCard.of(
                    name == null || name.isBlank() ? null : name.trim().split("\\s+")[0], car, condition, seat.taxi()), seat.place(), seat.at()), null);
        }));
    }

    /** A section of an upcoming voyage between two towns of Ouimoon's list, with its real seat price and free seats. */
    public record OpenSection(UUID voyageId, UUID driver, String fromCity, String toCity, Instant departureAt, int seatPriceXaf,
            int freeSeats) {
        @Override public String toString() { return "OpenSection[REDACTED]"; }
    }
    /**
     * Founder, 13 December 2026 (« des voyages avec des places libres sur un trajet que la personne a déjà cherché »): the
     * sections with free seats of the published voyages of drivers still approved, leaving between {@code from} and
     * {@code to}, whose two stops name a town of Ouimoon's list. Only town codes leave this method, never the place a
     * driver typed: a stranger's text never reaches a lock screen (security review of 5 December 2026).
     */
    public List<OpenSection> openSections(Instant now, Instant from, Instant to) {
        List<OpenSection> out = new ArrayList<>();
        record Head(UUID id, UUID driver, int seats) { }
        List<Head> voyages = jdbc.query("SELECT v.id,v.driver_account_id,v.seats FROM voyage v WHERE v.gate_hash=? AND v.state='published' "
                + "AND v.departure_at<? AND EXISTS (SELECT 1 FROM voyage_stop s WHERE s.gate_hash=v.gate_hash AND s.voyage_id=v.id "
                + "AND s.planned_at BETWEEN ? AND ?) AND " + DRIVER_STILL_APPROVED + " ORDER BY v.departure_at,v.id LIMIT 200",
                (rs, n) -> new Head(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)), rs.getInt(3)),
                gate, sql(to), sql(from), sql(to));
        for (Head voyage : voyages) {
            record Point(String city, Instant at) { }
            List<Point> stops = jdbc.query("SELECT place,planned_at FROM voyage_stop WHERE gate_hash=? AND voyage_id=? ORDER BY stop_index",
                    (rs, n) -> new Point(com.waka.identity.admin.CameroonCities.city(com.waka.identity.admin.CameroonCities.code(rs.getString(1))) == null
                            ? null : com.waka.identity.admin.CameroonCities.code(rs.getString(1)), instant(rs.getObject(2, LocalDateTime.class))),
                    gate, voyage.id.toString());
            int[] used = legUse(voyage.id, now);
            jdbc.query("SELECT from_index,to_index,seat_price_xaf FROM voyage_price WHERE gate_hash=? AND voyage_id=? ORDER BY from_index,to_index", rs -> {
                int a = rs.getInt(1), b = rs.getInt(2);
                if (a < 0 || b >= stops.size() || a >= b) return;
                Point start = stops.get(a), end = stops.get(b);
                if (start.city == null || end.city == null || start.city.equals(end.city)
                        || start.at.isBefore(from) || start.at.isAfter(to)) return;
                int max = 0;
                for (int leg = a; leg < b; leg++) max = Math.max(max, used[leg]);
                int free = voyage.seats - max;
                if (free > 0) out.add(new OpenSection(voyage.id, voyage.driver, start.city, end.city, start.at, rs.getInt(3), free));
            }, gate, voyage.id.toString());
        }
        return List.copyOf(out);
    }

    /** The caller's own voyages, newest departure first. */
    public List<VoyageView> mine(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> new Out<>(
                jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND driver_account_id=? ORDER BY departure_at DESC,id LIMIT 50",
                        (rs, n) -> UUID.fromString(rs.getString(1)), gate, session.accountId().toString())
                        .stream().map(id -> view(id, false, session.serverTime())).toList(), null)));
    }

    /** The owner cancels; repeating it changes nothing. Another driver's voyage is indistinguishable from an unknown one. */
    public VoyageView cancel(char[] token, String client, UUID voyageId, String reasonCode) {
        if (voyageId == null || reasonCode == null || !reasonCode.matches("[A-Z][A-Z0-9_]{2,47}")) throw invalid();
        // Founder, 15 December 2026: each passenger is told, with everything he gets back (several bookings, one alert).
        // Founder, 22 December 2026: those on board too. Before the departure they get everything back, what the driver received at
        // boarding included; once on the road the assistance decides, and they are told so.
        Map<String, Long> passengers = new java.util.LinkedHashMap<>();
        Set<String> riding = new java.util.LinkedHashSet<>();
        long[] taken = { 0 };
        String[] owner = { null };
        VoyageView cancelled = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            passengers.clear(); // a transaction tried again starts afresh
            riding.clear();
            taken[0] = 0;
            owner[0] = session.accountId().toString();
            var rows = jdbc.query("SELECT state FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, voyageId.toString(), session.accountId().toString());
            if (rows.isEmpty()) return new Out<VoyageView>(null, VoyageException.Code.NOT_FOUND);
            Instant now = session.serverTime();
            if ("published".equals(rows.getFirst())) {
                jdbc.update("UPDATE voyage SET state='cancelled',cancel_reason=?,cancelled_at=? WHERE gate_hash=? AND id=?",
                        reasonCode, sql(now), gate, voyageId.toString());
                boolean left = !jdbc.queryForList("SELECT 1 FROM voyage_live WHERE gate_hash=? AND voyage_id=?", gate, voyageId.toString()).isEmpty();
                // Nobody follows a cancelled voyage: where the car is goes at once.
                jdbc.update("UPDATE voyage_live SET ended_at=COALESCE(ended_at,?),position_cipher=NULL,position_at=NULL,still_cipher=NULL,"
                        + "still_since=NULL WHERE gate_hash=? AND voyage_id=?", sql(now), gate, voyageId.toString());
                // R11: every passenger is refunded in full; a reservation never paid simply ends.
                for (var r : liveReservations(voyageId, now)) {
                    if (r.waits() && left) {
                        // An arrival declared just before pays nobody by itself any more.
                        jdbc.update("UPDATE voyage_reservation SET arrival_declared_at=NULL,arrival_due_at=NULL WHERE gate_hash=? AND id=?", gate, r.id);
                        riding.add(r.client);
                        continue;
                    }
                    if (r.waits() && r.advance != null) taken[0] += r.advance;
                    if (!r.active(now) && !r.waits()) continue;
                    var settlement = r.waits() || "confirmed".equals(r.state) ? VoyageRules.cancelledByDriver(r.total) : null;
                    end(r.id, "cancelled_by_driver", now, settlement);
                    passengers.merge(r.client, settlement == null ? 0L : settlement.refundXaf(), Long::sum);
                }
            }
            return new Out<>(view(voyageId, false, now), null);
        }));
        passengers.forEach((passenger, refund) -> tell(a -> a.voyageCancelled(UUID.fromString(passenger), refund)));
        riding.forEach(passenger -> tell(a -> a.voyageCancelledOnBoard(UUID.fromString(passenger))));
        if (taken[0] > 0) tellTakenBack(UUID.fromString(owner[0]), taken[0]);
        return cancelled;
    }

    /** This booking was just paid (called by the payments, outside their transaction): the driver of the voyage is told. */
    public void paid(UUID reservationId) {
        if (reservationId == null) return;
        jdbc.query("SELECT v.driver_account_id,r.seats FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                + "WHERE r.gate_hash=? AND r.id=? AND r.state='confirmed'", (rs, n) -> Map.entry(UUID.fromString(rs.getString(1)), rs.getInt(2)),
                gate, reservationId.toString()).forEach(booking -> tell(a -> a.voyagePaid(booking.getKey(), booking.getValue())));
    }
    private void tell(java.util.function.Consumer<com.waka.notifications.DriverAlerts> alert) {
        var alerting = alerts;
        if (alerting == null) return;
        try { alert.accept(alerting); } catch (RuntimeException ignored) { /* an alert never blocks a voyage */ }
    }

    /**
     * Reserves {@code seats} from stop {@code fromIndex} to stop {@code toIndex}. Seats are counted per leg,
     * so passengers on separate sections can share a seat. Never on one's own voyage, never after the
     * boarding stop's planned time. Same key and same request: the same reservation.
     */
    public ReservationView reserve(char[] token, String client, UUID key, UUID voyageId, int fromIndex, int toIndex, int seats) {
        if (key == null || voyageId == null || fromIndex < 0 || toIndex <= fromIndex || toIndex >= VoyageRules.MAX_STOPS
                || seats < 1 || seats > VoyageRules.MAX_SEATS) throw invalid();
        String canonical = voyageId + "|" + fromIndex + "|" + toIndex + "|" + seats;
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "voyage-reserve-v1", key.toString());
            String payload = crypto.requestMac(actor, "voyage-reserve-payload-v1", canonical);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            var previous = jdbc.query("SELECT id,payload_mac FROM voyage_reservation WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!MessageDigest.isEqual(previous.getFirst()[1].getBytes(StandardCharsets.US_ASCII), payload.getBytes(StandardCharsets.US_ASCII))) {
                    return new Out<ReservationView>(null, VoyageException.Code.IDEMPOTENCY_KEY_REUSED);
                }
                return new Out<>(reservationView(reservations("id", previous.getFirst()[0]).getFirst(), now, true), null);
            }
            open.accept(com.waka.controls.AppService.VOYAGES);
            // The voyage row is the lock: two clients never take the last seat of a leg together.
            var voyage = jdbc.query("SELECT driver_account_id,seats,state FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getInt(2), rs.getString(3) }, gate, voyageId.toString());
            if (voyage.isEmpty() || !"published".equals(voyage.getFirst()[2])) return new Out<ReservationView>(null, VoyageException.Code.NOT_FOUND);
            // A withdrawn driver's voyage takes no new booking; it is no longer listed either.
            // A locking read: never the snapshot from before a withdrawal committed just now (security review, 13 December).
            if (jdbc.queryForObject("SELECT COUNT(*) FROM driver_application a WHERE a.gate_hash=? AND a.account_id=? AND a.state='approved' "
                    + "AND (a.open_marker=1 OR a.serving_marker=1) FOR SHARE", Integer.class, gate, voyage.getFirst()[0]) == 0) {
                return new Out<ReservationView>(null, VoyageException.Code.NOT_FOUND);
            }
            // Founder, 19 December 2026: nor a suspended driver's voyage (read with a lock, like the withdrawal above).
            if (jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' FOR SHARE",
                    Integer.class, gate, voyage.getFirst()[0]) == 0) {
                return new Out<ReservationView>(null, VoyageException.Code.NOT_FOUND);
            }
            if (actor.equals(voyage.getFirst()[0])) return new Out<ReservationView>(null, VoyageException.Code.OWN_VOYAGE);
            var price = jdbc.query("SELECT p.seat_price_xaf,s.planned_at FROM voyage_price p JOIN voyage_stop s ON s.gate_hash=p.gate_hash "
                    + "AND s.voyage_id=p.voyage_id AND s.stop_index=p.from_index WHERE p.gate_hash=? AND p.voyage_id=? AND p.from_index=? AND p.to_index=?",
                    (rs, n) -> new Object[] { rs.getInt(1), instant(rs.getObject(2, LocalDateTime.class)) }, gate, voyageId.toString(), fromIndex, toIndex);
            if (price.isEmpty()) return new Out<ReservationView>(null, VoyageException.Code.INVALID_REQUEST);
            if (!now.isBefore((Instant) price.getFirst()[1])) return new Out<ReservationView>(null, VoyageException.Code.DEPARTED);
            // The driver may leave half an hour early: a seat in a car already gone could be neither taken nor cancelled.
            if (VoyageLiveService.closed(jdbc, gate, voyageId.toString(), fromIndex, now)) return new Out<ReservationView>(null, VoyageException.Code.DEPARTED);
            Out<ReservationView> unpaid = unpaid(actor, now);
            if (unpaid != null) return unpaid;
            int[] used = legUse(voyageId, now);
            int capacity = (Integer) voyage.getFirst()[1];
            for (int leg = fromIndex; leg < toIndex; leg++) {
                if (used[leg] + seats > capacity) return new Out<ReservationView>(null, VoyageException.Code.NOT_ENOUGH_SEATS);
            }
            int seatPrice = (Integer) price.getFirst()[0];
            UUID id = UUID.randomUUID();
            // A 6-digit code, unique among this voyage's reservations, shown to the client only.
            String code = null, codeMac = null;
            for (int attempt = 0; attempt < 10 && code == null; attempt++) {
                String candidate = String.format("%06d", random.nextInt(1_000_000));
                String mac = codeMac(voyageId, candidate);
                Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=? AND voyage_id=? AND boarding_code_mac=?",
                        Integer.class, gate, voyageId.toString(), mac);
                if (taken != null && taken == 0) { code = candidate; codeMac = mac; }
            }
            if (code == null) return new Out<ReservationView>(null, VoyageException.Code.SERVICE_UNAVAILABLE);
            byte[] codeCipher = crypto.encrypt(code.getBytes(StandardCharsets.US_ASCII), codeAad(id.toString(), crypto.keyId()));
            jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,request_mac,payload_mac,created_at,hold_expires_at,boarding_code_mac,boarding_code_cipher,key_id) VALUES (?,?,?,?,?,?,?,?,?,'awaiting_payment',?,?,?,?,?,?,?)",
                    gate, id.toString(), voyageId.toString(), actor, fromIndex, toIndex, seats, seatPrice, seatPrice * seats,
                    request, payload, sql(now), sql(now.plus(PAYMENT_WINDOW)), codeMac, codeCipher, crypto.keyId());
            com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.SEAT, id.toString());
            return new Out<>(reservationView(reservations("id", id.toString()).getFirst(), now, false), null);
        }));
    }

    /**
     * Audit of 21 December 2026: one account could hold every seat of a voyage without paying, again and again. One seat to pay
     * at a time, whatever the voyage; and after {@link VoyageRules#UNPAID_LIMIT} bookings never paid in 24 hours, none until
     * the oldest of them is a day old. Not counted: a booking the driver ended, a payment that arrived too late, and a Mobile
     * Money payment still on its way. The session already holds the lock every writing request takes, so two requests of one
     * account are never counted together. Null when nothing holds him back.
     */
    private Out<ReservationView> unpaid(String actor, Instant now) {
        var held = jdbc.query("SELECT hold_expires_at FROM voyage_reservation WHERE gate_hash=? AND client_account_id=? "
                + "AND state='awaiting_payment' AND hold_expires_at>? ORDER BY hold_expires_at LIMIT 1",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now));
        if (!held.isEmpty()) return new Out<>(null, VoyageException.Code.UNPAID_WAITING, seconds(now, held.getFirst()));
        var never = jdbc.query("SELECT r.created_at FROM voyage_reservation r WHERE r.gate_hash=? AND r.client_account_id=? AND r.created_at>? "
                + "AND (r.state='awaiting_payment' OR r.state='cancelled_by_client' AND r.refund_xaf IS NULL) AND NOT EXISTS (SELECT 1 FROM payment p "
                + "WHERE p.gate_hash=r.gate_hash AND p.target_id=r.id AND p.purpose='voyage' AND (p.state IN ('succeeded','review') "
                + "OR p.state='pending' AND p.created_at>?)) ORDER BY r.created_at DESC LIMIT ?",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(VoyageRules.UNPAID_PERIOD)),
                sql(now.minus(VoyageRules.UNPAID_PAYMENT_TIME)), VoyageRules.UNPAID_LIMIT);
        if (never.size() < VoyageRules.UNPAID_LIMIT) return null;
        return new Out<>(null, VoyageException.Code.UNPAID_PAUSE, seconds(now, never.getLast().plus(VoyageRules.UNPAID_PERIOD)));
    }
    /** Whole seconds until {@code then}, never zero. */
    private static long seconds(Instant now, Instant then) { return Math.max(1, (Duration.between(now, then).toMillis() + 999) / 1000); }

    /** The caller's own reservations, newest first. */
    public List<ReservationView> myReservations(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> new Out<>(
                reservations("client_account_id", session.accountId().toString()).stream()
                        .map(r -> reservationView(r, session.serverTime(), false)).toList(), null)));
    }

    /**
     * Founder, 22 December 2026 (K84): the same list with the two places of each section, so that « Activité » names a
     * voyage by its towns. The places are those of the voyage the person booked, which they read before booking.
     */
    public List<ReservationView> myReservationsWithPlaces(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            var places = new java.util.HashMap<String, String[]>();
            jdbc.query("SELECT r.id,f.place,t.place FROM voyage_reservation r "
                    + "JOIN voyage_stop f ON f.gate_hash=r.gate_hash AND f.voyage_id=r.voyage_id AND f.stop_index=r.from_index "
                    + "JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                    + "WHERE r.gate_hash=? AND r.client_account_id=? ORDER BY r.created_at DESC,r.id LIMIT 100",
                    rs -> { places.put(rs.getString(1), new String[] { rs.getString(2), rs.getString(3) }); },
                    gate, session.accountId().toString());
            return new Out<>(reservations("client_account_id", session.accountId().toString()).stream().map(r -> {
                var view = reservationView(r, session.serverTime(), false);
                var between = places.get(r.id);
                return between == null ? view : view.between(between[0], between[1]);
            }).toList(), null);
        }));
    }

    /**
     * The client cancels before boarding. A paid reservation is settled with the R11 tiers (by the planned
     * time of the client's boarding stop); an unpaid one simply ends. Repeating it changes nothing.
     * Founder, 15 December 2026: once the car has left his stop, a paid seat is no longer cancelled (he could travel,
     * then take 70 % back); the driver boards him or declares him absent, and he may report a problem.
     * The same day: an hour after his planned time, if the driver never started the voyage, everything comes back to him.
     */
    public ReservationView cancelReservation(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = session.serverTime();
            var rows = reservations("id", reservationId.toString()).stream()
                    .filter(r -> r.client.equals(session.accountId().toString())).toList();
            if (rows.isEmpty()) return new Out<ReservationView>(null, VoyageException.Code.NOT_FOUND);
            jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, rows.getFirst().voyage);
            Reservation r = reservations("id", reservationId.toString()).getFirst();
            if ("boarded".equals(r.state)) return new Out<ReservationView>(null, VoyageException.Code.ALREADY_BOARDED);
            if (r.active(now)) {
                if ("confirmed".equals(r.state) && VoyageLiveService.gone(jdbc, gate, r.voyage, r.from, now)) {
                    return new Out<ReservationView>(null, VoyageException.Code.DEPARTED);
                }
                var settlement = "confirmed".equals(r.state) ? VoyageRules.cancelledByClient(r.total, r.boardingAt, now,
                        VoyageLiveService.started(jdbc, gate, r.voyage)) : null;
                end(r.id, "cancelled_by_client", now, settlement);
            }
            return new Out<>(reservationView(reservations("id", reservationId.toString()).getFirst(), now, false), null);
        }));
    }

    /** The driver's passengers on their own voyage: active or boarded reservations, without identity or code. */
    public List<PassengerView> passengers(char[] token, String client, UUID voyageId) {
        if (voyageId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            if (!owns(session.accountId().toString(), voyageId)) return new Out<List<PassengerView>>(null, VoyageException.Code.NOT_FOUND);
            Instant now = session.serverTime();
            return new Out<>(liveReservations(voyageId, now).stream()
                    .filter(r -> r.active(now) || "boarded".equals(r.state) || "no_show".equals(r.state))
                    .sorted((a, b) -> a.from != b.from ? Integer.compare(a.from, b.from) : a.id.compareTo(b.id))
                    .map(PassengerView::from).toList(), null);
        }));
    }

    /**
     * The driver enters the client's code at boarding. A paid reservation becomes boarded: the driver receives
     * {@link VoyageRules#ADVANCE_PERCENT} of his part, the rest waits for the arrival (founder, 22 December 2026); an unpaid one is refused; the same code again returns the same
     * boarding. A wrong code counts; after ten, boarding on this voyage is locked. Never sooner than {@link VoyageRules#BOARDS_WITHIN}
     * before the time of the passenger's stop: a code asked for days ahead would pay for a journey nobody has begun.
     */
    public PassengerView board(char[] token, String client, UUID voyageId, String code) {
        if (voyageId == null || code == null || !code.matches("[0-9]{6}")) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            var voyage = jdbc.query("SELECT state,boarding_failures FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getInt(2) }, gate, voyageId.toString(), session.accountId().toString());
            if (voyage.isEmpty()) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            if (!"published".equals(voyage.getFirst()[0])) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            if ((Integer) voyage.getFirst()[1] >= MAX_BOARDING_FAILURES) return new Out<PassengerView>(null, VoyageException.Code.BOARDING_LOCKED);
            String mac = codeMac(voyageId, code);
            Instant now = session.serverTime();
            var match = liveReservations(voyageId, now).stream()
                    .filter(r -> r.codeMac != null && MessageDigest.isEqual(r.codeMac.getBytes(StandardCharsets.US_ASCII), mac.getBytes(StandardCharsets.US_ASCII)))
                    .filter(r -> r.active(now) || "boarded".equals(r.state)).findFirst();
            if (match.isEmpty()) {
                jdbc.update("UPDATE voyage SET boarding_failures=boarding_failures+1 WHERE gate_hash=? AND id=?", gate, voyageId.toString());
                return new Out<PassengerView>(null, VoyageException.Code.WRONG_CODE);
            }
            Reservation r = match.get();
            if ("boarded".equals(r.state)) return new Out<>(PassengerView.from(r), null);
            if (!"confirmed".equals(r.state)) return new Out<PassengerView>(null, VoyageException.Code.NOT_PAID);
            if (now.isBefore(r.boardingAt.minus(VoyageRules.BOARDS_WITHIN))) return new Out<PassengerView>(null, VoyageException.Code.TOO_EARLY);
            onBoard(r, session.accountId().toString(), now);
            return new Out<>(PassengerView.from(reservations("id", r.id).getFirst()), null);
        }));
    }

    /**
     * Founder, 22 December 2026: the code was given, the passenger is on board. The driver has part of his share for his
     * fuel; everything else stays in the hold of the seat until {@link #travelled} or a refund, once.
     */
    private void onBoard(Reservation r, String driver, Instant now) {
        var settlement = VoyageRules.boarding(r.total);
        long advance = VoyageRules.advance(settlement.driverXaf());
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=NULL,refund_xaf=0,driver_xaf=?,waka_xaf=?,fee_percent=0,"
                + "advance_xaf=? WHERE gate_hash=? AND id=?", sql(now), settlement.driverXaf(), settlement.wakaXaf(), advance, gate, r.id);
        // The code typed once the voyage is over: his four hours start at once ({@link VoyageLiveService} then asks him).
        jdbc.update("UPDATE voyage_reservation r JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                + "JOIN voyage_live l ON l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id SET r.arrival_declared_at=?,"
                + "r.arrival_due_at=TIMESTAMPADD(SECOND,?,GREATEST(?,COALESCE(t.arrives_at,t.planned_at))) WHERE r.gate_hash=? AND r.id=? "
                + "AND l.ended_at IS NOT NULL AND l.started_at<t.planned_at", sql(now), VoyageRules.SILENCE.toSeconds(), sql(now), gate, r.id);
        String hold = com.waka.finance.Ledger.hold("voyage", r.id);
        if (com.waka.finance.Ledger.balance(jdbc, gate, hold) > 0) {
            com.waka.finance.Ledger.post(jdbc, gate, com.waka.finance.Ledger.advance(hold), now, List.of(new com.waka.finance.Ledger.Line(hold,
                    com.waka.finance.Ledger.earnings(driver), advance)), genuine(r.id) && com.waka.finance.Ledger.spendable(jdbc, gate, hold) >= r.total);
        }
        com.waka.drivers.SubscriptionService.startTrialIfFirst(jdbc, gate, driver, now, "voyage_reservation", r.id);
    }

    /**
     * Founder, 22 December 2026 (« Le passager doit aussi confirmer l'arrivée »): the passenger of a seat on board says that he
     * has arrived, and his driver receives the rest at once. Possible once the driver declared the arrival, the car was seen at
     * that stop, or its planned time has come: never a tap made in the car as it leaves. Repeating it changes nothing.
     * Somebody else's seat is not found.
     */
    public ReservationView confirmArrival(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        List<Runnable> news = new ArrayList<>();
        ReservationView seat = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear(); // a transaction tried again starts afresh
            Instant now = session.serverTime();
            var rows = reservations("id", reservationId.toString()).stream()
                    .filter(r -> r.client.equals(session.accountId().toString())).toList();
            if (rows.isEmpty()) return new Out<ReservationView>(null, VoyageException.Code.NOT_FOUND);
            String driver = jdbc.query("SELECT driver_account_id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, rows.getFirst().voyage).getFirst();
            Reservation r = reservations("id", reservationId.toString()).getFirst();
            if (!"boarded".equals(r.state)) return new Out<ReservationView>(null, VoyageException.Code.NOT_ON_ROAD);
            if (r.waits()) {
                if (!confirmable(r, now)) return new Out<ReservationView>(null, VoyageException.Code.TOO_EARLY);
                jdbc.update("UPDATE voyage_reservation SET arrival_confirmed_at=? WHERE gate_hash=? AND id=?", sql(now), gate, r.id);
                travelled(r, driver, now);
                long rest = r.driver - (r.advance == null ? 0 : r.advance);
                news.add(() -> tell(a -> a.voyageSeatPaid(UUID.fromString(driver), rest)));
            }
            return new Out<>(reservationView(reservations("id", r.id).getFirst(), now, false), null);
        }));
        news.forEach(Runnable::run);
        return seat;
    }
    private boolean confirmable(Reservation r, Instant now) {
        if (!r.waits() || r.declaredAt != null) return r.waits();
        Integer there = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_stop t LEFT JOIN voyage_live l ON l.gate_hash=t.gate_hash "
                + "AND l.voyage_id=t.voyage_id WHERE t.gate_hash=? AND t.voyage_id=? AND t.stop_index=? "
                + "AND (l.reached_index>=t.stop_index OR COALESCE(t.arrives_at,t.planned_at)<=?)", Integer.class, gate, r.voyage, r.to, sql(now));
        return there != null && there > 0;
    }

    /** {@code seats}: the seats on board whose money waits for the arrival; {@code totalXaf}: what is left for the driver. */
    public record Waiting(long totalXaf, int seats) { }
    /** Founder, 22 December 2026: the driver sees the money that waits for him, apart from what he can spend. */
    public Waiting waiting(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> new Out<>(jdbc.queryForObject(
                "SELECT COALESCE(SUM(r.driver_xaf-COALESCE(r.advance_xaf,0)),0),COALESCE(SUM(r.seats),0) FROM voyage_reservation r JOIN voyage v "
                + "ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id WHERE v.gate_hash=? AND v.driver_account_id=? AND " + ON_BOARD,
                (rs, n) -> new Waiting(rs.getLong(1), rs.getInt(2)), gate, session.accountId().toString()), null)));
    }

    /**
     * A paid seat counts as travelled: what is left of the driver's 90 % goes to him, the rest to Ouimoon. The voyage row is
     * locked by the caller. A seat never boarded gives him everything at once.
     */
    private void travelled(Reservation r, String driver, Instant now) {
        var settlement = VoyageRules.boarding(r.total);
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=COALESCE(boarded_at,?),ended_at=?,refund_xaf=?,driver_xaf=?,waka_xaf=?,fee_percent=0 WHERE gate_hash=? AND id=?",
                sql(now), sql(now), settlement.refundXaf(), settlement.driverXaf(), settlement.wakaXaf(), gate, r.id);
        settle(r.id, driver, r.client, now, settlement);
        com.waka.drivers.SubscriptionService.startTrialIfFirst(jdbc, gate, driver, now, "voyage_reservation", r.id);
    }

    /** How long after the arrival planned at his stop a passenger neither boarded nor declared absent is looked at. */
    public static final Duration UNSETTLED = Duration.ofHours(24);

    /**
     * A paid seat neither boarded, nor declared absent, nor cancelled, a day after its planned arrival; or, since 22 December
     * 2026, a passenger on board whose money cannot be paid by itself. {@code startedAt}: when the driver started the voyage,
     * null when he never did. {@code reported}: its passenger reported a problem. {@code boardedAt}: when he gave his code, null
     * when he never did. Never an identity.
     */
    public record UnsettledSeat(UUID reservationId, UUID voyageId, String fromPlace, String toPlace, Instant arrivalAt, int seats,
            int totalXaf, Instant startedAt, boolean reported, Instant boardedAt) { }

    private static final String REPORTED = "EXISTS (SELECT 1 FROM incident i WHERE i.gate_hash=r.gate_hash AND i.voyage_reservation_id=r.id "
            + "AND i.reporter_role='client' AND NOT " + com.waka.mobility.incident.PersistentIncidentService.ANSWERED_EMERGENCY + ")";
    /**
     * Founder, 15 December 2026 (« Payer, sauf si signalé »): the driver is paid by himself only when he started the voyage
     * before that arrival (never « Démarrer » touched afterwards to be paid) and its passenger reported nothing. A report
     * already answered still counts: its answer moves no money, so the assistance decides who receives it (an answered
     * « Urgence » does not: it complains of nothing). Audit of 21 December
     * 2026: nor when he wanted to declare that passenger absent without proof: he said himself that nobody travelled there.
     */
    private static final String BY_ITSELF = "(v.state='published' AND l.started_at IS NOT NULL AND l.started_at<t.planned_at "
            + "AND (r.absence_claimed_at IS NULL OR r.state='boarded') AND NOT " + REPORTED + ")";
    /** The passenger gave his code and nobody has received the rest of the money yet. */
    private static final String ON_BOARD = "(r.state='boarded' AND r.ended_at IS NULL)";

    private static final String SEATS = " FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
            + "JOIN voyage_stop f ON f.gate_hash=r.gate_hash AND f.voyage_id=r.voyage_id AND f.stop_index=r.from_index "
            + "JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
            + "LEFT JOIN voyage_live l ON l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id "
            + "WHERE r.gate_hash=? AND (r.state='confirmed' OR " + ON_BOARD + ") ";
    private static final String UNSETTLED_SEATS = SEATS + "AND (v.state='published' OR " + ON_BOARD + ") ";
    /** One value: {@link #UNSETTLED} before now. */
    private static final String OLD = "t.planned_at<=?";
    /**
     * Founder, 22 December 2026 (« Après 4 heures »): the driver declared the arrival, the passenger said nothing and reported
     * nothing. Never a voyage started after that arrival, nor a cancelled one ({@link #BY_ITSELF}). One value: now.
     */
    private static final String DUE = "(" + ON_BOARD + " AND r.arrival_due_at<=? AND " + BY_ITSELF + ")";
    /** Paid without anybody; an arrival the driver declared has its own time, {@link #DUE}. Two values: {@link #UNSETTLED} before now, now. */
    private static final String PAID_ALONE = "AND (" + OLD + " AND r.arrival_due_at IS NULL AND " + BY_ITSELF + " OR " + DUE + ")";
    /**
     * Settled by the assistance: a day after the arrival as before, and at once when a passenger on board reported a problem or
     * his voyage was cancelled under way. Whatever is not paid by itself ends here: no seat is ever forgotten. One value: {@link #UNSETTLED} before now.
     */
    private static final String FOR_ASSISTANCE = "AND (" + OLD + " AND NOT " + BY_ITSELF + " OR " + ON_BOARD + " AND (" + REPORTED
            + " OR v.state<>'published'))";
    /**
     * The paid seats of a passenger whose money waits: id, reservation time, price, and what it waits for. Reported once the
     * car was to leave: the assistance. After the planned arrival: the driver, who will have it by himself ({@link #BY_ITSELF}),
     * or the assistance. Four values: now twice, the gate, the passenger.
     */
    public static final String KEPT_FOR_CLIENT = "SELECT r.id,r.created_at,r.total_xaf-COALESCE(r.advance_xaf,0),CASE WHEN (f.planned_at<=? OR r.state='boarded') AND "
            + REPORTED + " THEN 'disputed' WHEN r.state='boarded' AND v.state<>'published' THEN 'disputed' "
            + "WHEN t.planned_at>? THEN CASE WHEN r.state<>'boarded' THEN 'paid' WHEN r.arrival_due_at IS NULL THEN 'riding' ELSE 'asked' END "
            + "WHEN r.state='boarded' THEN 'asked' WHEN " + BY_ITSELF + " THEN 'leaving' ELSE 'disputed' END" + SEATS + "AND r.client_account_id=?";
    /**
     * The seats of {@link #waitingForAssistance} for the notices of the team: the seat, its planned arrival, its driver and
     * its passenger. Two values: the gate, and {@link #UNSETTLED} before now.
     */
    public static final String FOR_NOTICES = "SELECT r.id AS ref,t.planned_at AS since,v.driver_account_id AS a,r.client_account_id AS b"
            + UNSETTLED_SEATS + FOR_ASSISTANCE;

    private List<UnsettledSeat> unsettled(String condition, Object... values) {
        var arguments = new ArrayList<Object>(List.of(gate));
        arguments.addAll(List.of(values));
        return jdbc.query("SELECT r.id,r.voyage_id,f.place,t.place,t.planned_at,r.seats,r.total_xaf,l.started_at," + REPORTED + ",r.boarded_at"
                + UNSETTLED_SEATS + condition,
                (rs, n) -> new UnsettledSeat(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)), rs.getString(3), rs.getString(4),
                        instant(rs.getObject(5, LocalDateTime.class)), rs.getInt(6), rs.getInt(7),
                        rs.getObject(8) == null ? null : instant(rs.getObject(8, LocalDateTime.class)), rs.getBoolean(9),
                        rs.getObject(10) == null ? null : instant(rs.getObject(10, LocalDateTime.class))), arguments.toArray());
    }

    /**
     * Founder, 15 December 2026 (« Payer le chauffeur après 24 h », « sauf si signalé »): a seat of {@link #BY_ITSELF} counts
     * as travelled, and its passenger is told: he has 48 hours from then to contest the payment. The others wait for the
     * assistance. Founder, 22 December 2026: and a seat of {@link #DUE} four hours after its driver declared the arrival.
     * Run every few minutes; each seat in its own transaction, so one that fails never holds the others (the
     * first failure is thrown at the end).
     */
    public int settleUnsettled(Instant at) {
        Instant now = at.truncatedTo(ChronoUnit.MICROS);
        int settled = 0;
        RuntimeException failure = null;
        LocalDateTime old = sql(now.minus(UNSETTLED));
        for (UnsettledSeat seat : unsettled(PAID_ALONE + " ORDER BY t.planned_at,r.id LIMIT 500", old, sql(now))) {
            String client;
            try {
                client = settlements.execute(status -> {
                    Parties parties = lockParties(seat.reservationId());
                    // Read again behind the locks: a boarding, an absence, a cancellation or a report came first.
                    if (parties == null || unsettled(PAID_ALONE + " AND r.id=?", old, sql(now), seat.reservationId().toString()).isEmpty()) return null;
                    travelled(reservations("id", seat.reservationId().toString()).getFirst(), parties.driver(), now);
                    return parties.client();
                });
            } catch (RuntimeException failed) {
                if (failure == null) failure = failed;
                continue;
            }
            if (client == null) continue;
            settled++;
            tellCounted(UUID.fromString(client));
        }
        if (failure != null) throw failure;
        return settled;
    }

    /** {@code clientActive}: the passenger's account can still receive money. */
    record Parties(String driver, String client, boolean clientActive) { }

    /**
     * The two accounts, then the voyage: the order of every request of theirs (the trial of a private driver refers to his
     * account). Whichever of a boarding, an absence, a cancellation or a settlement comes first decides, once.
     */
    Parties lockParties(UUID reservation) { return lockParties(reservation, null); }

    /** Null too when {@code agent} is the driver or the passenger, before any lock: his own account is already held. */
    Parties lockParties(UUID reservation, String agent) {
        var rows = jdbc.query("SELECT v.driver_account_id,r.client_account_id,v.id FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash "
                + "AND v.id=r.voyage_id WHERE r.gate_hash=? AND r.id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2), rs.getString(3) }, gate, reservation.toString());
        if (rows.isEmpty()) return null;
        String driver = rows.getFirst()[0], client = rows.getFirst()[1];
        if (driver.equals(agent) || client.equals(agent)) return null;
        boolean active = false;
        for (String[] account : jdbc.query("SELECT id,status FROM identity_account WHERE gate_hash=? AND id IN (?,?) ORDER BY id FOR UPDATE",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, driver, client)) {
            if (account[0].equals(client)) active = "ACTIVE".equals(account[1]);
        }
        jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, rows.getFirst()[2]);
        return new Parties(driver, client, active);
    }

    /** The seats the assistance settles itself, oldest first; never one where the agent is the driver or the passenger. */
    List<UnsettledSeat> waitingForAssistance(Instant now, String agent) {
        return unsettled(FOR_ASSISTANCE + " AND v.driver_account_id<>? AND r.client_account_id<>? ORDER BY t.planned_at,r.id LIMIT 100",
                sql(now.minus(UNSETTLED)), agent, agent);
    }

    /** Inside the assistance's transaction, behind {@link #lockParties}; null when the seat no longer waits, or for an absence in a voyage that never left or of a passenger who gave his code. */
    UnsettledSeat settleForAssistance(UUID reservation, Parties parties, String outcome, Instant now) {
        var waiting = unsettled(FOR_ASSISTANCE + " AND r.id=?", sql(now.minus(UNSETTLED)), reservation.toString());
        if (waiting.isEmpty() || "absent".equals(outcome) && (waiting.getFirst().startedAt() == null || waiting.getFirst().boardedAt() != null)) return null;
        Reservation r = reservations("id", reservation.toString()).getFirst();
        switch (outcome) {
            case "driver" -> travelled(r, parties.driver(), now);
            case "absent" -> end(r.id, "no_show", now, VoyageRules.cancelledByClient(r.total, r.boardingAt, r.boardingAt));
            default -> end(r.id, "cancelled_by_driver", now, VoyageRules.cancelledByDriver(r.total));
        }
        return waiting.getFirst();
    }

    /** Outside any transaction: the passenger learns that his seat was paid to the driver, and that he may contest it. */
    void tellCounted(UUID client) {
        var alerting = alerts;
        if (alerting == null) return;
        try { alerting.voyageCounted(client); }
        catch (RuntimeException ignored) { /* the seat is settled; only the alert is lost */ }
    }
    /** What the driver received at boarding went back to the passenger. */
    void tellTakenBack(UUID driver, long xaf) { tell(a -> a.voyageAdvanceBack(driver, xaf)); }
    void tellRefunded(UUID client, int xaf) {
        var alerting = alerts;
        if (alerting == null) return;
        try { alerting.voyageRefunded(client, xaf); }
        catch (RuntimeException ignored) { /* the money is back; only the alert is lost */ }
    }
    /** The passenger learns at once that he was declared absent, what comes back to him, and that he may contest it. */
    void tellAbsent(UUID client, long xaf) { tell(a -> a.voyageAbsent(client, xaf)); }

    /**
     * R12: the driver declares a paid passenger absent, {@link VoyageRules#ABSENCE_WAIT} after the planned time at their boarding
     * stop. The reservation is settled like a late cancellation (30 %, split between driver and WAKA). Repeating it
     * returns the same result. Founder, 15 December 2026 (« L'assistance décide », « sauf si signalé »): never in a voyage he
     * did not start before the arrival there, nor when the passenger reported a problem: the absence would give him money
     * while the assistance is to decide. One answer for both (NOT_ON_ROAD): the passenger was promised that a report read by
     * the assistance alone stays unknown to the driver.
     * Audit of 21 December 2026: nor without proof that his car waited there ({@link VoyagePresence}): refused, the seat keeps
     * the trace of it and waits for the assistance ({@link #BY_ITSELF}). Once declared, the passenger is told at once and has 48
     * hours to contest the payment.
     */
    public PassengerView markNoShow(char[] token, String client, UUID voyageId, UUID reservationId) {
        if (voyageId == null || reservationId == null) throw invalid();
        List<Runnable> news = new ArrayList<>();
        PassengerView passenger = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear(); // a transaction tried again starts afresh
            var voyage = jdbc.query("SELECT state FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, voyageId.toString(), session.accountId().toString());
            if (voyage.isEmpty()) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            var rows = reservations("id", reservationId.toString()).stream().filter(r -> r.voyage.equals(voyageId.toString())).toList();
            if (rows.isEmpty()) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            Reservation r = rows.getFirst();
            Instant now = session.serverTime();
            if ("no_show".equals(r.state)) return new Out<>(PassengerView.from(r), null);
            if (!"confirmed".equals(r.state)) return new Out<PassengerView>(null, VoyageException.Code.NOT_PAID);
            if (now.isBefore(r.boardingAt.plus(VoyageRules.ABSENCE_WAIT))) return new Out<PassengerView>(null, VoyageException.Code.TOO_EARLY);
            if (count("EXISTS (SELECT 1 FROM voyage_live l JOIN voyage_stop t ON t.gate_hash=l.gate_hash AND t.voyage_id=l.voyage_id "
                    + "AND t.stop_index=r.to_index WHERE l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id AND l.started_at<t.planned_at)", r.id) == 0) {
                return new Out<PassengerView>(null, VoyageException.Code.NOT_ON_ROAD);
            }
            var seen = jdbc.query("SELECT waited_from,waited_until FROM voyage_stop WHERE gate_hash=? AND voyage_id=? AND stop_index=?",
                    (rs, n) -> rs.getObject(1) == null ? VoyagePresence.NEVER : new VoyagePresence(instant(rs.getObject(1, LocalDateTime.class)),
                            instant(rs.getObject(2, LocalDateTime.class))), gate, r.voyage, r.from).getFirst();
            // Founder, 22 December 2026: he had promised to pick this passenger up; waiting at the stop proves nothing.
            if (!seen.proves(r.boardingAt) || VoyageMeetingService.promised(jdbc, gate, r.id)) {
                jdbc.update("UPDATE voyage_reservation SET absence_claimed_at=COALESCE(absence_claimed_at,?) WHERE gate_hash=? AND id=?",
                        sql(now), gate, r.id);
                return new Out<PassengerView>(null, VoyageException.Code.ABSENCE_NOT_PROVEN);
            }
            if (count(REPORTED, r.id) > 0) return new Out<PassengerView>(null, VoyageException.Code.NOT_ON_ROAD);
            var settlement = VoyageRules.cancelledByClient(r.total, r.boardingAt, r.boardingAt);
            end(r.id, "no_show", now, settlement);
            news.add(() -> tellAbsent(UUID.fromString(r.client), settlement.refundXaf()));
            return new Out<>(PassengerView.from(reservations("id", r.id).getFirst()), null);
        }));
        news.forEach(Runnable::run);
        return passenger;
    }

    private int count(String condition, String reservation) {
        Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_reservation r WHERE r.gate_hash=? AND r.id=? AND " + condition,
                Integer.class, gate, reservation);
        return found == null ? 0 : found;
    }
    private boolean owns(String driver, UUID voyageId) {
        return !jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=?",
                (rs, n) -> rs.getString(1), gate, voyageId.toString(), driver).isEmpty();
    }
    private String codeMac(UUID voyageId, String code) { return crypto.requestMac(voyageId.toString(), "voyage-boarding-code-v1", code); }
    private byte[] codeAad(String reservationId, String keyId) {
        return ProfileCrypto.aad("waka-voyage-boarding-code-v1", gate, reservationId, keyId);
    }

    private record Reservation(String id, String voyage, String client, int from, int to, int seats, int seatPrice, int total,
            String state, Instant holdExpiresAt, Instant boardingAt, Integer refund, Integer driver, Integer waka, Integer fee,
            String codeMac, byte[] codeCipher, String keyId, Integer advance, Instant declaredAt, Instant dueAt, Instant endedAt,
            int givenBack, int takenBack) {
        /**
         * Founder, 29 December 2026 (« si il y'a un problème son argent sera re crédité sur son compte »): what came back to the
         * passenger, at a cancellation and by an approved refund since. For the words only: money always uses the amounts above.
         */
        Integer back() { return refund == null ? null : Integer.valueOf(refund + givenBack); }
        /** What is left to the driver once what an approved refund took back is out of his share. */
        Integer shareLeft() { return driver == null ? null : Integer.valueOf(Math.max(0, driver - takenBack)); }
        /** On board, and the money still waits for the arrival. */
        boolean waits() { return "boarded".equals(state) && endedAt == null; }
        /** Holds seats: paid, or still within its payment window. */
        boolean active(Instant now) {
            return "confirmed".equals(state) || ("awaiting_payment".equals(state) && now.isBefore(holdExpiresAt));
        }
        /** A boarded passenger keeps their seat for the whole section. */
        boolean holdsSeat(Instant now) { return active(now) || "boarded".equals(state); }
    }
    private List<Reservation> reservations(String column, String value) {
        return reservationQuery("r." + column + "=? ORDER BY r.created_at DESC,r.id LIMIT 100", value);
    }
    /**
     * Every reservation of a voyage that still holds, held or lost a seat, with no row limit: seat counts, boarding,
     * refunds and the passenger list must never miss a paid reservation, however many expired or cancelled ones a
     * voyage collects. Ended or expired rows are left out in SQL, so the list stays bounded by the voyage seats.
     */
    private List<Reservation> liveReservations(UUID voyageId, Instant now) {
        return reservationQuery("r.voyage_id=? AND (r.state IN ('confirmed','boarded','no_show') "
                + "OR (r.state='awaiting_payment' AND r.hold_expires_at>?)) ORDER BY r.created_at DESC,r.id", voyageId.toString(), sql(now));
    }
    private List<Reservation> reservationQuery(String condition, Object... values) {
        Object[] arguments = new Object[values.length + 1];
        arguments[0] = gate;
        System.arraycopy(values, 0, arguments, 1, values.length);
        return jdbc.query("SELECT r.*,s.planned_at," + refunds("amount_xaf") + " AS given_back," + refunds("driver_taken_xaf") + " AS taken_back FROM voyage_reservation r JOIN voyage_stop s ON s.gate_hash=r.gate_hash AND s.voyage_id=r.voyage_id "
                + "AND s.stop_index=r.from_index WHERE r.gate_hash=? AND " + condition,
                (rs, n) -> new Reservation(rs.getString("id"), rs.getString("voyage_id"), rs.getString("client_account_id"),
                        rs.getInt("from_index"), rs.getInt("to_index"), rs.getInt("seats"), rs.getInt("seat_price_xaf"), rs.getInt("total_xaf"),
                        rs.getString("state"), instant(rs.getObject("hold_expires_at", LocalDateTime.class)),
                        instant(rs.getObject("planned_at", LocalDateTime.class)), (Integer) rs.getObject("refund_xaf"),
                        (Integer) rs.getObject("driver_xaf"), (Integer) rs.getObject("waka_xaf"), (Integer) rs.getObject("fee_percent"),
                        rs.getString("boarding_code_mac"), rs.getBytes("boarding_code_cipher"), rs.getString("key_id"),
                        (Integer) rs.getObject("advance_xaf"), maybe(rs.getObject("arrival_declared_at", LocalDateTime.class)),
                        maybe(rs.getObject("arrival_due_at", LocalDateTime.class)), maybe(rs.getObject("ended_at", LocalDateTime.class)),
                        rs.getInt("given_back"), rs.getInt("taken_back")),
                arguments);
    }
    private static String refunds(String amount) {
        return "COALESCE((SELECT SUM(f." + amount + ") FROM refund_request f WHERE f.gate_hash=r.gate_hash AND f.voyage_reservation_id=r.id "
                + "AND f.state='approved'),0)";
    }
    private void end(String id, String state, Instant now, VoyageRules.Settlement settlement) {
        jdbc.update("UPDATE voyage_reservation SET state=?,ended_at=?,refund_xaf=?,driver_xaf=?,waka_xaf=?,fee_percent=? WHERE gate_hash=? AND id=?",
                state, sql(now), settlement == null ? null : settlement.refundXaf(), settlement == null ? null : settlement.driverXaf(),
                settlement == null ? null : settlement.wakaXaf(), settlement == null ? null : settlement.feePercent(), gate, id);
        if (settlement != null) {
            var parties = jdbc.queryForList("SELECT r.client_account_id,v.driver_account_id FROM voyage_reservation r JOIN voyage v "
                    + "ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id WHERE r.gate_hash=? AND r.id=?", gate, id).getFirst();
            settle(id, (String) parties.get("driver_account_id"), (String) parties.get("client_account_id"), now, settlement);
        }
    }
    /**
     * R14: the paid seats are split as R11 settled them: refund to the client, share to the driver, rest to WAKA. What the
     * driver received at boarding counts in his share. Founder, 22 December 2026 (« Reprise au chauffeur »): when the passenger
     * is refunded, it goes back from the driver's earnings to him, whole; earnings already withdrawn go below zero, so that
     * Ouimoon advances it and the driver's next gains fill the hole.
     */
    private void settle(String id, String driver, String payer, Instant now, VoyageRules.Settlement settlement) {
        String hold = com.waka.finance.Ledger.hold("voyage", id), client = com.waka.finance.Ledger.account(payer);
        String earnings = com.waka.finance.Ledger.earnings(driver);
        boolean genuine = genuine(id);
        long advanced = com.waka.finance.Ledger.given(jdbc, gate, com.waka.finance.Ledger.advance(hold), hold);
        long back = Math.max(0, advanced - settlement.driverXaf());
        if (back > settlement.refundXaf()) throw new IllegalStateException("ADVANCE_ABOVE_REFUND");
        com.waka.finance.Ledger.release(jdbc, gate, hold, now, com.waka.finance.Ledger.parts(client, settlement.refundXaf() - back,
                earnings, settlement.driverXaf() - (advanced - back), com.waka.finance.Ledger.REVENUE, settlement.wakaXaf()), genuine);
        if (back > 0) com.waka.finance.Ledger.post(jdbc, gate, com.waka.finance.Ledger.advanceBack(hold), now,
                List.of(new com.waka.finance.Ledger.Line(earnings, client, back)), genuine);
    }
    /** Whether the seat, its price and its two people are those the server wrote. */
    private boolean genuine(String reservation) {
        var voyage = jdbc.queryForList("SELECT voyage_id FROM voyage_reservation WHERE gate_hash=? AND id=?", String.class, gate, reservation);
        return !voyage.isEmpty() && com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.SEAT, reservation)
                && com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.VOYAGE, voyage.getFirst());
    }
    private ReservationView reservationView(Reservation r, Instant now, boolean replay) {
        String state = "awaiting_payment".equals(r.state) && !now.isBefore(r.holdExpiresAt) ? "expired" : r.state;
        // The code is shown to its client only while it can still be used for boarding.
        String code = null;
        if (r.codeCipher != null && ("confirmed".equals(state) || "awaiting_payment".equals(state))) {
            if (!crypto.keyId().equals(r.keyId)) throw new VoyageException(VoyageException.Code.SERVICE_UNAVAILABLE);
            code = new String(crypto.decrypt(r.codeCipher, codeAad(r.id, r.keyId)), StandardCharsets.US_ASCII);
        }
        return new ReservationView(UUID.fromString(r.id), UUID.fromString(r.voyage), r.from, r.to, r.seats, r.seatPrice, r.total,
                // Founder, 9 December 2026: the client sees only what he pays and gets back, never the driver's or
                // Ouimoon's part of a settlement (driverXaf and wakaXaf stay null for him).
                state, r.holdExpiresAt, r.boardingAt, r.back(), null, null, r.fee, code, replay, null, null, arrival(r, now));
    }
    private Arrival arrival(Reservation r, Instant now) {
        if (!"boarded".equals(r.state)) return null;
        boolean confirmable = confirmable(r, now);
        return new Arrival(!r.waits() ? "paid" : confirmable ? "asked" : "riding", r.declaredAt, r.dueAt, confirmable, null);
    }
    /** Seats held on each leg k (from stop k to stop k+1). */
    private int[] legUse(UUID voyageId, Instant now) {
        int[] used = new int[VoyageRules.MAX_STOPS];
        for (var r : liveReservations(voyageId, now)) {
            if (!r.holdsSeat(now)) continue;
            for (int leg = r.from; leg < r.to; leg++) used[leg] += r.seats;
        }
        return used;
    }

    private VoyageView view(UUID id, boolean replay, Instant now) {
        var row = jdbc.queryForMap("SELECT category,seats,state,created_at,driver_account_id,application_id FROM voyage WHERE gate_hash=? AND id=?", gate, id.toString());
        List<StopTimes> times = new ArrayList<>();
        List<Stop> stops = jdbc.query("SELECT place,planned_at,arrives_at,wait_minutes FROM voyage_stop WHERE gate_hash=? AND voyage_id=? "
                + "ORDER BY stop_index", (rs, n) -> {
                    Instant leaves = instant(rs.getObject(2, LocalDateTime.class));
                    LocalDateTime arrives = rs.getObject(3, LocalDateTime.class);
                    times.add(new StopTimes(arrives == null ? leaves : instant(arrives), rs.getInt(4)));
                    return new Stop(rs.getString(1), leaves);
                }, gate, id.toString());
        Map<String, Integer> prices = new LinkedHashMap<>();
        jdbc.query("SELECT from_index,to_index,seat_price_xaf FROM voyage_price WHERE gate_hash=? AND voyage_id=? ORDER BY from_index,to_index",
                rs -> { prices.put(rs.getInt(1) + "-" + rs.getInt(2), rs.getInt(3)); }, gate, id.toString());
        int seats = ((Number) row.get("seats")).intValue();
        int[] used = legUse(id, now);
        Map<String, Integer> available = new LinkedHashMap<>();
        for (String pair : prices.keySet()) {
            String[] ends = pair.split("-");
            int max = 0;
            for (int leg = Integer.parseInt(ends[0]); leg < Integer.parseInt(ends[1]); leg++) max = Math.max(max, used[leg]);
            available.put(pair, Math.max(0, seats - max));
        }
        UUID driver = UUID.fromString((String) row.get("driver_account_id"));
        var car = applications.vehicleOfLocked(driver, UUID.fromString((String) row.get("application_id")), now);
        String vehicle = car == null ? null : String.join(" ", java.util.stream.Stream.of(car.brand(), car.model())
                .filter(v -> v != null && !v.isBlank()).toList());
        String name = profiles == null ? null : profiles.displayNameLocked(driver);
        return new VoyageView(id, (String) row.get("category"), seats, (String) row.get("state"),
                List.copyOf(stops), Map.copyOf(prices), Map.copyOf(available), instant((LocalDateTime) row.get("created_at")), replay,
                name == null ? null : name.trim().split("\\s+")[0], vehicle == null || vehicle.isEmpty() ? null : vehicle, List.copyOf(times));
    }

    /** A place name: NFC, trimmed, 2 to 60 characters, no control or invisible character. */
    static String place(String input) {
        if (input == null) throw invalid();
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip().replaceAll("\\s+", " ");
        int count = text.codePointCount(0, text.length());
        if (count < 2 || count > 60) throw invalid();
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            int type = Character.getType(point);
            if (type == Character.CONTROL || type == Character.FORMAT || type == Character.SURROGATE
                    || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR) throw invalid();
            i += Character.charCount(point);
        }
        return text;
    }
    private static VoyageException invalid() { return new VoyageException(VoyageException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new VoyageException(out.refusal, out.retryAfterSeconds);
        return out.value;
    }
    private static java.math.BigDecimal degrees(double value) {
        return java.math.BigDecimal.valueOf(value).setScale(6, java.math.RoundingMode.HALF_UP);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static Instant maybe(LocalDateTime value) { return value == null ? null : instant(value); }
    @Override public String toString() { return "PersistentVoyageService[REDACTED]"; }
}
