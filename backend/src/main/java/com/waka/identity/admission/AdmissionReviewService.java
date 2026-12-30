package com.waka.identity.admission;

import com.fasterxml.jackson.annotation.JsonIgnore;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * 06.08.a: an ADMISSION agent examines submitted files (vehicle and six photos) and records an
 * append-only, reasoned decision. Approval stays unavailable until document requirements are
 * qualified. Authorization and effect share one transaction. Not assembled by default.
 */
public final class AdmissionReviewService {
    public static final List<String> VIEWS = List.of("PH01", "PH02", "PH03", "PH04", "PH05", "PH06");
    public record WorkItem(UUID applicationId, String requestedCategory, long version, Instant submittedAt) { }
    public record PhotoRef(String view, UUID fileId) { }
    public record PhotoReview(String view, UUID fileId, String result, String reasonCode) { }
    /**
     * {@code documentType} is filled by the server from the catalogue; it is ignored on input. {@code endDate} is only
     * received, with an accepted identity document or licence ({@link EndDate}); it never appears in an answer.
     */
    public record DocumentReview(UUID documentId, String documentType, String result, String reasonCode, @JsonIgnore EndDate endDate) {
        public DocumentReview(UUID documentId, String documentType, String result, String reasonCode) {
            this(documentId, documentType, result, reasonCode, null);
        }
    }
    /** Catalogue v2: approval without this vehicle document, with a traced reason; never identity or licence. */
    public record Waiver(String code, String reasonCode) { }
    public record Decision(UUID decisionId, UUID applicationId, long examinedVersion, String action, String reasonCode,
            String details, List<PhotoReview> photoReviews, List<DocumentReview> documentReviews, List<Waiver> waivers, Instant decidedAt,
            boolean idempotentReplay) {
        @Override public String toString() { return "Decision[REDACTED]"; }
    }
    public record Detail(PersistentDriverApplicationService.ApplicationView application, Instant submittedAt,
            List<PhotoRef> photos, List<PersistentDriverApplicationService.RequirementStatus> requirements,
            List<Decision> decisions, List<PersistentDriverApplicationService.Declaration> declarations,
            com.waka.identity.files.IdentityVideoService.ForFile identityVideo, String approvalLevel, boolean own) {
        @Override public String toString() { return "AdmissionDetail[REDACTED]"; }
    }
    /** K82: the candidate's latest file, refused, as he reads it; {@code details} is the examiner's explanation, for the screen only. */
    public record Refusal(UUID applicationId, String requestedCategory, String reasonCode, String details, Instant decidedAt) {
        @Override public String toString() { return "Refusal[REDACTED]"; }
    }
    /** How long a driver who kept his approved profile still reads that his change of situation was refused. */
    static final java.time.Duration CHANGE_REFUSAL_SHOWN = java.time.Duration.ofDays(30);
    private record Out<T>(T value, AdmissionException.Code refusal) { }
    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final AdmissionCrypto crypto;
    private final String gate;
    private volatile java.util.function.BiConsumer<UUID, String> decided = (candidate, action) -> { };

    public AdmissionReviewService(PersistentSessionService sessions, PersistentAdminService admin,
            PersistentDriverApplicationService applications, JdbcTemplate jdbc, AdmissionCrypto crypto) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("REVIEW_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /** K82: who tells the candidate (his account, the action), once the decision is kept; never for the same decision sent again. */
    public void useDecisionAlerts(java.util.function.BiConsumer<UUID, String> alerts) { decided = Objects.requireNonNull(alerts); }

    /** A37 limited to admission: submitted files waiting for a decision, never the agent's own (except the founder's); the first page. */
    public List<WorkItem> workItems(char[] token, String client, char[] adminToken) {
        return workItems(token, client, adminToken, null).items();
    }

    /**
     * The same, a page at a time (founder, 13 December 2026: more than a million files): oldest first, read along the
     * queue index from {@code cursor}, the one the previous page gave, or from the start when null.
     */
    public DriverWithdrawals.Page<WorkItem> workItems(char[] token, String client, char[] adminToken, String cursor) {
        Object[] after = DriverWithdrawals.cursor(cursor);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            List<Object> args = new ArrayList<>(List.of(gate));
            String from = "";
            // Founder, 16 December 2026 (« fais moi voir mon propre dossier », « Voir et valider, moi seul »).
            if (ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.FOUNDER) {
                // Nor the founder's, his alone (30 December 2026, « juste qu'il peut pas me toucher »).
                from = " AND account_id<>?" + FounderShield.outside("driver_application.gate_hash", "driver_application.account_id");
                args.add(context.accountId().toString());
            }
            if (after != null) { from += " AND (submitted_at>? OR (submitted_at=? AND id>?))"; args.add(after[0]); args.add(after[0]); args.add(after[1]); }
            var rows = jdbc.query("SELECT id,requested_category,version,submitted_at FROM driver_application WHERE gate_hash=? AND state='submitted'"
                    + from + " ORDER BY submitted_at,id LIMIT " + (DriverWithdrawals.PAGE + 1),
                    (rs, n) -> new WorkItem(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getLong(3),
                            instant(rs.getObject(4, LocalDateTime.class))), args.toArray());
            return new Out<>(DriverWithdrawals.page(rows, WorkItem::submittedAt, WorkItem::applicationId), null);
        }, AdmissionReviewService::refusedByAdmin));
    }

    /**
     * The exact submitted version with its current photos and decision history. A file started but never sent
     * ({@code submittedAt} null) is read by the founder alone (24 December 2026: « je n'arrive pas à avoir la main sur
     * certains fichiers »); nobody decides it before its sending.
     */
    public Detail detail(char[] token, String client, char[] adminToken, UUID applicationId) {
        if (applicationId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            var examined = applications.examinedLocked(applicationId, session.serverTime());
            if (examined == null) return new Out<Detail>(null, AdmissionException.Code.NOT_FOUND);
            var level = ExaminerLevel.of(jdbc, gate, context);
            if (examined.submittedAt() == null && level != ExaminerLevel.FOUNDER) return new Out<Detail>(null, AdmissionException.Code.NOT_FOUND);
            if (FounderShield.covers(jdbc, gate, examined.candidate().toString(), context)) return new Out<Detail>(null, AdmissionException.Code.NOT_FOUND);
            boolean own = examined.candidate().equals(context.accountId());
            if (own && level != ExaminerLevel.FOUNDER) return new Out<Detail>(null, AdmissionException.Code.CONFLICT_OF_INTEREST);
            List<PhotoRef> photos = currentPhotos(applicationId).entrySet().stream()
                    .map(e -> new PhotoRef(e.getKey(), e.getValue())).sorted((a, b) -> a.view.compareTo(b.view)).toList();
            return new Out<>(new Detail(examined.view(), examined.submittedAt(), photos,
                    applications.requirementsLocked(examined.candidate(), applicationId, session.serverTime()),
                    decisions(applicationId), applications.declarationsLocked(examined.candidate(), applicationId, session.serverTime()),
                    com.waka.identity.files.IdentityVideoService.forFile(jdbc, gate, examined.candidate()),
                    // K97: with the minimum received, an ordinary examiner's page asks no reason for what comes later either.
                    (level == ExaminerLevel.EXAMINER && minimumReceived(examined, applicationId, session.serverTime()) ? ExaminerLevel.CHIEF : level).wire(),
                    own), null);
        }, AdmissionReviewService::refusedByAdmin));
    }

    /**
     * A38. request_correction targets only the pieces marked to_correct; refuse closes the file; approve
     * requires that every applicable requirement is ESTABLISHED, every document accepted and valid
     * (earlier or in this decision) unless waived, the eight vehicle fields complete, all six photos acceptable and the
     * person's identity video accepted (founder, 6 December 2026). Since 16 December 2026 the founder approves any file
     * and the chief examiner or the deputy any file with identity and licence accepted, without a reason: what was
     * missing is recorded by the server ({@link ExaminerLevel}). Since 26 December 2026 (K97) every other examiner needs
     * what is asked before the sending ({@link DriverFileSteps}), and nothing more: the rest is recorded the same way.
     */
    public Decision decide(char[] token, String client, char[] adminToken, UUID applicationId, UUID key,
            long expectedVersion, String action, String reasonCode, String details, List<PhotoReview> reviews,
            List<DocumentReview> documents) {
        return decide(token, client, adminToken, applicationId, key, expectedVersion, action, reasonCode, details, reviews,
                documents, List.of());
    }

    /** Same, with waivers: only with approve, one per vehicle document, each with its reason code. */
    public Decision decide(char[] token, String client, char[] adminToken, UUID applicationId, UUID key,
            long expectedVersion, String action, String reasonCode, String details, List<PhotoReview> reviews,
            List<DocumentReview> documents, List<Waiver> waiverList) {
        if (applicationId == null || key == null || expectedVersion < 1) throw invalid();
        if (!"request_correction".equals(action) && !"refuse".equals(action) && !"approve".equals(action)) throw invalid();
        if (reasonCode == null || !reasonCode.matches("[A-Z][A-Z0-9_]{2,47}") || ExaminerLevel.reserved(reasonCode)) throw invalid();
        String text = details(details);
        List<PhotoReview> photoReviews = reviews == null ? List.of() : List.copyOf(reviews);
        List<DocumentReview> documentReviews = documents == null ? List.of() : List.copyOf(documents);
        List<Waiver> waivers = waiverList == null ? List.of() : List.copyOf(waiverList);
        if (!waivers.isEmpty() && !"approve".equals(action)) throw invalid();
        var waivedCodes = new HashSet<String>();
        for (Waiver waiver : waivers) {
            if (waiver == null || waiver.code == null || !waiver.code.matches("[A-Z][A-Z0-9_]{2,39}") || !waivedCodes.add(waiver.code)
                    || waiver.reasonCode == null || !waiver.reasonCode.matches("[A-Z][A-Z0-9_]{2,47}")) throw invalid();
        }
        var seen = new HashSet<String>();
        for (PhotoReview review : photoReviews) {
            if (review == null || !VIEWS.contains(review.view) || review.fileId == null || !seen.add(review.view)
                    || invalidResult(review.result, review.reasonCode)) throw invalid();
        }
        for (DocumentReview review : documentReviews) {
            if (review == null || review.documentId == null || !seen.add(review.documentId.toString())
                    || invalidResult(review.result, review.reasonCode)) throw invalid();
        }
        var candidate = new java.util.concurrent.atomic.AtomicReference<UUID>();
        Decision made = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            String agent = context.accountId().toString();
            String request = crypto.mac("admission-decision-request-v1", agent, applicationId.toString(), key.toString());
            // Without waivers the payload stays the v2 one, so earlier decisions are still found on replay.
            String payload = waivers.isEmpty()
                    ? crypto.mac("admission-decision-payload-v2", agent, applicationId.toString(), Long.toString(expectedVersion),
                            action, reasonCode, text == null ? "" : text, canonical(photoReviews), canonicalDocuments(documentReviews))
                    : crypto.mac("admission-decision-payload-v3", agent, applicationId.toString(), Long.toString(expectedVersion),
                            action, reasonCode, text == null ? "" : text, canonical(photoReviews), canonicalDocuments(documentReviews),
                            canonicalWaivers(waivers));
            var previous = jdbc.query("SELECT id,payload_mac FROM admission_decision WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!AdmissionCrypto.equal(previous.getFirst()[1], payload)) return new Out<Decision>(null, AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
                Decision original = decision(UUID.fromString(previous.getFirst()[0]));
                return new Out<>(withReplay(original), null);
            }
            Instant now = session.serverTime();
            var examined = applications.examinedLocked(applicationId, now);
            if (examined == null || examined.submittedAt() == null) return new Out<Decision>(null, AdmissionException.Code.NOT_FOUND);
            var level = ExaminerLevel.of(jdbc, gate, context);
            if (FounderShield.covers(jdbc, gate, examined.candidate().toString(), context)) return new Out<Decision>(null, AdmissionException.Code.NOT_FOUND);
            boolean own = examined.candidate().equals(context.accountId()), incomplete = false;
            if (own && level != ExaminerLevel.FOUNDER) return new Out<Decision>(null, AdmissionException.Code.CONFLICT_OF_INTEREST);
            candidate.set(examined.candidate());
            List<Waiver> applied = new ArrayList<>(waivers);
            String recorded = reasonCode;
            Map<String, UUID> current = currentPhotos(applicationId);
            for (PhotoReview review : photoReviews) {
                if (!review.fileId.equals(current.get(review.view))) return new Out<Decision>(null, AdmissionException.Code.VERSION_CONFLICT);
            }
            var requirements = applications.requirementsLocked(examined.candidate(), applicationId, now);
            Map<UUID, String> currentDocuments = new java.util.HashMap<>();
            for (var requirement : requirements) if (requirement.documentId() != null) currentDocuments.put(requirement.documentId(), requirement.code());
            for (DocumentReview review : documentReviews) {
                if (!currentDocuments.containsKey(review.documentId)) return new Out<Decision>(null, AdmissionException.Code.VERSION_CONFLICT);
                var refusal = EndDate.refusal(applications.requirement(currentDocuments.get(review.documentId)), "acceptable".equals(review.result),
                        review.endDate, LocalDate.ofInstant(now, PersistentDriverApplicationService.CAMEROON));
                if (refusal != null) return new Out<Decision>(null, refusal);
            }
            if ("approve".equals(action)) {
                // A requirement still to be confirmed is never satisfied: no approval while one applies.
                if (requirements.stream().anyMatch(r -> !"established".equals(r.status()))) {
                    return new Out<Decision>(null, AdmissionException.Code.APPROVAL_NOT_AVAILABLE);
                }
                boolean photosAcceptable = photoReviews.size() == VIEWS.size()
                        && photoReviews.stream().allMatch(r -> "acceptable".equals(r.result));
                // A waiver must name an applicable vehicle document; identity and licence are never waived.
                for (String code : waivedCodes) {
                    var waived = applications.requirement(code);
                    if (waived == null || !waived.waivable() || requirements.stream().noneMatch(r -> r.code().equals(code))) {
                        return new Out<Decision>(null, AdmissionException.Code.INVALID_REQUEST);
                    }
                }
                boolean documentsAcceptable = documentReviews.stream().allMatch(r -> "acceptable".equals(r.result))
                        && requirements.stream().allMatch(r -> waivedCodes.contains(r.code()) || covered(r, documentReviews));
                boolean everything = photosAcceptable && documentsAcceptable && examined.view().missingVehicleFields().isEmpty();
                // Founder, 6 December 2026: the identity video is required in a driver's file, examined on its own.
                boolean video = com.waka.identity.files.IdentityVideoService.accepted(jdbc, gate, examined.candidate());
                if (level == ExaminerLevel.EXAMINER) {
                    var refusal = belowMinimum(examined, applicationId, photoReviews, documentReviews, requirements, waivedCodes);
                    if (refusal != null) return new Out<Decision>(null, refusal);
                }
                incomplete = !everything || !video;
                var person = new HashSet<String>();
                for (var r : requirements) {
                    if (waivedCodes.contains(r.code()) || covered(r, documentReviews)) continue;
                    if (applications.requirement(r.code()).waivable()) applied.add(new Waiver(r.code(), ExaminerLevel.WAIVER_REASON));
                    else person.add(r.code());
                }
                // The right of use may be completed after the approval: its document was waived with the rest.
                if (examined.view().vehicleFields().usageRight() == null) {
                    for (var r : applications.requirementsOfAuthorizedUse(examined.view().requestedCategory())) {
                        if (!waivedCodes.contains(r.code())) applied.add(new Waiver(r.code(), ExaminerLevel.WAIVER_REASON));
                    }
                }
                // Founder, 16 December 2026: the others need « au moins la pièce d'identité et le permis ».
                if (!person.isEmpty() && level != ExaminerLevel.FOUNDER) return new Out<Decision>(null, AdmissionException.Code.INCOMPLETE);
                if (!person.isEmpty()) recorded = ExaminerLevel.reasonWithout(person);
            }
            String target = switch (action) { case "refuse" -> "refused"; case "approve" -> "approved"; default -> "correction_requested"; };
            long next = applications.decideLocked(examined.candidate(), applicationId, expectedVersion, target, now);
            if (next < 0) return new Out<Decision>(null, AdmissionException.Code.VERSION_CONFLICT);
            UUID id = UUID.randomUUID();
            byte[] cipher = null;
            if (text != null) {
                byte[] plain = text.getBytes(StandardCharsets.UTF_8);
                try { cipher = crypto.encrypt(plain, detailsAad(id, applicationId)); }
                finally { Arrays.fill(plain, (byte) 0); }
            }
            jdbc.update("INSERT INTO admission_decision (gate_hash,id,application_id,examined_version,agent_account_id,admin_function,action,reason_code,key_id,details_cipher,request_mac,payload_mac,decided_at,catalogue_version) VALUES (?,?,?,?,?,'ADMISSION',?,?,?,?,?,?,?,?)",
                    gate, id.toString(), applicationId.toString(), expectedVersion, agent, action, recorded, crypto.keyId(),
                    cipher, request, payload, sql(now), applications.catalogueVersion());
            for (PhotoReview review : photoReviews) {
                jdbc.update("INSERT INTO admission_photo_review (gate_hash,decision_id,photo_view,file_id,result,reason_code) VALUES (?,?,?,?,?,?)",
                        gate, id.toString(), review.view, review.fileId.toString(), review.result, review.reasonCode);
            }
            for (DocumentReview review : documentReviews) {
                jdbc.update("INSERT INTO admission_document_review (gate_hash,decision_id,document_id,document_type,result,reason_code) VALUES (?,?,?,?,?,?)",
                        gate, id.toString(), review.documentId.toString(), currentDocuments.get(review.documentId), review.result, review.reasonCode);
                // The piece keeps this examination for later files while it stays current and valid.
                jdbc.update("UPDATE driver_document SET review_state=?,reviewed_at=? WHERE gate_hash=? AND id=? AND current_marker=1",
                        "acceptable".equals(review.result) ? "accepted" : "to_correct", sql(now), gate, review.documentId.toString());
                if (review.endDate != null) review.endDate.record(jdbc, gate, review.documentId, context, now);
                PieceReviews.documentJudged(jdbc, gate, review.documentId, now);
            }
            // Founder, 16 December 2026: what was received and judged by nobody waits for an examiner once the driver works.
            if ("approve".equals(action)) {
                PieceReviews.approved(jdbc, gate, examined.candidate(), applicationId, requirements, current,
                        documentReviews.stream().map(DocumentReview::documentId).collect(Collectors.toSet()), now);
            }
            for (Waiver waiver : applied) {
                jdbc.update("INSERT INTO admission_waiver (gate_hash,decision_id,requirement_code,reason_code) VALUES (?,?,?,?)",
                        gate, id.toString(), waiver.code, waiver.reasonCode);
            }
            // Both acts stay visible in the journal: a file approved incomplete, and the founder deciding his own.
            if (incomplete) audit(now, context, "DRIVER_APPROVED_INCOMPLETE", id, recorded);
            if (own) audit(now, context, "DRIVER_OWN_FILE_DECIDED", id, "approve".equals(action) ? "APPROVED" : "refuse".equals(action) ? "REFUSED" : "CORRECTION");
            return new Out<>(new Decision(id, applicationId, expectedVersion, action, shownReason(recorded), text,
                    sortedReviews(photoReviews), documentReviewsOf(id), waiversOf(id, recorded), now, false), null);
        }, AdmissionReviewService::refusedByAdmin));
        if (!made.idempotentReplay() && candidate.get() != null) {
            try { decided.accept(candidate.get(), action); }
            catch (RuntimeException untold) { /* the decision is kept, and the candidate reads it in the app */ }
        }
        return made;
    }

    /**
     * K97 (founder, 26 December 2026: « réduit le au stricte minimum »): why an ordinary examiner may not approve, or null.
     * What is asked before the sending is there and acceptable, without a waiver going round it. Whatever was given besides
     * is optional, but nothing somebody judged « to correct », earlier or now, goes through in silence, nor a paper out of
     * date, nor a person whose identity video was refused.
     */
    private AdmissionException.Code belowMinimum(PersistentDriverApplicationService.Examined examined, UUID application, List<PhotoReview> photos,
            List<DocumentReview> documents, List<PersistentDriverApplicationService.RequirementStatus> requirements, Set<String> waived) {
        List<String> needed = DriverFileSteps.before(jdbc, gate);
        for (var r : requirements) {
            if (r.expired() && documents.stream().anyMatch(d -> d.documentId.equals(r.documentId()) && "acceptable".equals(d.result) && d.endDate == null)) {
                return AdmissionException.Code.PIECE_EXPIRED;
            }
        }
        var judged = PieceReviews.photoJudgements(jdbc, gate, application);
        boolean photoSentBack = currentPhotos(application).entrySet().stream().anyMatch(photo -> photos.stream().noneMatch(r -> r.view.equals(photo.getKey()))
                && judged.containsKey(photo.getValue().toString()) && "to_correct".equals(judged.get(photo.getValue().toString()).result()));
        boolean pieceSentBack = requirements.stream().anyMatch(r -> r.documentId() != null && "to_correct".equals(r.reviewState())
                && !waived.contains(r.code()) && !covered(r, documents));
        if (photoSentBack || pieceSentBack || waived.stream().anyMatch(needed::contains)
                || photos.stream().anyMatch(r -> !"acceptable".equals(r.result)) || documents.stream().anyMatch(r -> !"acceptable".equals(r.result))
                || examined.view().missingVehicleFields().stream().anyMatch(needed::contains)
                || VIEWS.stream().filter(needed::contains).anyMatch(v -> photos.stream().noneMatch(r -> r.view.equals(v)))
                || requirements.stream().anyMatch(r -> needed.contains(r.code()) && !covered(r, documents))) {
            return AdmissionException.Code.INCOMPLETE;
        }
        return videoMissing(examined.candidate(), needed) ? AdmissionException.Code.IDENTITY_VIDEO_REQUIRED : null;
    }

    /** K97: the identity video is waited for when the founder asks it before, or when the one received was refused. */
    private boolean videoMissing(UUID candidate, List<String> needed) {
        if (com.waka.identity.files.IdentityVideoService.accepted(jdbc, gate, candidate)) return false;
        var current = com.waka.identity.files.IdentityVideoService.forFile(jdbc, gate, candidate);
        return needed.contains(PersistentDriverApplicationService.IDENTITY_VIDEO) || (current != null && "refused".equals(current.state()));
    }

    /** K97: everything asked before the sending is there; whether it is acceptable is for the decision to say. */
    private boolean minimumReceived(PersistentDriverApplicationService.Examined examined, UUID application, Instant now) {
        List<String> needed = DriverFileSteps.before(jdbc, gate);
        return examined.view().missingVehicleFields().stream().noneMatch(needed::contains)
                && currentPhotos(application).keySet().containsAll(VIEWS.stream().filter(needed::contains).toList())
                && applications.requirementsLocked(examined.candidate(), application, now).stream()
                        .filter(r -> needed.contains(r.code())).allMatch(r -> r.documentId() != null)
                && !videoMissing(examined.candidate(), needed);
    }

    /**
     * Present, still valid and judged acceptable now, or accepted earlier and not judged again. The end date read now by
     * the examiner, already checked, replaces the one the driver had typed.
     */
    private static boolean covered(PersistentDriverApplicationService.RequirementStatus r, List<DocumentReview> reviews) {
        if (r.documentId() == null) return false;
        return reviews.stream().filter(d -> d.documentId.equals(r.documentId())).findFirst()
                .map(d -> "acceptable".equals(d.result) && (!r.expired() || d.endDate != null))
                .orElse("accepted".equals(r.reviewState()) && !r.expired());
    }
    private void audit(Instant now, PersistentAdminService.AdminContext context, String event, UUID decision, String reason) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(), context.allows(AdminFunction.HABILITATIONS) ? "HABILITATIONS" : "ADMISSION",
                "admission_decision", decision.toString(), reason, "APPLIED", context.adminSessionId().toString());
    }
    /** The reason people read: the founder's reserved ones are an approval with pieces still to send, listed in the waivers. */
    private static String shownReason(String recorded) { return ExaminerLevel.reserved(recorded) ? "APPROVED_WITH_WAIVER" : recorded; }

    private static boolean invalidResult(String result, String reason) {
        return !("acceptable".equals(result) || "to_correct".equals(result))
                || (reason != null && !reason.matches("[A-Z][A-Z0-9_]{2,47}"))
                || ("to_correct".equals(result) && reason == null);
    }
    private static String canonicalDocuments(List<DocumentReview> reviews) {
        return reviews.stream().sorted((a, b) -> a.documentId.compareTo(b.documentId))
                .map(r -> r.documentId + ":" + r.result + ":" + (r.reasonCode == null ? "" : r.reasonCode)
                        + (r.endDate == null ? "" : ":" + r.endDate.wire()))
                .collect(Collectors.joining(";"));
    }
    private static String canonicalWaivers(List<Waiver> waivers) {
        return waivers.stream().sorted((a, b) -> a.code.compareTo(b.code)).map(w -> w.code + ":" + w.reasonCode)
                .collect(Collectors.joining(";"));
    }
    private List<Waiver> waiversOf(UUID decision, String recorded) {
        List<Waiver> all = new ArrayList<>();
        for (String code : ExaminerLevel.personWaived(recorded)) all.add(new Waiver(code, ExaminerLevel.WAIVER_REASON));
        all.sort((a, b) -> a.code.compareTo(b.code));
        all.addAll(jdbc.query("SELECT requirement_code,reason_code FROM admission_waiver WHERE gate_hash=? AND decision_id=? ORDER BY requirement_code",
                (rs, n) -> new Waiver(rs.getString(1), rs.getString(2)), gate, decision.toString()));
        return List.copyOf(all);
    }
    private List<DocumentReview> documentReviewsOf(UUID decision) {
        return jdbc.query("SELECT document_id,document_type,result,reason_code FROM admission_document_review WHERE gate_hash=? AND decision_id=? ORDER BY document_type",
                (rs, n) -> new DocumentReview(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getString(4)),
                gate, decision.toString());
    }

    /** The candidate reads the decisions about their own file, without the agent's identity. */
    public List<Decision> candidateDecisions(char[] token, String client, UUID applicationId) {
        if (applicationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            var owned = jdbc.query("SELECT id FROM driver_application WHERE gate_hash=? AND id=? AND account_id=?",
                    (rs, n) -> rs.getString(1), gate, applicationId.toString(), session.accountId().toString());
            if (owned.isEmpty()) return new Out<List<Decision>>(null, AdmissionException.Code.NOT_FOUND);
            return new Out<>(decisions(applicationId), null);
        }));
    }

    /**
     * K82 (audit of 21 December 2026): a refused file is closed, so that « my file » answered « none » and the app asked for
     * the type of driver again. The latest refusal of the caller's own, or null: none, or another file opened since. A driver
     * who kept his approved profile reads it for {@link #CHANGE_REFUSAL_SHOWN}.
     */
    public Refusal candidateRefusal(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String account = session.accountId().toString();
            record Closed(UUID application, String category, UUID decision, boolean serving) { }
            var closed = jdbc.query("SELECT a.id,a.requested_category,d.id,EXISTS (SELECT 1 FROM driver_application s WHERE s.gate_hash=a.gate_hash "
                    + "AND s.account_id=a.account_id AND s.state='approved') FROM driver_application a JOIN admission_decision d ON d.gate_hash=a.gate_hash "
                    + "AND d.application_id=a.id AND d.action='refuse' WHERE a.gate_hash=? AND a.account_id=? AND a.state='refused' AND NOT EXISTS (SELECT 1 "
                    + "FROM driver_application n WHERE n.gate_hash=a.gate_hash AND n.account_id=a.account_id AND n.id<>a.id AND n.created_at>=d.decided_at) "
                    + "ORDER BY d.decided_at DESC,d.id DESC LIMIT 1", (rs, n) -> new Closed(UUID.fromString(rs.getString(1)), rs.getString(2),
                            UUID.fromString(rs.getString(3)), rs.getBoolean(4)), gate, account);
            if (closed.isEmpty()) return new Out<Refusal>(null, null);
            Closed last = closed.getFirst();
            Decision decision = decision(last.decision);
            if (last.serving && decision.decidedAt.plus(CHANGE_REFUSAL_SHOWN).isBefore(session.serverTime())) return new Out<Refusal>(null, null);
            return new Out<>(new Refusal(last.application, last.category, decision.reasonCode, decision.details, decision.decidedAt), null);
        }));
    }

    private List<Decision> decisions(UUID applicationId) {
        return jdbc.query("SELECT id FROM admission_decision WHERE gate_hash=? AND application_id=? ORDER BY decided_at,id",
                (rs, n) -> UUID.fromString(rs.getString(1)), gate, applicationId.toString())
                .stream().map(this::decision).toList();
    }
    private Decision decision(UUID id) {
        var row = jdbc.queryForMap("SELECT application_id,examined_version,action,reason_code,key_id,details_cipher,decided_at FROM admission_decision WHERE gate_hash=? AND id=?",
                gate, id.toString());
        UUID applicationId = UUID.fromString((String) row.get("application_id"));
        String details = null;
        byte[] cipher = (byte[]) row.get("details_cipher");
        if (cipher != null) {
            if (!crypto.keyId().equals(row.get("key_id"))) throw unavailable();
            byte[] plain = crypto.decrypt(cipher, detailsAad(id, applicationId));
            try { details = new String(plain, StandardCharsets.UTF_8); }
            finally { Arrays.fill(plain, (byte) 0); }
        }
        List<PhotoReview> reviews = jdbc.query("SELECT photo_view,file_id,result,reason_code FROM admission_photo_review WHERE gate_hash=? AND decision_id=? ORDER BY photo_view",
                (rs, n) -> new PhotoReview(rs.getString(1), UUID.fromString(rs.getString(2)), rs.getString(3), rs.getString(4)),
                gate, id.toString());
        return new Decision(id, applicationId, ((Number) row.get("examined_version")).longValue(), (String) row.get("action"),
                shownReason((String) row.get("reason_code")), details, reviews, documentReviewsOf(id), waiversOf(id, (String) row.get("reason_code")),
                instant((LocalDateTime) row.get("decided_at")), false);
    }
    private Map<String, UUID> currentPhotos(UUID applicationId) {
        return jdbc.query("SELECT photo_view,id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND current_marker=1",
                (rs, n) -> Map.entry(rs.getString(1), UUID.fromString(rs.getString(2))), gate, applicationId.toString())
                .stream().collect(Collectors.toMap(Map.Entry::getKey, Map.Entry::getValue));
    }

    /** Optional free text: NFC, trimmed, 1 to 500 characters, line breaks allowed, no other control or invisible format. */
    static String details(String input) {
        if (input == null) return null;
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip();
        int count = text.codePointCount(0, text.length());
        if (count < 1 || count > 500) throw invalid();
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            int type = Character.getType(point);
            if ((type == Character.CONTROL && point != '\n') || type == Character.FORMAT || type == Character.SURROGATE
                    || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR) throw invalid();
            i += Character.charCount(point);
        }
        return text;
    }
    private static String canonical(List<PhotoReview> reviews) {
        return sortedReviews(reviews).stream()
                .map(r -> r.view + ":" + r.fileId + ":" + r.result + ":" + (r.reasonCode == null ? "" : r.reasonCode))
                .collect(Collectors.joining(";"));
    }
    private static List<PhotoReview> sortedReviews(List<PhotoReview> reviews) {
        var sorted = new ArrayList<>(reviews);
        sorted.sort((a, b) -> a.view.compareTo(b.view));
        return List.copyOf(sorted);
    }
    private static Decision withReplay(Decision d) {
        return new Decision(d.decisionId, d.applicationId, d.examinedVersion, d.action, d.reasonCode, d.details,
                d.photoReviews, d.documentReviews, d.waivers, d.decidedAt, true);
    }
    private byte[] detailsAad(UUID decision, UUID application) {
        return AdmissionCrypto.aad("waka-admission-decision-v1", gate, decision.toString(), application.toString(), crypto.keyId());
    }
    private static <T> Out<T> refusedByAdmin(AdminException.Code code) {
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
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static AdmissionException invalid() { return new AdmissionException(AdmissionException.Code.INVALID_REQUEST); }
    private static AdmissionException unavailable() { return new AdmissionException(AdmissionException.Code.SERVICE_UNAVAILABLE); }
    @Override public String toString() { return "AdmissionReviewService[REDACTED]"; }
}
