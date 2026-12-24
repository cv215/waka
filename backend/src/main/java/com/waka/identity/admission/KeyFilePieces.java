package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Stream;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * K90 (founder, 24 December 2026: « la relance doit comporter les pieces les plus importante dans l'imediat et permet aux
 * admin de definir les pieces les plus importante de facon libre dans l'admin »): the pieces the daily reminder names
 * first, in the order chosen. It changes the reminder's words only, never what a file needs to be sent or approved.
 * Every examiner reads the list; the founder, the deputy and the chief examiner change it (his own answer), each change
 * kept with its author and written to the journal.
 */
public final class KeyFilePieces {
    /** The six photos of the car, chosen and named as one piece. */
    public static final String VEHICLE_PHOTOS = "VEHICLE_PHOTOS";
    /** Everything that can be chosen: the documents in force, the identity video, the photos. */
    public static final List<String> KNOWN = Stream.concat(DocumentCatalog.CURRENT.stream().map(DocumentCatalog.Requirement::code),
            Stream.of(PersistentDriverApplicationService.IDENTITY_VIDEO, VEHICLE_PHOTOS)).toList();
    public static final List<String> DEFAULT = List.of("IDENTITY", "DRIVING_LICENCE", PersistentDriverApplicationService.IDENTITY_VIDEO);

    /** @param updatedBy a post (« Fondateur »...), never an address; null with {@code updatedAt} until a change */
    public record View(List<String> pieces, List<String> known, boolean mayChange, Instant updatedAt, String updatedBy) { }
    private record Out<T>(T value, AdmissionException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final AdmissionCrypto crypto;
    private final String gate;
    private final TransactionTemplate reading;

    public KeyFilePieces(PersistentAdminService admin, AdminTeam team, PersistentDriverApplicationService applications, JdbcTemplate jdbc,
            DataSourceTransactionManager manager, AdmissionCrypto crypto, String gate) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.gate = Objects.requireNonNull(gate);
        // Read only: reminding somebody never locks the file they are filling in.
        reading = new TransactionTemplate(manager);
        reading.setReadOnly(true);
        reading.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        reading.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    public View settings(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION,
                (session, context) -> new Out<>(view(mayChange(context)), null), KeyFilePieces::refused));
    }

    /** The whole list, in order; empty: the reminder names no piece. The rights are checked before the list itself. */
    public View change(char[] token, String client, char[] adminToken, UUID key, List<String> pieces) {
        if (key == null || pieces == null) throw new AdmissionException(AdmissionException.Code.INVALID_REQUEST);
        List<String> wanted = List.copyOf(pieces);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            if (!mayChange(context)) return new Out<View>(null, AdmissionException.Code.NOT_AUTHORIZED);
            if (!KNOWN.containsAll(wanted) || new HashSet<>(wanted).size() != wanted.size()) {
                return new Out<View>(null, AdmissionException.Code.INVALID_REQUEST);
            }
            String actor = context.accountId().toString(), list = String.join(",", wanted);
            String request = crypto.mac("key-file-pieces-request-v1", actor, key.toString());
            String payload = crypto.mac("key-file-pieces-payload-v1", actor, list);
            var previous = jdbc.query("SELECT payload_mac FROM key_file_piece_setting_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                return AdmissionCrypto.equal(previous.getFirst(), payload) ? new Out<>(view(true), null)
                        : new Out<View>(null, AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
            }
            LocalDateTime now = LocalDateTime.ofInstant(session.serverTime().truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC);
            String change = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO key_file_piece_setting (gate_hash,pieces,updated_at,updated_by) VALUES (?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE pieces=VALUES(pieces),updated_at=VALUES(updated_at),updated_by=VALUES(updated_by)", gate, list, now, actor);
            jdbc.update("INSERT INTO key_file_piece_setting_change (gate_hash,id,pieces,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?)",
                    gate, change, list, now, actor, request, payload);
            // The journal keeps who and when, and points to the change, which carries the list itself.
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                    + "VALUES (?,?,?,?,?,?,?,?,?)", now, "KEY_FILE_PIECES_CHANGED", actor, context.allows(AdminFunction.HABILITATIONS) ? "HABILITATIONS" : "ADMISSION",
                    "key_file_piece_setting", change, "PIECES_" + wanted.size(), "APPLIED", context.adminSessionId().toString());
            return new Out<>(view(true), null);
        }, KeyFilePieces::refused));
    }

    /** The chosen pieces this person has still to send, in the order chosen; empty without an open file. For the reminder. */
    public List<String> toSend(UUID candidate, Instant now) {
        return reading.execute(status -> {
            List<String> chosen = current();
            if (chosen.isEmpty()) return List.of();
            Set<String> missing = applications.piecesToSend(candidate, now);
            return chosen.stream().filter(missing::contains).toList();
        });
    }

    private List<String> current() {
        var rows = jdbc.query("SELECT pieces FROM key_file_piece_setting WHERE gate_hash=?", (rs, n) -> list(rs.getString(1)), gate);
        return rows.isEmpty() ? DEFAULT : rows.getFirst();
    }
    /** A piece no longer in the catalogue disappears by itself. */
    private static List<String> list(String stored) { return Stream.of(stored.split(",")).filter(KNOWN::contains).toList(); }

    private boolean mayChange(PersistentAdminService.AdminContext context) {
        return ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.EXAMINER;
    }
    private View view(boolean mayChange) {
        record Row(List<String> pieces, Instant at, String by) { }
        var rows = jdbc.query("SELECT pieces,updated_at,updated_by FROM key_file_piece_setting WHERE gate_hash=?", (rs, n) -> new Row(list(rs.getString(1)),
                rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(3)), gate);
        if (rows.isEmpty()) return new View(DEFAULT, KNOWN, mayChange, null, null);
        Row row = rows.getFirst();
        return new View(row.pieces, KNOWN, mayChange, row.at, team.postLabels(List.of(row.by)).getOrDefault(row.by, "Ancien membre"));
    }

    private static Out<View> refused(AdminException.Code code) {
        return new Out<>(null, switch (code) {
            case NOT_AUTHORIZED -> AdmissionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> AdmissionException.Code.INVALID_ADMIN_SESSION;
            default -> AdmissionException.Code.SERVICE_UNAVAILABLE;
        });
    }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdmissionException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "KeyFilePieces[REDACTED]"; }
}
