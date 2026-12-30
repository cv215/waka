package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * K99 (founder, 26 December 2026: « Prévenir sans bloquer »): the accepted papers of the car an approved driver works
 * with, and those of them that expired. Papers of a car he no longer declares do not count. Nothing here blocks anybody:
 * the driver is reminded, and the examiners (ADMISSION) see who still has to renew what. A new paper that is refused
 * renews nothing: until one is accepted, the last accepted paper counts again.
 */
public final class CarPapers {
    static final int LISTED = 100, READ = 1000;
    private static final String SAME = ".gate_hash=d.gate_hash AND %1$s.account_id=d.account_id AND %1$s.document_type=d.document_type AND %1$s.vehicle_key=d.vehicle_key";
    /**
     * Of a {@code driver_document d}: the last accepted paper of its kind for its car, with an end date, unless a newer one
     * waits to be examined. What is reminded, listed and told to the team is this, everywhere.
     */
    public static final String TO_RENEW = "d.review_state='accepted' AND d.valid_until IS NOT NULL AND (d.current_marker=1 OR EXISTS (SELECT 1 FROM driver_document c WHERE c"
            + SAME.formatted("c") + " AND c.current_marker=1 AND c.review_state='to_correct')) AND NOT EXISTS (SELECT 1 FROM driver_document n WHERE n"
            + SAME.formatted("n") + " AND n.review_state='accepted' AND n.created_at>d.created_at)";

    /** An accepted paper with an end date: valid until the end of that day, in Cameroon. */
    public record Paper(UUID documentId, String code, LocalDate validUntil) { }
    /** For the team: no account, no plate, no telephone. */
    public record Expired(UUID documentId, UUID applicationId, String category, String firstName, String brand, String model, String color,
            Integer year, String code, String document, LocalDate validUntil, boolean own) {
        @Override public String toString() { return "Expired[REDACTED]"; }
    }
    private record Car(PersistentDriverApplicationService.ApprovedCar car, String category, List<Paper> papers) { }
    private record Outcome(List<Expired> value, AdmissionException.Code refusal) { }

    private final PersistentAdminService admin;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final PersistentProfileService profiles;
    private final TransactionTemplate reading;
    private final String gate;

    /** {@code profiles} may be null: the examiner then sees no first name rather than a guess. */
    public CarPapers(PersistentSessionService sessions, PersistentAdminService admin, PersistentDriverApplicationService applications,
            JdbcTemplate jdbc, PlatformTransactionManager manager, PersistentProfileService profiles) {
        this.admin = Objects.requireNonNull(admin);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.profiles = profiles;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("CAR_PAPERS_DEPENDENCIES_MISMATCH");
        this.reading = new TransactionTemplate(manager);
        this.reading.setReadOnly(true);
        this.gate = sessions.identityGateHash();
    }

    /** The accepted papers with an end date of the car this driver works with, the first to end first; none if he is not approved. */
    public List<Paper> of(UUID account, Instant now) {
        Car car = reading.execute(status -> car(account, now));
        return car == null ? List.of() : car.papers;
    }

    /** ADMISSION: the expired papers of the drivers still approved, the oldest first, {@value #LISTED} at most. */
    public List<Expired> expired(char[] token, String client, char[] adminToken) {
        Outcome outcome = admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = session.serverTime();
            LocalDate today = LocalDate.ofInstant(now, PersistentDriverApplicationService.CAMEROON);
            List<Expired> found = new ArrayList<>();
            for (String account : jdbc.queryForList("SELECT d.account_id FROM driver_document d JOIN identity_account i ON i.gate_hash=d.gate_hash "
                    + "AND i.id=d.account_id AND i.status='ACTIVE' WHERE d.gate_hash=? AND d.vehicle_key<>? AND d.valid_until<? AND " + TO_RENEW
                    + " AND EXISTS (SELECT 1 FROM driver_application a WHERE a.gate_hash=d.gate_hash AND a.account_id=d.account_id AND a.state='approved' "
                    + "AND (a.serving_marker=1 OR a.open_marker=1))" + (context.allows(AdminFunction.HABILITATIONS) ? "" : FounderShield.outside("d.gate_hash", "d.account_id"))
                    + " GROUP BY d.account_id ORDER BY MIN(d.valid_until),d.account_id LIMIT " + READ, String.class,
                    gate, PersistentDriverApplicationService.PERSON_KEY, today)) {
                if (found.size() >= LISTED) break;
                UUID driver = UUID.fromString(account);
                Car car;
                try { car = car(driver, now); }
                catch (DataAccessException down) { throw down; }
                catch (RuntimeException unreadable) { continue; } // one file that cannot be read never hides the others
                if (car == null) continue;
                var f = car.car.fields();
                for (Paper paper : car.papers) {
                    if (!paper.validUntil.isBefore(today)) continue;
                    found.add(new Expired(paper.documentId, car.car.applicationId(), car.category, DriverPieces.firstName(profiles, driver),
                            f.brand(), f.model(), f.color(), f.year(), paper.code, applications.requirement(paper.code).documentFor(car.category),
                            paper.validUntil, driver.equals(context.accountId())));
                }
            }
            found.sort(Comparator.comparing(Expired::validUntil).thenComparing(Expired::documentId));
            return new Outcome(List.copyOf(found.subList(0, Math.min(LISTED, found.size()))), null);
        }, code -> new Outcome(null, refusal(code)));
        if (outcome.refusal != null) throw new AdmissionException(outcome.refusal);
        return outcome.value;
    }

    private Car car(UUID account, Instant now) {
        var car = applications.approvedCarForReading(account, now);
        String key = car == null ? null : applications.vehicleKeyOf(account, car.fields());
        if (key == null) return null;
        String category = jdbc.queryForObject("SELECT requested_category FROM driver_application WHERE gate_hash=? AND id=?", String.class,
                gate, car.applicationId().toString());
        List<Paper> papers = jdbc.query("SELECT d.id,d.document_type,d.valid_until FROM driver_document d WHERE d.gate_hash=? AND d.account_id=? AND d.vehicle_key=? AND "
                + TO_RENEW + " ORDER BY d.valid_until,d.document_type",
                (rs, n) -> new Paper(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getObject(3, LocalDate.class)),
                gate, account.toString(), key);
        return new Car(car, category, papers.stream().filter(paper -> {
            var requirement = applications.requirement(paper.code);
            return requirement != null && requirement.scope() == DocumentCatalog.Scope.VEHICLE && requirement.appliesTo(category, car.fields().usageRight());
        }).toList());
    }

    private static AdmissionException.Code refusal(AdminException.Code code) {
        return switch (code) {
            case NOT_AUTHORIZED -> AdmissionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> AdmissionException.Code.INVALID_ADMIN_SESSION;
            default -> AdmissionException.Code.SERVICE_UNAVAILABLE;
        };
    }
    @Override public String toString() { return "CarPapers[REDACTED]"; }
}
