package com.waka.drivers;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 11 December 2026: « permet aux services d'ajouter le nombre de place d'un véhicule mais c'est éligible que pour
 * les transport transville ». Answers to the questions that followed: up to 30 passenger seats; set by the examiners
 * (ADMISSION: examiner, deputy administrator, founder); a client still books five seats at most at once.
 * <ul>
 *   <li>City rides never change: three shared seats at most, a VIP group of four, since 30 December 2026, within the seats of the approved file (R01).</li>
 *   <li>For voyages, an examiner sets the passenger seats of an approved driver's current car, from 6 to the authorized
 *   capacity of the car minus the driver (as declared and checked on the registration certificate at approval), and never
 *   above 30. Removing it brings the driver back to the seats of his approved file.</li>
 *   <li>The number follows the car: a driver who changes car is back to the seats of his file until an examiner sets them
 *   again. Never the examiner's own file. Each change is written to the audit journal.</li>
 * </ul>
 * Every operation runs inside the authenticated session's transaction, refusals as values; the time is the server's.
 */
public final class VoyageSeatsService {
    /** The most passenger seats a voyage may offer, and the fewest an examiner sets (five and fewer: the approved file). */
    public static final int MAX_SEATS = 30, MIN_SET = 6;
    /** A car able to carry more than five passengers: seven occupants at least, driver included. */
    static final int MIN_TOTAL_CAPACITY = MIN_SET + 1;
    /** Approved files read for the page at most, the most recently changed first. */
    static final int SCANNED = 500;

    /**
     * One approved car able to carry more than five passengers, with what the examiner needs (no plate, no account).
     * {@code cityPassengers}: the seats of the approved file (city rides, and voyages when nothing is set);
     * {@code voyageSeats}: the seats set for voyages, or null; {@code maxVoyageSeats}: the most that can be set.
     */
    public record Item(UUID applicationId, String firstName, String brand, String model, Integer year, String color,
            int authorizedTotalCapacity, Integer cityPassengers, Integer voyageSeats, int maxVoyageSeats, Instant setAt) {
        @Override public String toString() { return "VoyageSeatsItem[REDACTED]"; }
    }
    /** What the driver's app needs to offer the right choice: the most seats his next voyage may offer. */
    public record DriverSeats(int maxSeats, boolean setByExaminer) { }
    private record Out<T>(T value, VoyageSeatsException.Code refusal) {
        Out(T value) { this(value, null); }
        Out(VoyageSeatsException.Code refusal) { this(null, refusal); }
    }
    private record Car(UUID applicationId, VehicleFields fields, String key) {
        @Override public String toString() { return "Car[REDACTED]"; }
    }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final String gate;

    /** {@code profiles} may be null: the examiner then sees no first name rather than a guess. */
    public VoyageSeatsService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentAdminService admin, PersistentProfileService profiles) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        this.admin = Objects.requireNonNull(admin);
        this.profiles = profiles;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("VOYAGE_SEATS_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /**
     * The passenger seats a voyage of {@code driver} may offer with his current car ({@code fields}): the number set by an
     * examiner for this very car while it still fits the car's authorized capacity, otherwise the seats of the approved
     * file ({@code fileSeats}, null when unknown). Called inside the caller's transaction (the voyage service).
     */
    public static Integer voyageSeats(JdbcTemplate jdbc, String gate, UUID driver, String vehicleKey, VehicleFields fields, Integer fileSeats) {
        Integer set = applicable(setSeats(jdbc, gate, driver, vehicleKey), fields);
        return set != null ? set : fileSeats;
    }

    /** A number set earlier counts only while it fits the capacity on the current file (second review, 11 December). */
    private static Integer applicable(Integer set, VehicleFields fields) {
        return set == null || set > maxFor(fields) ? null : set;
    }

    /** The approved driver's own maximum, for the choice offered when publishing a voyage. */
    public DriverSeats driverSeats(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            var basis = applications.accessBasisLocked(session.accountId(), now);
            if (basis == null || !"approved".equals(basis.state()) || basis.offeredSeats() == null) {
                return new Out<DriverSeats>(VoyageSeatsException.Code.DRIVER_NOT_ALLOWED);
            }
            VehicleFields fields = applications.vehicleLocked(session.accountId(), now);
            Integer set = applicable(setSeats(jdbc, gate, session.accountId(), applications.vehicleKeyOf(session.accountId(), fields)), fields);
            return new Out<>(new DriverSeats(set != null ? set : basis.offeredSeats(), set != null));
        }));
    }

    /**
     * ADMISSION: the approved cars able to carry more than five passengers (seven occupants or more on the approved file),
     * of open accounts, never the agent's own, the most recently changed first.
     */
    public List<Item> list(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = micros(session.serverTime());
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            var accounts = jdbc.query("SELECT a.account_id FROM driver_application a WHERE a.gate_hash=? AND a.state='approved' "
                    + "AND (a.serving_marker=1 OR a.open_marker=1)" + (founder ? "" : " AND a.account_id<>?" + FounderShield.outside("a.gate_hash", "a.account_id"))
                    + " AND EXISTS (SELECT 1 FROM identity_account acc "
                    + "WHERE acc.gate_hash=a.gate_hash AND acc.id=a.account_id AND acc.status='ACTIVE') ORDER BY a.updated_at DESC,a.id LIMIT " + SCANNED,
                    (rs, n) -> UUID.fromString(rs.getString(1)), founder ? new Object[] { gate } : new Object[] { gate, context.accountId().toString() });
            List<Item> items = new ArrayList<>();
            for (UUID account : accounts.stream().distinct().toList()) {
                // A read without locks: showing the page never blocks the drivers it lists (a change locks and checks again).
                Car car = carForReading(account, now);
                if (car == null || car.fields().authorizedTotalCapacity() == null || car.fields().authorizedTotalCapacity() < MIN_TOTAL_CAPACITY) continue;
                items.add(item(account, car));
            }
            return new Out<>(List.copyOf(items));
        }, code -> new Out<List<Item>>(adminRefusal(code))));
    }

    /**
     * ADMISSION: sets the voyage seats of the approved file's current car to {@code seats} (6 to its maximum), or removes
     * them ({@code seats} null: back to the seats of the file). Setting the same number again changes nothing.
     */
    public Item set(char[] token, String client, char[] adminToken, UUID applicationId, Integer seats) {
        if (applicationId == null || (seats != null && (seats < MIN_SET || seats > MAX_SEATS))) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = micros(session.serverTime());
            String agent = context.accountId().toString();
            var owner = jdbc.queryForList("SELECT account_id FROM driver_application WHERE gate_hash=? AND id=?", String.class,
                    gate, applicationId.toString());
            // The founder alone sets his own, as he alone decides his own file (16 and 30 December 2026).
            if (owner.isEmpty() || (owner.getFirst().equals(agent) && !context.allows(AdminFunction.HABILITATIONS))
                    || FounderShield.covers(jdbc, gate, owner.getFirst(), context)) return new Out<Item>(VoyageSeatsException.Code.NOT_FOUND);
            UUID account = UUID.fromString(owner.getFirst());
            // The account row first, then the file: the same order as the driver's own operations.
            if (jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, account.toString()).isEmpty()) {
                return new Out<Item>(VoyageSeatsException.Code.NOT_FOUND);
            }
            Car car = car(account, now);
            // Only the file the driver works with: an older or replaced file is not his car any more.
            if (car == null || !car.applicationId().equals(applicationId)) return new Out<Item>(VoyageSeatsException.Code.NOT_FOUND);
            int max = maxFor(car.fields());
            if (seats != null && (max < MIN_SET || seats > max)) return new Out<Item>(VoyageSeatsException.Code.TOO_MANY_SEATS);
            Integer before = setSeats(jdbc, gate, account, car.key());
            if (Objects.equals(before, seats)) return new Out<>(item(account, car));
            if (seats == null) {
                jdbc.update("DELETE FROM voyage_vehicle_seats WHERE gate_hash=? AND account_id=? AND vehicle_key=?", gate, account.toString(), car.key());
            } else {
                jdbc.update("INSERT INTO voyage_vehicle_seats (gate_hash,account_id,vehicle_key,seats,set_by,set_at) VALUES (?,?,?,?,?,?) AS fresh "
                        + "ON DUPLICATE KEY UPDATE seats=fresh.seats,set_by=fresh.set_by,set_at=fresh.set_at",
                        gate, account.toString(), car.key(), seats, agent, sql(now));
            }
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), "VOYAGE_SEATS_CHANGE", agent, "ADMISSION", "driver_application", applicationId.toString(),
                    seats == null ? "SEATS_REMOVED" : "SEATS_" + seats, seats == null ? "REMOVED" : "SET", context.adminSessionId().toString());
            return new Out<>(item(account, car));
        }, code -> new Out<Item>(adminRefusal(code))));
    }

    // ---- Internals ----

    /** The most seats an examiner may set for this car: its authorized occupants minus the driver, never above 30. */
    static int maxFor(VehicleFields fields) {
        Integer total = fields == null ? null : fields.authorizedTotalCapacity();
        return total == null ? 0 : Math.min(MAX_SEATS, total - 1);
    }

    private static Integer setSeats(JdbcTemplate jdbc, String gate, UUID driver, String vehicleKey) {
        if (driver == null || vehicleKey == null) return null;
        var rows = jdbc.query("SELECT seats FROM voyage_vehicle_seats WHERE gate_hash=? AND account_id=? AND vehicle_key=?",
                (rs, n) -> rs.getInt(1), gate, driver.toString(), vehicleKey);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private Item item(UUID account, Car car) {
        VehicleFields f = car.fields();
        var row = jdbc.query("SELECT seats,set_at FROM voyage_vehicle_seats WHERE gate_hash=? AND account_id=? AND vehicle_key=?",
                (rs, n) -> new Object[] { rs.getInt(1), instant(rs.getObject(2, LocalDateTime.class)) }, gate, account.toString(), car.key());
        return new Item(car.applicationId(), firstName(account), f.brand(), f.model(), f.year(), f.color(),
                f.authorizedTotalCapacity() == null ? 0 : f.authorizedTotalCapacity(), f.offeredPassengerSeats(),
                row.isEmpty() ? null : applicable((Integer) row.getFirst()[0], f), maxFor(f),
                row.isEmpty() || applicable((Integer) row.getFirst()[0], f) == null ? null : (Instant) row.getFirst()[1]);
    }

    private Car car(UUID account, Instant now) {
        var basis = applications.accessBasisLocked(account, now);
        if (basis == null || !"approved".equals(basis.state())) return null;
        VehicleFields fields = applications.vehicleLocked(account, now);
        String key = applications.vehicleKeyOf(account, fields);
        return key == null ? null : new Car(basis.applicationId(), fields, key);
    }

    private Car carForReading(UUID account, Instant now) {
        var approved = applications.approvedCarForReading(account, now);
        if (approved == null) return null;
        String key = applications.vehicleKeyOf(account, approved.fields());
        return key == null ? null : new Car(approved.applicationId(), approved.fields(), key);
    }

    private String firstName(UUID account) {
        String name = profiles == null ? null : profiles.displayNameLocked(account);
        return name == null || name.isBlank() ? null : name.trim().split("\\s+")[0];
    }

    private static VoyageSeatsException.Code adminRefusal(AdminException.Code code) {
        return switch (code) {
            case NOT_AUTHORIZED -> VoyageSeatsException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> VoyageSeatsException.Code.INVALID_ADMIN_SESSION;
            default -> VoyageSeatsException.Code.SERVICE_UNAVAILABLE;
        };
    }
    private static VoyageSeatsException invalid() { return new VoyageSeatsException(VoyageSeatsException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant instant) { return instant.truncatedTo(ChronoUnit.MICROS); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> outcome) {
        if (outcome.refusal() != null) throw new VoyageSeatsException(outcome.refusal());
        return outcome.value();
    }
    @Override public String toString() { return "VoyageSeatsService[REDACTED]"; }
}
