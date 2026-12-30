package com.waka.identity.admission;

import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026: « Le chauffeur validé envoie les pièces manquantes depuis son dossier, un examinateur les
 * regarde, et il continue de rouler pendant ce temps. » What an approved driver may send, and the row that waits for an
 * examiner ({@code driver_piece_review}, V85). Always called inside the caller's transaction, which has already checked
 * whose file it is; nothing here reads a session or a request.
 */
public final class PieceReviews {
    /** SENDABLE: absent, to correct, expired, or received and waiting for nobody. */
    public enum Standing { SENDABLE, STILL_VALID, UNDER_REVIEW }
    /** The latest examination of a file: "accepted" or "to_correct", with its reason. */
    record Judgement(String result, String reasonCode, Instant at) { }

    private PieceReviews() { }

    /** An accepted document still valid is never replaced: the new one, not examined yet, would cut the driver's access. */
    public static Standing document(JdbcTemplate jdbc, String gate, UUID account, String type, String vehicleKey, LocalDate today) {
        record Doc(String id, String review, LocalDate validUntil) { }
        var rows = jdbc.query("SELECT id,review_state,valid_until FROM driver_document WHERE gate_hash=? AND account_id=? AND document_type=? AND vehicle_key=? AND current_marker=1",
                (rs, n) -> new Doc(rs.getString(1), rs.getString(2), rs.getObject(3, LocalDate.class)), gate, account.toString(), type, vehicleKey);
        if (rows.isEmpty()) return Standing.SENDABLE;
        Doc doc = rows.getFirst();
        if (doc.validUntil != null && doc.validUntil.isBefore(today)) return Standing.SENDABLE;
        if ("accepted".equals(doc.review)) return Standing.STILL_VALID;
        return "received".equals(doc.review) && waiting(jdbc, gate, "document_id", doc.id) ? Standing.UNDER_REVIEW : Standing.SENDABLE;
    }

    public static Standing photo(JdbcTemplate jdbc, String gate, UUID applicationId, String view) {
        var rows = jdbc.queryForList("SELECT id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND photo_view=? AND current_marker=1",
                String.class, gate, applicationId.toString(), view);
        if (rows.isEmpty()) return Standing.SENDABLE;
        if (waiting(jdbc, gate, "photo_id", rows.getFirst())) return Standing.UNDER_REVIEW;
        Judgement last = photoJudgements(jdbc, gate, applicationId).get(rows.getFirst());
        return last != null && "accepted".equals(last.result) ? Standing.STILL_VALID : Standing.SENDABLE;
    }

    /**
     * K94: while a file sent with the essentials is examined, its driver adds what is absent, expired or to correct. What
     * the examiner may have on his screen is never replaced under his eyes.
     */
    public static Standing documentWhileExamined(JdbcTemplate jdbc, String gate, UUID account, String type, String vehicleKey, LocalDate today) {
        record Doc(String review, LocalDate validUntil) { }
        var rows = jdbc.query("SELECT review_state,valid_until FROM driver_document WHERE gate_hash=? AND account_id=? AND document_type=? AND vehicle_key=? AND current_marker=1",
                (rs, n) -> new Doc(rs.getString(1), rs.getObject(2, LocalDate.class)), gate, account.toString(), type, vehicleKey);
        if (rows.isEmpty() || "to_correct".equals(rows.getFirst().review)) return Standing.SENDABLE;
        Doc doc = rows.getFirst();
        if (doc.validUntil != null && doc.validUntil.isBefore(today)) return Standing.SENDABLE;
        return "accepted".equals(doc.review) ? Standing.STILL_VALID : Standing.UNDER_REVIEW;
    }
    public static Standing photoWhileExamined(JdbcTemplate jdbc, String gate, UUID applicationId, String view) {
        var rows = jdbc.queryForList("SELECT id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND photo_view=? AND current_marker=1",
                String.class, gate, applicationId.toString(), view);
        if (rows.isEmpty()) return Standing.SENDABLE;
        Judgement last = photoJudgements(jdbc, gate, applicationId).get(rows.getFirst());
        return last == null ? Standing.UNDER_REVIEW : "accepted".equals(last.result) ? Standing.STILL_VALID : Standing.SENDABLE;
    }

    /** A driver in a change of situation still works with this approved file while he fills in the other one. */
    public static boolean servingFile(JdbcTemplate jdbc, String gate, UUID account) {
        return !jdbc.queryForList("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=? AND serving_marker=1 AND state='approved'",
                String.class, gate, account.toString()).isEmpty();
    }

    /** Before a file is replaced by another: what waited about the old one no longer waits. */
    public static void documentReplaced(JdbcTemplate jdbc, String gate, UUID account, String type, String vehicleKey, Instant now) {
        for (String id : jdbc.queryForList("SELECT id FROM driver_document WHERE gate_hash=? AND account_id=? AND document_type=? AND vehicle_key=? AND current_marker=1",
                String.class, gate, account.toString(), type, vehicleKey)) close(jdbc, gate, "document_id", id, now);
    }
    public static void photoReplaced(JdbcTemplate jdbc, String gate, UUID applicationId, String view, Instant now) {
        for (String id : jdbc.queryForList("SELECT id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND photo_view=? AND current_marker=1",
                String.class, gate, applicationId.toString(), view)) close(jdbc, gate, "photo_id", id, now);
    }
    /** A whole file was decided with this document in it: it is no longer examined on its own. */
    static void documentJudged(JdbcTemplate jdbc, String gate, UUID documentId, Instant now) {
        close(jdbc, gate, "document_id", documentId.toString(), now);
    }

    public static void documentSent(JdbcTemplate jdbc, String gate, UUID account, UUID applicationId, String type, UUID documentId, Instant now) {
        insert(jdbc, gate, account, applicationId, type, documentId, null, now);
    }
    public static void photoSent(JdbcTemplate jdbc, String gate, UUID account, UUID applicationId, String view, UUID photoId, Instant now) {
        insert(jdbc, gate, account, applicationId, view, null, photoId, now);
    }

    /**
     * At the approval: the pieces received that nobody judged wait for an examiner too, instead of staying "received"
     * for ever; what waited about the previous file of this driver no longer does.
     */
    static void approved(JdbcTemplate jdbc, String gate, UUID account, UUID applicationId,
            List<PersistentDriverApplicationService.RequirementStatus> requirements, Map<String, UUID> photos, Collection<UUID> judged, Instant now) {
        jdbc.update("UPDATE driver_piece_review SET state='closed',waiting_marker=NULL,closed_at=? WHERE gate_hash=? AND account_id=? AND waiting_marker=1",
                sql(now), gate, account.toString());
        for (var r : requirements) {
            if (r.documentId() != null && "received".equals(r.reviewState()) && !judged.contains(r.documentId())) {
                documentSent(jdbc, gate, account, applicationId, r.code(), r.documentId(), now);
            }
        }
        Map<String, Judgement> seen = photoJudgements(jdbc, gate, applicationId);
        for (var photo : new TreeMap<>(photos).entrySet()) {
            if (!seen.containsKey(photo.getValue().toString())) photoSent(jdbc, gate, account, applicationId, photo.getKey(), photo.getValue(), now);
        }
    }

    /** The latest examination of each photo of this file, by photo: with the whole file, or on its own after the approval. */
    static Map<String, Judgement> photoJudgements(JdbcTemplate jdbc, String gate, UUID applicationId) {
        return latest(jdbc, "SELECT r.file_id,IF(r.result='acceptable','accepted','to_correct'),r.reason_code,d.decided_at FROM admission_photo_review r "
                + "JOIN admission_decision d ON d.gate_hash=r.gate_hash AND d.id=r.decision_id WHERE r.gate_hash=? AND d.application_id=? "
                + "UNION ALL SELECT photo_id,state,reason_code,decided_at FROM driver_piece_review WHERE gate_hash=? AND application_id=? "
                + "AND photo_id IS NOT NULL AND decided_at IS NOT NULL", gate, applicationId.toString());
    }
    /** Why each current document of this account was accepted or not, by document. Its state stays the one of driver_document. */
    static Map<String, Judgement> documentJudgements(JdbcTemplate jdbc, String gate, UUID account) {
        return latest(jdbc, "SELECT r.document_id,IF(r.result='acceptable','accepted','to_correct'),r.reason_code,d.decided_at FROM driver_document doc "
                + "JOIN admission_document_review r ON r.gate_hash=doc.gate_hash AND r.document_id=doc.id "
                + "JOIN admission_decision d ON d.gate_hash=r.gate_hash AND d.id=r.decision_id WHERE doc.gate_hash=? AND doc.account_id=? AND doc.current_marker=1 "
                + "UNION ALL SELECT document_id,state,reason_code,decided_at FROM driver_piece_review WHERE gate_hash=? AND account_id=? "
                + "AND document_id IS NOT NULL AND decided_at IS NOT NULL", gate, account.toString());
    }
    private static Map<String, Judgement> latest(JdbcTemplate jdbc, String sql, String gate, String owner) {
        record Line(String id, Judgement judgement) { }
        Map<String, Judgement> all = new HashMap<>();
        for (Line line : jdbc.query(sql, (rs, n) -> new Line(rs.getString(1), new Judgement(rs.getString(2), rs.getString(3),
                rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC))), gate, owner, gate, owner)) {
            all.merge(line.id, line.judgement, (known, next) -> next.at.isAfter(known.at) ? next : known);
        }
        return all;
    }

    /**
     * What still waits: the piece is the current one and nobody judged it elsewhere. A server of before this table may
     * have replaced or judged it without closing its line (return to the previous version, then back).
     */
    static final String STILL_WAITING = "r.waiting_marker=1 AND ((r.photo_id IS NOT NULL AND ph.current_marker=1) OR (d.current_marker=1 AND d.review_state='received'))";
    static final String PIECES = "driver_piece_review r LEFT JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id "
            + "LEFT JOIN vehicle_photo ph ON ph.gate_hash=r.gate_hash AND ph.id=r.photo_id ";
    /** The pieces {@link DriverPieces} lists for the examiners: open accounts still approved only. */
    static final String WAITING = PIECES + "JOIN driver_application a ON a.gate_hash=r.gate_hash AND a.id=r.application_id "
            + "JOIN identity_account acc ON acc.gate_hash=r.gate_hash AND acc.id=r.account_id "
            + "WHERE r.gate_hash=? AND " + STILL_WAITING + " AND a.state='approved' AND (a.serving_marker=1 OR a.open_marker=1) AND acc.status='ACTIVE'";
    /** The same list for the notices of the team: the piece, since when, and its driver. One value: the gate. */
    public static final String FOR_NOTICES = "SELECT r.id AS ref,r.sent_at AS since,r.account_id AS a FROM " + WAITING;

    /** What waits for an examiner for this account, by document or photo, with the moment it was sent. */
    static Map<String, Instant> waitingOf(JdbcTemplate jdbc, String gate, UUID account) {
        Map<String, Instant> result = new HashMap<>();
        jdbc.query("SELECT COALESCE(r.document_id,r.photo_id),r.sent_at FROM " + PIECES + "WHERE r.gate_hash=? AND r.account_id=? AND " + STILL_WAITING,
                (rs, n) -> result.put(rs.getString(1), rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate, account.toString());
        return result;
    }

    /**
     * Identity and licence only: the founder approved without them, then one was accepted. From then on it counts like
     * any other: expired, it blocks (« une identité ou un permis accepté puis expiré bloque toujours »). A piece refused
     * changes nothing, since he was approved without it. The acceptance is read in the decisions, never in the state of
     * the document: judged again in another file (change of situation), an expired one must not give his access back.
     */
    static Set<String> acceptedSince(JdbcTemplate jdbc, String gate, UUID account, LocalDateTime approvedAt) {
        return Set.copyOf(jdbc.queryForList("SELECT doc.document_type FROM driver_document doc JOIN driver_piece_review r ON r.gate_hash=doc.gate_hash AND r.document_id=doc.id "
                + "WHERE doc.gate_hash=? AND doc.account_id=? AND doc.vehicle_key=? AND r.state='accepted' AND r.decided_at>? "
                + "UNION SELECT doc.document_type FROM driver_document doc JOIN admission_document_review r ON r.gate_hash=doc.gate_hash AND r.document_id=doc.id "
                + "JOIN admission_decision d ON d.gate_hash=r.gate_hash AND d.id=r.decision_id "
                + "WHERE doc.gate_hash=? AND doc.account_id=? AND doc.vehicle_key=? AND r.result='acceptable' AND d.decided_at>?", String.class,
                gate, account.toString(), PersistentDriverApplicationService.PERSON_KEY, approvedAt,
                gate, account.toString(), PersistentDriverApplicationService.PERSON_KEY, approvedAt));
    }

    /** {@code column} is one of the two constants of this class, never a value received. */
    private static boolean waiting(JdbcTemplate jdbc, String gate, String column, String id) {
        return !jdbc.queryForList("SELECT id FROM driver_piece_review WHERE gate_hash=? AND " + column + "=? AND waiting_marker=1",
                String.class, gate, id).isEmpty();
    }
    private static void close(JdbcTemplate jdbc, String gate, String column, String id, Instant now) {
        jdbc.update("UPDATE driver_piece_review SET state='closed',waiting_marker=NULL,closed_at=? WHERE gate_hash=? AND " + column + "=? AND waiting_marker=1",
                sql(now), gate, id);
    }
    private static void insert(JdbcTemplate jdbc, String gate, UUID account, UUID applicationId, String code, UUID document, UUID photo, Instant now) {
        jdbc.update("INSERT INTO driver_piece_review (gate_hash,id,account_id,application_id,piece_code,document_id,photo_id,state,waiting_marker,sent_at) VALUES (?,?,?,?,?,?,?,'waiting',1,?)",
                gate, UUID.randomUUID().toString(), account.toString(), applicationId.toString(), code,
                document == null ? null : document.toString(), photo == null ? null : photo.toString(), sql(now));
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
}
