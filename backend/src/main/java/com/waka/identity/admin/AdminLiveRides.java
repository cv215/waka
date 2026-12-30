package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.profile.ProfileException;
import com.waka.mobility.voyage.VoyageLiveService;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * One snapshot per authorized read. No coordinates in logs, cache, history or identifiers.
 * The timestamp is the server's receipt of the driver's last report, not a sensor measurement.
 */
public final class AdminLiveRides {
    public record Position(BigDecimal latitude, BigDecimal longitude, String at) {
        @Override public String toString() { return "Position[REDACTED]"; }
    }
    public record Vehicle(String id, String mode, String city, int rides, int onboard, int waiting, Integer capacity, Position position) {
        @Override public String toString() { return "Vehicle[REDACTED]"; }
    }
    public record View(String generatedAt, List<Vehicle> vehicles) {
        @Override public String toString() { return "LiveRides[REDACTED]"; }
    }

    private final PersistentAdminService admin;
    private final PersistentDriverApplicationService applications;
    private final ProfileCrypto ride, voyage;
    private final JdbcTemplate jdbc;
    private final String gate;

    public AdminLiveRides(PersistentAdminService admin, PersistentDriverApplicationService applications,
            ProfileCrypto ride, ProfileCrypto voyage) {
        this.admin = Objects.requireNonNull(admin);
        this.applications = Objects.requireNonNull(applications);
        this.ride = Objects.requireNonNull(ride);
        this.voyage = Objects.requireNonNull(voyage);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public View view(char[] token, String client, char[] adminToken) {
        record Out(View value, AdminException.Code refusal) { }
        Out result = admin.withAdmin(token, client, adminToken, AdminFunction.HABILITATIONS,
                (session, context) -> new Out(snapshot(context), null), code -> new Out(null, code));
        if (result.refusal() != null) throw new AdminException(result.refusal());
        return result.value();
    }

    private View snapshot(PersistentAdminService.AdminContext context) {
        Instant now = context.serverTime();
        String scope = "admin-live-rides-v1:" + context.adminSessionId();
        List<Vehicle> vehicles = new ArrayList<>();
        cityCars(vehicles, scope, now);
        intercityCars(vehicles, scope, now);
        vehicles.sort(Comparator.comparing(Vehicle::id));
        return new View(now.toString(), List.copyOf(vehicles));
    }

    /** Aggregate first, including each shared group once. Only then read a driver's latest presence. */
    private static final String CITY = """
            SELECT a.*,p.key_id,p.position_cipher,p.position_at
            FROM (
                SELECT r.driver_account_id,MIN(r.mode) AS mode,COUNT(*) AS rides,
                       CASE WHEN MIN(q.city_code)=MAX(q.city_code) THEN MIN(q.city_code) END AS city,
                       SUM(CASE WHEN r.state='boarded' THEN r.seats ELSE 0 END) AS onboard,
                       SUM(CASE WHEN r.state IN ('confirmed','driver_arrived') THEN r.seats ELSE 0 END) AS waiting
                FROM ride_reservation r
                JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id
                JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id
                WHERE r.gate_hash=? AND r.active_marker=1 AND r.ended_at IS NULL
                    AND r.state IN ('confirmed','driver_arrived','boarded')
                    AND (r.state<>'boarded' OR r.boarded_at IS NOT NULL)
                GROUP BY r.driver_account_id
            ) a LEFT JOIN driver_presence p ON p.gate_hash=? AND p.account_id=a.driver_account_id
                AND p.online=1 AND p.position_at>=? AND p.position_at<=?
            """;

    private void cityCars(List<Vehicle> vehicles, String scope, Instant now) {
        record Car(UUID driver, String mode, String city, int rides, int onboard, int waiting, Position position) {
            @Override public String toString() { return "Car[REDACTED]"; }
        }
        var cars = jdbc.query(CITY, (rs, n) -> {
            String driver = rs.getString("driver_account_id");
            return new Car(UUID.fromString(driver), rs.getString("mode"), label(rs.getString("city")),
                    rs.getInt("rides"), rs.getInt("onboard"), rs.getInt("waiting"),
                    position(rs, ride, "waka-driver-position-v1", driver, now));
        }, gate, gate, sql(now.minusSeconds(60)), sql(now));
        var seats = applications.approvedPassengerSeatsForReading(cars.stream().map(Car::driver).toList(), now);
        for (Car car : cars) {
            String id = ride.requestMac(gate, scope, car.driver().toString()).substring(0, 24);
            vehicles.add(new Vehicle(id, car.mode(), car.city(), car.rides(), car.onboard(), car.waiting(),
                    seats.get(car.driver()), car.position()));
        }
    }

    /** The driver must have declared departure. A published schedule alone never puts a vehicle on the map. */
    private static final String INTERCITY = """
            SELECT l.voyage_id,l.position_at,l.position_cipher,l.key_id,l.reached_index,l.reached_at,
                   v.seats AS capacity,origin.place AS city,finish.stop_index AS last_index,finish.planned_at AS last_at,
                   (SELECT MAX(z.stop_index) FROM voyage_stop z WHERE z.gate_hash=l.gate_hash AND z.voyage_id=l.voyage_id
                     AND (z.arrived_at IS NOT NULL OR z.left_at IS NOT NULL)) AS reported,
                   r.state,r.seats,r.from_index,r.to_index,pickup.left_at,dropoff.planned_at,dropoff.place,
                   (dropoff.latitude IS NOT NULL AND dropoff.longitude IS NOT NULL) AS located
            FROM voyage_live l
            JOIN voyage v ON v.gate_hash=l.gate_hash AND v.id=l.voyage_id AND v.state='published'
            JOIN voyage_stop origin ON origin.gate_hash=l.gate_hash AND origin.voyage_id=l.voyage_id AND origin.stop_index=0
            JOIN voyage_stop finish ON finish.gate_hash=l.gate_hash AND finish.voyage_id=l.voyage_id AND finish.stop_index=(
                SELECT MAX(f.stop_index) FROM voyage_stop f WHERE f.gate_hash=l.gate_hash AND f.voyage_id=l.voyage_id)
            LEFT JOIN voyage_reservation r ON r.gate_hash=l.gate_hash AND r.voyage_id=l.voyage_id
                AND r.state IN ('boarded','confirmed') AND r.ended_at IS NULL
                AND (r.state<>'boarded' OR r.boarded_at IS NOT NULL)
                AND r.arrival_confirmed_at IS NULL AND r.arrival_declared_at IS NULL
            LEFT JOIN voyage_stop pickup ON pickup.gate_hash=r.gate_hash AND pickup.voyage_id=r.voyage_id AND pickup.stop_index=r.from_index
            LEFT JOIN voyage_stop dropoff ON dropoff.gate_hash=r.gate_hash AND dropoff.voyage_id=r.voyage_id AND dropoff.stop_index=r.to_index
            WHERE l.gate_hash=? AND l.started_at<=? AND l.ended_at IS NULL
            """;

    private void intercityCars(List<Vehicle> vehicles, String scope, Instant now) {
        class Trip {
            final String id, city;
            final int capacity;
            final Position position;
            int rides, onboard, waiting;
            Trip(ResultSet rs, String voyageId) throws SQLException {
                id = voyage.requestMac(gate, scope, voyageId).substring(0, 24);
                city = label(CameroonCities.code(rs.getString("city")));
                capacity = rs.getInt("capacity");
                position = position(rs, voyage, "waka-voyage-position-v1", voyageId, now);
            }
        }
        var trips = new HashMap<String, Trip>();
        jdbc.query(INTERCITY, rs -> {
            Integer reached = rs.getObject("reached_index", Integer.class);
            Instant reachedAt = instant(rs, "reached_at");
            int last = rs.getInt("last_index");
            if (VoyageLiveService.passedStop(reached, reachedAt, last, instant(rs, "last_at"), true, now)) return;
            String voyageId = rs.getString("voyage_id");
            Trip trip = trips.get(voyageId);
            if (trip == null) {
                trip = new Trip(rs, voyageId);
                trips.put(voyageId, trip);
            }
            String state = rs.getString("state");
            if (state == null) return;
            int from = rs.getInt("from_index"), to = rs.getInt("to_index"), reported = rs.getInt("reported");
            boolean noticed = to == last || rs.getBoolean("located") || CameroonCities.city(CameroonCities.code(rs.getString("place"))) != null;
            if (reported >= to || VoyageLiveService.passedStop(reached, reachedAt, to, instant(rs, "planned_at"), noticed, now)) return;
            if ("boarded".equals(state)) {
                trip.onboard += rs.getInt("seats");
            } else {
                // The first stop was left at departure. A later stop remains open until the driver leaves or passes it.
                if (from == 0 || rs.getObject("left_at") != null || reported > from || reached != null && reached > from) return;
                trip.waiting += rs.getInt("seats");
            }
            trip.rides++;
        }, gate, sql(now));
        for (Trip trip : trips.values()) {
            vehicles.add(new Vehicle(trip.id, "voyage", trip.city, trip.rides, trip.onboard, trip.waiting, trip.capacity, trip.position));
        }
    }

    private Position position(ResultSet rs, ProfileCrypto crypto, String purpose, String owner, Instant now) throws SQLException {
        Instant at = instant(rs, "position_at");
        if (at == null || at.isAfter(now) || at.isBefore(now.minusSeconds(60)) || !crypto.keyId().equals(rs.getString("key_id"))) return null;
        try {
            byte[] plain = crypto.decrypt(rs.getBytes("position_cipher"), ProfileCrypto.aad(purpose, gate, owner, crypto.keyId()));
            try {
                String[] pair = new String(plain, StandardCharsets.US_ASCII).split(",", -1);
                if (pair.length != 2) return null;
                GeoPoint point = new GeoPoint(new BigDecimal(pair[0]), new BigDecimal(pair[1]));
                return new Position(point.latitude().setScale(4, RoundingMode.HALF_UP),
                        point.longitude().setScale(4, RoundingMode.HALF_UP), at.toString());
            } finally { Arrays.fill(plain, (byte) 0); }
        } catch (ProfileException | IllegalArgumentException unreadable) { return null; }
    }

    private static String label(String code) {
        var city = CameroonCities.city(code);
        return city == null ? null : city.label();
    }
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static Instant instant(ResultSet rs, String column) throws SQLException {
        var time = rs.getObject(column, LocalDateTime.class);
        return time == null ? null : time.toInstant(ZoneOffset.UTC);
    }
}
