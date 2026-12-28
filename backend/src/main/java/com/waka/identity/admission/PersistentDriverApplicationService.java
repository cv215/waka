package com.waka.identity.admission;

import com.waka.identity.session.PersistentSessionService;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * A26-A28 core: the owner's draft candidature and declared vehicle. Never an admission:
 * files, submission, decisions and access belong to later points. Construct explicitly
 * after qualifying keys and maintenance policy; the ordinary application does not assemble it.
 */
public final class PersistentDriverApplicationService {
    public record ApplicationView(UUID applicationId, UUID accountId, String requestedCategory, String state,
            long version, VehicleFields vehicleFields, List<String> missingVehicleFields, Instant createdAt,
            Instant updatedAt, Instant serverTime, boolean idempotentReplay) {
        @Override public String toString() { return "ApplicationView[REDACTED]"; }
    }
    private record Row(UUID id, String category, String state, long version, String keyId, byte[] cipher,
            Instant createdAt, Instant updatedAt) {
        @Override public String toString() { return "ApplicationRow[REDACTED]"; }
    }
    private record CommandRow(String payloadMac, String keyId, byte[] cipher, Instant createdAt, Instant expiresAt) {
        @Override public String toString() { return "ApplicationCommandRow[REDACTED]"; }
    }
    private record Outcome(ApplicationView view, AdmissionException.Code refusal) { }
    private static final String DRAFT = "draft";
    static final Set<String> STATES = Set.of("draft", "submitted", "correction_requested", "refused", "approved");
    /** States in which the candidate may change the vehicle or photos. */
    public static final Set<String> EDITABLE = Set.of("draft", "correction_requested");
    private static final long MAX_VERSION = 9007199254740991L;
    /** Validity dates are read in Cameroon's civil time. */
    static final ZoneId CAMEROON = ZoneId.of("Africa/Douala");
    /** Vehicle key of PERSON documents, which do not depend on a vehicle. */
    public static final String PERSON_KEY = "-";
    /** The identity video as a piece of the file (founder, 6 December 2026): the candidate may say why it is missing. */
    public static final String IDENTITY_VIDEO = "IDENTITY_VIDEO";
    /** Opaque context used by the document service inside its own authenticated transaction. */
    public record RequirementContext(String state, String category, String usageRight, String vehicleKey) {
        @Override public String toString() { return "RequirementContext[REDACTED]"; }
    }
    /**
     * One applicable requirement. {@code requiredForSubmission} is true for ESTABLISHED person documents
     * (identity, licence), which are never waived; vehicle documents may be missing at submission and are
     * judged, or waived with a reason, by the agent (catalogue v2). A TO_CONFIRM
     * requirement is never {@code satisfied}.
     */
    public record RequirementStatus(String code, String document, String explanation, String status,
            boolean requiredForSubmission, UUID documentId, String reviewState, LocalDate validUntil,
            boolean expired, boolean satisfied) { }
    /** The candidate's answer about one missing piece: "absent" (he does not have it) or "unable" (not now). */
    public record Declaration(String item, String answer) { }
    public static final Set<String> ANSWERS = Set.of("absent", "unable");
    /** Eight vehicle fields, six views and the documents of one situation stay well under this bound. */
    public static final int MAX_DECLARATIONS = 40;
    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final AdmissionCrypto crypto;
    private final Duration responseLifetime;
    private final String gate;
    private final TransactionTemplate maintenance;
    private final Clock clock;

    private final List<DocumentCatalog.Requirement> catalog;

    /** Uses the catalogue in force, {@link DocumentCatalog#V1}. */
    public PersistentDriverApplicationService(PersistentSessionService sessions, JdbcTemplate jdbc,
            DataSourceTransactionManager manager, AdmissionCrypto crypto, Duration responseLifetime, Clock clock) {
        this(sessions, jdbc, manager, crypto, responseLifetime, clock, DocumentCatalog.CURRENT);
    }

    /** A different catalogue is a new, dated version decided by the founder (or a test fixture). */
    public PersistentDriverApplicationService(PersistentSessionService sessions, JdbcTemplate jdbc,
            DataSourceTransactionManager manager, AdmissionCrypto crypto, Duration responseLifetime, Clock clock,
            List<DocumentCatalog.Requirement> catalog) {
        this.catalog = List.copyOf(catalog);
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.clock = Objects.requireNonNull(clock);
        if (jdbc.getDataSource() == null || jdbc.getDataSource() != Objects.requireNonNull(manager).getDataSource()
                || !sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock))
            throw new IllegalArgumentException("ADMISSION_DEPENDENCIES_MISMATCH");
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("ADMISSION_SESSION_KEY_REUSE");
        if (responseLifetime == null || responseLifetime.isNegative() || responseLifetime.isZero()
                || responseLifetime.getNano() % 1000 != 0 || responseLifetime.compareTo(Duration.ofDays(365)) > 0) {
            throw new IllegalArgumentException("ADMISSION_RESPONSE_LIFETIME_REQUIRED");
        }
        this.responseLifetime = responseLifetime;
        this.gate = sessions.identityGateHash();
        maintenance = new TransactionTemplate(manager);
        maintenance.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        maintenance.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    /**
     * A26: a declared category creates a draft only; one open candidature per account. R16: an approved driver may ask
     * for the other category (taxi <-> private): his approved file keeps serving while the new one is examined.
     */
    public ApplicationView create(char[] token, String client, UUID key, String requestedCategory) {
        if (key == null || !("taxi".equals(requestedCategory) || "private".equals(requestedCategory))) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            UUID account = session.accountId();
            String actor = account.toString();
            String request = crypto.mac("admission-request-v1", actor, "POST /api/v1/driver-applications", key.toString());
            String payload = crypto.mac("admission-create-v1", actor, requestedCategory);
            Instant now = session.serverTime();
            Outcome replay = replay(account, request, payload, now);
            if (replay != null) return replay;
            Row open = openApplication(account);
            String replaces = null;
            if (open != null) {
                if (!"approved".equals(open.state) || open.category.equals(requestedCategory) || servingApplication(account) != null) {
                    return new Outcome(null, AdmissionException.Code.APPLICATION_ALREADY_OPEN);
                }
                // The approved profile keeps serving until the new file is decided.
                jdbc.update("UPDATE driver_application SET open_marker=NULL,serving_marker=1 WHERE gate_hash=? AND id=?", gate, open.id.toString());
                replaces = open.id.toString();
            }
            UUID id = UUID.randomUUID();
            byte[] vehicle = encryptVehicle(actor, id, 1, now, VehicleFields.EMPTY);
            try {
                jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,replaces_id) VALUES (?,?,?,?,?,1,1,?,?,?,?,?)",
                        gate, id.toString(), actor, requestedCategory, DRAFT, crypto.keyId(), vehicle, sql(now), sql(now), replaces);
            } finally { Arrays.fill(vehicle, (byte) 0); }
            ApplicationView view = view(id, account, requestedCategory, DRAFT, 1, VehicleFields.EMPTY, now, now, now, false);
            remember(actor, request, payload, view, now);
            return new Outcome(view, null);
        }));
    }

    /** Finds the caller's own open candidature without knowing its identifier. */
    public ApplicationView readCurrent(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Row row = openApplication(session.accountId());
            if (row == null) return new Outcome(null, AdmissionException.Code.NOT_FOUND);
            return new Outcome(current(session.accountId(), row, session.serverTime()), null);
        }));
    }

    /** A27: owner only; another candidate's identifier is indistinguishable from an unknown one. */
    public ApplicationView read(char[] token, String client, UUID applicationId) {
        if (applicationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Row row = owned(session.accountId(), applicationId);
            if (row == null) return new Outcome(null, AdmissionException.Code.NOT_FOUND);
            return new Outcome(current(session.accountId(), row, session.serverTime()), null);
        }));
    }

    /**
     * A28 limited to the eight declared vehicle fields; the whole object replaces the previous one. A vehicle without
     * any value never replaces a declared one (VEHICLE_EMPTY, nothing changes): an application reopened with empty
     * fields erased the registration, and the documents could no longer be sent (simulation of 5 December 2026, E4).
     * Nor does a vehicle without a registration replace one that has it (REGISTRATION_CLEARED, nothing changes).
     */
    public ApplicationView updateVehicle(char[] token, String client, UUID applicationId, UUID key,
            long expectedVersion, VehicleFields input) {
        if (applicationId == null || key == null || input == null || expectedVersion < 1 || expectedVersion > MAX_VERSION) {
            throw invalid();
        }
        // Validated before the session transaction, whose wrapper reports any inner error as unavailable.
        VehicleFields fields = VehicleFields.declared(input.brand(), input.model(), input.year(), input.color(),
                input.registration(), input.authorizedTotalCapacity(), input.offeredPassengerSeats(),
                input.usageRight(), clock.instant().atZone(ZoneOffset.UTC).getYear());
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            UUID account = session.accountId();
            String actor = account.toString();
            Instant now = session.serverTime();
            String request = crypto.mac("admission-request-v1", actor,
                    "PATCH /api/v1/driver-applications/" + applicationId, key.toString());
            byte[] encoded = encodeVehicle(fields);
            String payload;
            try { payload = crypto.mac("admission-vehicle-v1", actor, applicationId.toString(),
                    Long.toString(expectedVersion), HexFormat.of().formatHex(encoded)); }
            finally { Arrays.fill(encoded, (byte) 0); }
            Outcome replay = replay(account, request, payload, now);
            if (replay != null) return replay;
            Row row = owned(account, applicationId);
            if (row == null) return new Outcome(null, AdmissionException.Code.NOT_FOUND);
            // K94: a file sent with the essentials is completed while the team examines it, like an approved one.
            boolean completing = "approved".equals(row.state) || "submitted".equals(row.state);
            if (!EDITABLE.contains(row.state) && !completing) return new Outcome(null, AdmissionException.Code.NOT_EDITABLE);
            if (expectedVersion != row.version || row.version == MAX_VERSION) {
                return new Outcome(null, AdmissionException.Code.VERSION_CONFLICT);
            }
            VehicleFields stored = current(account, row, now).vehicleFields();
            // Founder, 16 December 2026: a file approved without its car details gets no request before the number of seats
            // is known. The approved driver may fill in what is empty, never change what was declared and examined.
            if (completing && !stored.completedBy(fields)) return new Outcome(null, AdmissionException.Code.NOT_EDITABLE);
            if (fields.equals(VehicleFields.EMPTY) && !stored.equals(VehicleFields.EMPTY)) {
                return new Outcome(null, AdmissionException.Code.VEHICLE_EMPTY);
            }
            // Security review of 6 December 2026: a partial vehicle without its registration erased the declared plate
            // (the vehicle documents then no longer matched). The other fields may still be cleared.
            if (fields.registration() == null && stored.registration() != null) {
                return new Outcome(null, AdmissionException.Code.REGISTRATION_CLEARED);
            }
            long next = row.version + 1;
            byte[] vehicle = encryptVehicle(actor, applicationId, next, now, fields);
            try {
                int changed = jdbc.update("UPDATE driver_application SET version=?,key_id=?,vehicle_cipher=?,updated_at=? WHERE gate_hash=? AND id=? AND account_id=? AND version=?",
                        next, crypto.keyId(), vehicle, sql(now), gate, applicationId.toString(), actor, row.version);
                if (changed != 1) return new Outcome(null, AdmissionException.Code.VERSION_CONFLICT);
            } finally { Arrays.fill(vehicle, (byte) 0); }
            ApplicationView view = view(applicationId, account, row.category, row.state, next, fields, row.createdAt, now, now, false);
            remember(actor, request, payload, view, now);
            return new Outcome(view, null);
        }));
    }

    /**
     * Founder, 10 December 2026: « faut que ça affiche aussi le chauffeur particulier ». A file still being filled in
     * (draft, never sent, not a change of situation of an approved driver) may switch between taxi and private. The
     * same file keeps its vehicle, photos and documents; only the documents of the new situation are then asked for.
     * The same category again changes nothing.
     */
    public ApplicationView changeCategory(char[] token, String client, UUID applicationId, UUID key, long expectedVersion,
            String requestedCategory) {
        if (applicationId == null || key == null || expectedVersion < 1 || expectedVersion > MAX_VERSION
                || !("taxi".equals(requestedCategory) || "private".equals(requestedCategory))) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            UUID account = session.accountId();
            String actor = account.toString();
            Instant now = session.serverTime();
            String request = crypto.mac("admission-request-v1", actor,
                    "POST /api/v1/driver-applications/" + applicationId + "/category", key.toString());
            String payload = crypto.mac("admission-category-v1", actor, applicationId.toString(), Long.toString(expectedVersion),
                    requestedCategory);
            Outcome replay = replay(account, request, payload, now);
            if (replay != null) return replay;
            Row row = owned(account, applicationId);
            if (row == null) return new Outcome(null, AdmissionException.Code.NOT_FOUND);
            Row open = openApplication(account);
            String replaces = jdbc.queryForObject("SELECT replaces_id FROM driver_application WHERE gate_hash=? AND id=?",
                    String.class, gate, applicationId.toString());
            // Only a draft never sent, the open one, and not an approved driver's change of situation.
            if (!DRAFT.equals(row.state) || open == null || !open.id.equals(row.id) || replaces != null) {
                return new Outcome(null, AdmissionException.Code.NOT_EDITABLE);
            }
            if (expectedVersion != row.version || row.version == MAX_VERSION) return new Outcome(null, AdmissionException.Code.VERSION_CONFLICT);
            VehicleFields fields = current(account, row, now).vehicleFields();
            if (row.category.equals(requestedCategory)) {
                return new Outcome(view(applicationId, account, row.category, row.state, row.version, fields, row.createdAt, row.updatedAt, now, false), null);
            }
            long next = reencrypt(actor, row, fields, now);
            // Security review of 10 December 2026: bound to the version just written, and exactly one row.
            if (jdbc.update("UPDATE driver_application SET requested_category=? WHERE gate_hash=? AND id=? AND account_id=? AND state='draft' AND version=? AND replaces_id IS NULL",
                    requestedCategory, gate, applicationId.toString(), actor, next) != 1) throw unavailable();
            ApplicationView view = view(applicationId, account, requestedCategory, row.state, next, fields, row.createdAt, now, now, false);
            remember(actor, request, payload, view, now);
            return new Outcome(view, null);
        }));
    }

    /** A29 without any answer: nothing asked before the sending may be missing. */
    public ApplicationView submit(char[] token, String client, UUID applicationId, UUID key, long expectedVersion) {
        return submit(token, client, applicationId, key, expectedVersion, List.of());
    }

    /**
     * A29: sends a draft (or corrected file) to examination (founder's decision of 4 December 2026: the candidate is never
     * blocked, the agent decides). For each missing piece the candidate may say he does not have it ("absent") or cannot
     * provide it now ("unable"); only answers about pieces that are really missing at that moment are kept, and they
     * replace those of an earlier sending. K94: what {@link DriverFileSteps} asks before the sending must be given or
     * answered (INCOMPLETE otherwise, nothing changes); the rest needs no answer, it is asked afterwards. Never an approval
     * or an access: approval keeps its own conditions.
     */
    public ApplicationView submit(char[] token, String client, UUID applicationId, UUID key, long expectedVersion,
            List<Declaration> declarationList) {
        if (applicationId == null || key == null || expectedVersion < 1 || expectedVersion > MAX_VERSION) throw invalid();
        List<Declaration> declarations = declarations(declarationList);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            UUID account = session.accountId();
            String actor = account.toString();
            Instant now = session.serverTime();
            String request = crypto.mac("admission-request-v1", actor,
                    "POST /api/v1/driver-applications/" + applicationId + "/submissions", key.toString());
            // Without answers the payload stays the v1 one, so earlier sendings are still found on replay.
            String payload = declarations.isEmpty()
                    ? crypto.mac("admission-submit-v1", actor, applicationId.toString(), Long.toString(expectedVersion))
                    : crypto.mac("admission-submit-v2", actor, applicationId.toString(), Long.toString(expectedVersion),
                            canonical(declarations));
            Outcome replay = replay(account, request, payload, now);
            if (replay != null) return replay;
            Row row = owned(account, applicationId);
            if (row == null) return new Outcome(null, AdmissionException.Code.NOT_FOUND);
            if (!EDITABLE.contains(row.state)) return new Outcome(null, AdmissionException.Code.NOT_EDITABLE);
            if (expectedVersion != row.version || row.version == MAX_VERSION) return new Outcome(null, AdmissionException.Code.VERSION_CONFLICT);
            if (contactMissing.test(account)) return new Outcome(null, AdmissionException.Code.CONTACT_NUMBER_REQUIRED);
            VehicleFields fields = current(account, row, now).vehicleFields();
            Set<String> missing = missing(account, row, fields, now);
            Set<String> answered = declarations.stream().map(Declaration::item).collect(java.util.stream.Collectors.toSet());
            if (asked(account, row, fields, now).stream().anyMatch(item -> missing.contains(item) && !answered.contains(item))) {
                return new Outcome(null, AdmissionException.Code.INCOMPLETE);
            }
            jdbc.update("DELETE FROM admission_declaration WHERE gate_hash=? AND application_id=?", gate, applicationId.toString());
            for (Declaration declaration : declarations) {
                if (!missing.contains(declaration.item())) continue;
                jdbc.update("INSERT INTO admission_declaration (gate_hash,application_id,item_code,answer,declared_at) VALUES (?,?,?,?,?)",
                        gate, applicationId.toString(), declaration.item(), declaration.answer(), sql(now));
            }
            long next = reencrypt(actor, row, fields, now);
            jdbc.update("UPDATE driver_application SET state='submitted',submitted_at=? WHERE gate_hash=? AND id=?",
                    sql(now), gate, applicationId.toString());
            // K92 (founder, 24 December 2026): the first sending counts for the commercial who signed the driver up, if any.
            com.waka.identity.admin.Commercials.fileSent(jdbc, gate, actor, now);
            ApplicationView view = view(applicationId, account, row.category, "submitted", next, fields, row.createdAt, now, now, false);
            remember(actor, request, payload, view, now);
            return new Outcome(view, null);
        }));
    }

    /** What is still missing now: empty vehicle fields, absent views, documents absent, expired or to correct, the identity video. */
    private Set<String> missing(UUID account, Row row, VehicleFields fields, Instant now) {
        Set<String> missing = new HashSet<>(fields.missing());
        Set<String> received = new HashSet<>(jdbc.queryForList(
                "SELECT photo_view FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND current_marker=1",
                String.class, gate, row.id.toString()));
        for (String view : AdmissionReviewService.VIEWS) if (!received.contains(view)) missing.add(view);
        for (RequirementStatus status : statuses(account, row.category, fields, now)) {
            if (status.documentId() == null || status.expired() || "to_correct".equals(status.reviewState())) missing.add(status.code());
        }
        // Founder, 6 December 2026: the identity video belongs to the file; missing while none is waiting or accepted.
        if (jdbc.queryForList("SELECT id FROM identity_video WHERE gate_hash=? AND account_id=? AND (state='accepted' OR (current_marker=1 AND state='received')) LIMIT 1",
                String.class, gate, account.toString()).isEmpty()) missing.add(IDENTITY_VIDEO);
        return missing;
    }

    /** K94: what must be given or answered before the sending: the founder's list, and any document the team sent back to be corrected. */
    private Set<String> asked(UUID account, Row row, VehicleFields fields, Instant now) {
        Set<String> asked = new HashSet<>(DriverFileSteps.before(jdbc, gate));
        for (RequirementStatus status : statuses(account, row.category, fields, now)) if ("to_correct".equals(status.reviewState())) asked.add(status.code());
        return asked;
    }

    /**
     * K90: the pieces the person has still to send for the open file, only those their situation asks for, a photo sent
     * back included; the photos count as {@link KeyFilePieces#VEHICLE_PHOTOS}. K94: what is only asked after the sending is
     * not named, unless the team sent it back to be corrected. Empty without a file to finish.
     */
    Set<String> piecesToSend(UUID candidate, Instant now) {
        requireTransaction();
        Row row = single(jdbc.query("SELECT id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application "
                + "WHERE gate_hash=? AND account_id=? AND open_marker=1", (rs, n) -> row(rs), gate, candidate.toString()));
        if (row == null || !EDITABLE.contains(row.state)) return Set.of();
        VehicleFields fields = current(candidate, row, now).vehicleFields();
        Set<String> missing = missing(candidate, row, fields, now);
        missing.retainAll(asked(candidate, row, fields, now));
        var judged = PieceReviews.photoJudgements(jdbc, gate, row.id);
        boolean photoSentBack = jdbc.queryForList("SELECT id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND current_marker=1",
                String.class, gate, row.id.toString()).stream().anyMatch(id -> judged.containsKey(id) && "to_correct".equals(judged.get(id).result()));
        if (photoSentBack || AdmissionReviewService.VIEWS.stream().anyMatch(missing::contains)) missing.add(KeyFilePieces.VEHICLE_PHOTOS);
        return missing;
    }

    /** The candidate's answers kept with the last sending, for the agent who examines the file; not about what was sent since. */
    public List<Declaration> declarationsLocked(UUID candidate, UUID applicationId, Instant now) {
        var kept = jdbc.query("SELECT item_code,answer FROM admission_declaration WHERE gate_hash=? AND application_id=? ORDER BY item_code",
                (rs, n) -> new Declaration(rs.getString(1), rs.getString(2)), gate, applicationId.toString());
        Row row = kept.isEmpty() ? null : owned(candidate, applicationId);
        if (row == null) return List.of();
        Set<String> missing = missing(candidate, row, current(candidate, row, now).vehicleFields(), now);
        return kept.stream().filter(declaration -> missing.contains(declaration.item())).toList();
    }

    private static List<Declaration> declarations(List<Declaration> input) {
        if (input == null) return List.of();
        if (input.size() > MAX_DECLARATIONS) throw invalid();
        Set<String> seen = new HashSet<>();
        for (Declaration declaration : input) {
            if (declaration == null || declaration.item() == null || !declaration.item().matches("[A-Za-z][A-Za-z0-9_]{1,39}")
                    || !ANSWERS.contains(declaration.answer()) || !seen.add(declaration.item())) throw invalid();
        }
        return input.stream().sorted((x, y) -> x.item().compareTo(y.item())).toList();
    }

    private static String canonical(List<Declaration> declarations) {
        return declarations.stream().map(d -> d.item() + ":" + d.answer()).collect(java.util.stream.Collectors.joining(","));
    }

    /** The documents of the caller's own file, only those that apply to the declared situation. */
    public List<RequirementStatus> requirements(char[] token, String client, UUID applicationId) {
        if (applicationId == null) throw invalid();
        Outcome2<List<RequirementStatus>> outcome = sessions.withAuthenticatedSession(token, client, session -> {
            Row row = owned(session.accountId(), applicationId);
            if (row == null) return new Outcome2<List<RequirementStatus>>(null, AdmissionException.Code.NOT_FOUND);
            VehicleFields fields = current(session.accountId(), row, session.serverTime()).vehicleFields();
            return new Outcome2<>(statuses(session.accountId(), row.category, fields, session.serverTime()), null);
        });
        if (outcome.refusal() != null) throw new AdmissionException(outcome.refusal());
        return outcome.value();
    }

    /**
     * For the document service, inside its authenticated transaction: the owner's file state, category,
     * declared use right and opaque vehicle key (null while no registration is declared).
     */
    public RequirementContext requirementContextLocked(UUID candidate, UUID applicationId, Instant now) {
        requireTransaction();
        Row row = owned(candidate, applicationId);
        if (row == null) return null;
        VehicleFields fields = current(candidate, row, now).vehicleFields();
        return new RequirementContext(row.state, row.category, fields.usageRight(), vehicleKey(candidate, fields));
    }

    /** What A32 needs about the caller's open file; null when the account has none. */
    /** {@code waivedCodes}: vehicle documents waived by the approving decision (catalogue v2), with their traced reason. */
    /**
     * {@code trialEndsAt}: when the private driver's trial really ends, once started: never while the subscription is switched
     * off, and never before the trial given to everyone when the founder switches it on ({@link com.waka.controls.SubscriptionPolicy}).
     * {@code paidUntil}: end of the paid period covering now.
     */
    public record AccessBasis(UUID applicationId, String category, String state, List<RequirementStatus> requirements,
            Set<String> waivedCodes, Integer offeredSeats, Instant trialEndsAt, Instant paidUntil) {
        public AccessBasis(UUID applicationId, String category, String state, List<RequirementStatus> requirements,
                Set<String> waivedCodes) {
            this(applicationId, category, state, requirements, waivedCodes, null, null, null);
        }
        /**
         * K99 (founder, 26 December 2026: « Prévenir sans bloquer »): once the file is approved, only the identity document
         * and the licence stop new rides. A paper of the car that expires, is renewed or sent back is reminded
         * ({@code CarPaperReminders}), never blocking; one that was never sent nor waived still is.
         */
        public boolean blockedBy(RequirementStatus requirement) {
            return !requirement.satisfied() && !waivedCodes.contains(requirement.code())
                    && !("established".equals(requirement.status()) && !requirement.requiredForSubmission() && requirement.documentId() != null);
        }
        @Override public String toString() { return "AccessBasis[REDACTED]"; }
    }

    /** The driver's latest accepted withdrawal: its reason code (from the closed list), his type and when. */
    public record Withdrawn(String reasonCode, String category, Instant withdrawnAt) { }

    /** For the access service, inside its authenticated transaction: the latest accepted withdrawal of this account. */
    public Withdrawn withdrawnLocked(UUID account) {
        requireTransaction();
        var rows = jdbc.query("SELECT w.reason_code,a.requested_category,w.decided_at FROM driver_withdrawal w JOIN driver_application a "
                + "ON a.gate_hash=w.gate_hash AND a.id=w.application_id WHERE w.gate_hash=? AND w.driver_account_id=? AND w.state='accepted' "
                + "ORDER BY w.decided_at DESC,w.id DESC LIMIT 1", (rs, n) -> new Withdrawn(rs.getString(1), rs.getString(2),
                        rs.getObject(3, LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate, account.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** For the access service, inside its authenticated transaction: the open file and its requirement statuses. */
    public AccessBasis accessBasisLocked(UUID candidate, Instant now) {
        requireTransaction();
        Row row = profileRow(candidate);
        if (row == null) return null;
        // Only the latest approval counts: a later file version is approved again with its own waivers.
        Set<String> waived = new HashSet<>();
        if ("approved".equals(row.state)) {
            record Approval(String id, String reason, LocalDateTime at) { }
            for (Approval approval : jdbc.query("SELECT id,reason_code,decided_at FROM admission_decision WHERE gate_hash=? AND application_id=? AND action='approve' "
                    + "ORDER BY decided_at DESC,id DESC LIMIT 1", (rs, n) -> new Approval(rs.getString(1), rs.getString(2),
                            rs.getObject(3, LocalDateTime.class)), gate, row.id.toString())) {
                waived.addAll(jdbc.queryForList("SELECT requirement_code FROM admission_waiver WHERE gate_hash=? AND decision_id=?",
                        String.class, gate, approval.id));
                // Founder, 16 December 2026: he alone may approve without identity or licence; his decision carries it,
                // until the one sent afterwards is accepted: it then counts and expires like any other.
                Set<String> without = ExaminerLevel.personWaived(approval.reason);
                if (!without.isEmpty()) {
                    Set<String> accepted = PieceReviews.acceptedSince(jdbc, gate, candidate, approval.at);
                    for (String code : without) if (!accepted.contains(code)) waived.add(code);
                }
            }
        }
        VehicleFields fields = current(candidate, row, now).vehicleFields();
        var trial = jdbc.query("SELECT ends_at FROM driver_trial WHERE gate_hash=? AND account_id=?",
                (rs, n) -> rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), gate, candidate.toString());
        var paid = jdbc.query("SELECT MAX(ends_at) FROM subscription_period WHERE gate_hash=? AND account_id=? AND state='paid' AND starts_at<=? AND ends_at>?",
                (rs, n) -> { var v = rs.getObject(1, LocalDateTime.class); return v == null ? null : v.toInstant(ZoneOffset.UTC); },
                gate, candidate.toString(), LocalDateTime.ofInstant(now, ZoneOffset.UTC), LocalDateTime.ofInstant(now, ZoneOffset.UTC));
        return new AccessBasis(row.id, row.category, row.state, statuses(candidate, row.category, fields, now), Set.copyOf(waived),
                fields.offeredPassengerSeats(), trial.isEmpty() ? null : com.waka.controls.SubscriptionPolicy.read(jdbc, gate).trialEnd(trial.getFirst()), paid.isEmpty() ? null : paid.getFirst());
    }

    /** Recorded with each decision: the catalogue version used ("v1", "v2"), or "test" for any other list. */
    String catalogueVersion() {
        return catalog.equals(DocumentCatalog.V2) ? "v2" : catalog.equals(DocumentCatalog.V1) ? "v1" : "test";
    }

    /** The requirement with this code in the catalogue in force, or null. */
    /** What applies once a driver who left his right of use unknown says that the car is not his own. */
    List<DocumentCatalog.Requirement> requirementsOfAuthorizedUse(String category) {
        return catalog.stream().filter(r -> r.waivable() && !r.appliesTo(category, null) && r.appliesTo(category, "authorized_use")).toList();
    }
    /** K100 (founder, 26 December 2026): a first sending waits for the person's number; without this call, never. */
    public void useContactNumbers(ContactNumbers numbers) { contactMissing = Objects.requireNonNull(numbers)::missingForFirstSending; }
    private volatile java.util.function.Predicate<UUID> contactMissing = account -> false;

    public DocumentCatalog.Requirement requirement(String code) {
        return catalog.stream().filter(r -> r.code().equals(code)).findFirst().orElse(null);
    }

    /** Requirement statuses for an examined file, inside the caller's administrative transaction. */
    public List<RequirementStatus> requirementsLocked(UUID candidate, UUID applicationId, Instant now) {
        requireTransaction();
        Row row = owned(candidate, applicationId);
        if (row == null) return List.of();
        return statuses(candidate, row.category, current(candidate, row, now).vehicleFields(), now);
    }

    private List<RequirementStatus> statuses(UUID candidate, String category, VehicleFields fields, Instant now) {
        String vehicleKey = vehicleKey(candidate, fields);
        LocalDate today = LocalDate.ofInstant(now, CAMEROON);
        record Doc(UUID id, String type, String vehicleKey, String review, LocalDate validUntil) { }
        List<Doc> docs = jdbc.query("SELECT id,document_type,vehicle_key,review_state,valid_until FROM driver_document WHERE gate_hash=? AND account_id=? AND current_marker=1",
                (rs, n) -> new Doc(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getString(4),
                        rs.getObject(5, LocalDate.class)), gate, candidate.toString());
        List<RequirementStatus> result = new java.util.ArrayList<>();
        for (DocumentCatalog.Requirement requirement : catalog.stream().filter(r -> r.appliesTo(category, fields.usageRight())).toList()) {
            String key = requirement.scope() == DocumentCatalog.Scope.PERSON ? PERSON_KEY : vehicleKey;
            Doc doc = key == null ? null : docs.stream()
                    .filter(d -> d.type.equals(requirement.code()) && d.vehicleKey.equals(key)).findFirst().orElse(null);
            boolean established = requirement.status() == DocumentCatalog.Status.ESTABLISHED;
            boolean expired = doc != null && doc.validUntil != null && doc.validUntil.isBefore(today);
            result.add(new RequirementStatus(requirement.code(), requirement.documentFor(category), requirement.explanationFor(category),
                    established ? "established" : "to_confirm", established && !requirement.waivable(),
                    doc == null ? null : doc.id, doc == null ? null : doc.review, doc == null ? null : doc.validUntil,
                    expired, established && doc != null && "accepted".equals(doc.review) && !expired));
        }
        return List.copyOf(result);
    }
    /** Same registration, same key: vehicle documents follow the vehicle, not the file. */
    private String vehicleKey(UUID candidate, VehicleFields fields) {
        return fields.registration() == null ? null
                : crypto.mac("admission-vehicle-key-v1", candidate.toString(), fields.registration());
    }
    /**
     * Founder, 11 December 2026: the opaque key of a declared car (null without a registration), so that the validated
     * condition of a car follows that car only, and disappears when the driver changes car. Never shown to anyone.
     */
    public String vehicleKeyOf(UUID candidate, VehicleFields fields) {
        return candidate == null || fields == null ? null : vehicleKey(candidate, fields);
    }

    /** An approved driver's file and declared car, read without locking anything; null unless the file the driver works with is approved. */
    public record ApprovedCar(UUID applicationId, VehicleFields fields) {
        @Override public String toString() { return "ApprovedCar[REDACTED]"; }
    }

    /**
     * For a read-only administrative list (the queue of vehicle conditions): the same file as {@link #accessBasisLocked}
     * but without FOR UPDATE, so that reading a queue never blocks the drivers it shows. Never use it to decide anything.
     */
    public ApprovedCar approvedCarForReading(UUID candidate, Instant now) {
        requireTransaction();
        String sql = "SELECT id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application WHERE gate_hash=? AND account_id=? AND ";
        Row row = single(jdbc.query(sql + "serving_marker=1", (rs, n) -> row(rs), gate, candidate.toString()));
        if (row == null) row = single(jdbc.query(sql + "open_marker=1", (rs, n) -> row(rs), gate, candidate.toString()));
        if (row == null || !"approved".equals(row.state)) return null;
        return new ApprovedCar(row.id, current(candidate, row, now).vehicleFields());
    }

    /** Same approved file as approvedCarForReading. One read for the active cars, and only the offered seats leave here. */
    public java.util.Map<UUID, Integer> approvedPassengerSeatsForReading(List<UUID> drivers, Instant now) {
        requireTransaction();
        var result = new java.util.HashMap<UUID, Integer>();
        for (int start = 0; start < drivers.size(); start += 500) {
            var batch = drivers.subList(start, Math.min(start + 500, drivers.size()));
            var args = new java.util.ArrayList<String>();
            args.add(gate);
            batch.forEach(driver -> args.add(driver.toString()));
            jdbc.query("SELECT account_id,id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at "
                    + "FROM driver_application a WHERE a.gate_hash=? AND a.account_id IN ("
                    + String.join(",", java.util.Collections.nCopies(batch.size(), "?")) + ") AND a.state='approved' "
                    + "AND (a.serving_marker=1 OR (a.open_marker=1 AND NOT EXISTS (SELECT 1 FROM driver_application s "
                    + "WHERE s.gate_hash=a.gate_hash AND s.account_id=a.account_id AND s.serving_marker=1)))", rs -> {
                UUID account = UUID.fromString(rs.getString("account_id"));
                try {
                    Integer places = current(account, row(rs), now).vehicleFields().offeredPassengerSeats();
                    if (places != null) result.put(account, places);
                } catch (AdmissionException unreadable) { /* unknown capacity */ }
            }, args.toArray());
        }
        return java.util.Map.copyOf(result);
    }

    /**
     * K92: the accounts that sent a file for a car another account sent one for too. For a warning to the team only: two
     * drivers may share a taxi. Nothing is locked, no plate leaves this method, a file that cannot be read is passed over.
     */
    public java.util.Set<UUID> accountsSharingACar(Instant now) {
        var first = new java.util.HashMap<String, UUID>();
        var shared = new java.util.HashSet<UUID>();
        jdbc.query("SELECT account_id,id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application "
                + "WHERE gate_hash=? AND submitted_at IS NOT NULL AND key_id=?", rs -> {
            UUID account = UUID.fromString(rs.getString("account_id"));
            VehicleFields fields;
            try { fields = current(account, row(rs), now).vehicleFields(); }
            catch (RuntimeException unreadable) { return; }
            if (fields == null || fields.registration() == null) return;
            UUID other = first.putIfAbsent(fields.registration().replaceAll("[^A-Za-z0-9]", "").toUpperCase(java.util.Locale.ROOT), account);
            if (other != null && !other.equals(account)) { shared.add(other); shared.add(account); }
        }, gate, crypto.keyId());
        return shared;
    }

    /** Founder, 11 December 2026: true when the file the driver works with is a taxi one (his car shows a TAXI sign to the client). */
    public boolean taxiLocked(UUID candidate) {
        requireTransaction();
        Row row = profileRow(candidate);
        return row != null && "taxi".equals(row.category);
    }

    /** The declared vehicle of the driver's open file, inside the caller's transaction, or null without one. */
    public VehicleFields vehicleLocked(UUID candidate, Instant now) {
        requireTransaction();
        Row row = profileRow(candidate);
        return row == null ? null : current(candidate, row, now).vehicleFields();
    }

    /** The vehicle declared in one of the driver's files (a trip keeps the file it was published with), or null. */
    public VehicleFields vehicleOfLocked(UUID candidate, UUID applicationId, Instant now) {
        requireTransaction();
        Row row = owned(candidate, applicationId);
        return row == null ? null : current(candidate, row, now).vehicleFields();
    }

    private static void requireTransaction() {
        if (!org.springframework.transaction.support.TransactionSynchronizationManager.isActualTransactionActive()) {
            throw new AdmissionException(AdmissionException.Code.SERVICE_UNAVAILABLE);
        }
    }
    private record Outcome2<T>(T value, AdmissionException.Code refusal) { }

    /** Examination support, called inside the caller's administrative transaction (gate held). */
    record Examined(UUID candidate, ApplicationView view, Instant submittedAt) {
        @Override public String toString() { return "Examined[REDACTED]"; }
    }

    Examined examinedLocked(UUID applicationId, Instant now) {
        var rows = jdbc.query("SELECT account_id,submitted_at FROM driver_application WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> new Object[] { UUID.fromString(rs.getString(1)), rs.getObject(2, LocalDateTime.class) },
                gate, applicationId.toString());
        if (rows.isEmpty()) return null;
        UUID candidate = (UUID) rows.getFirst()[0];
        LocalDateTime submitted = (LocalDateTime) rows.getFirst()[1];
        Row row = owned(candidate, applicationId);
        return new Examined(candidate, current(candidate, row, now), submitted == null ? null : instant(submitted));
    }

    /**
     * Moves a submitted file after a decision; the vehicle is re-encrypted because its protection is
     * bound to the version. Returns the new version, or -1 when the examined version is stale.
     */
    long decideLocked(UUID candidate, UUID applicationId, long examinedVersion, String toState, Instant now) {
        Row row = owned(candidate, applicationId);
        if (row == null || !"submitted".equals(row.state) || row.version != examinedVersion || row.version == MAX_VERSION) return -1;
        VehicleFields fields = current(candidate, row, now).vehicleFields();
        long next = reencrypt(candidate.toString(), row, fields, now);
        jdbc.update("UPDATE driver_application SET state=?,open_marker=? WHERE gate_hash=? AND id=?",
                toState, "refused".equals(toState) ? null : 1, gate, applicationId.toString());
        // R16: a change of situation ends here — approved, the new file replaces the serving one; refused, nothing changes.
        Row serving = servingApplication(candidate);
        if (serving != null && "approved".equals(toState)) {
            jdbc.update("UPDATE driver_application SET state='replaced',serving_marker=NULL WHERE gate_hash=? AND id=?", gate, serving.id.toString());
        } else if (serving != null && "refused".equals(toState)) {
            jdbc.update("UPDATE driver_application SET serving_marker=NULL,open_marker=1 WHERE gate_hash=? AND id=?", gate, serving.id.toString());
        }
        return next;
    }

    private long reencrypt(String actor, Row row, VehicleFields fields, Instant now) {
        long next = row.version + 1;
        byte[] vehicle = encryptVehicle(actor, row.id, next, now, fields);
        try {
            int changed = jdbc.update("UPDATE driver_application SET version=?,key_id=?,vehicle_cipher=?,updated_at=? WHERE gate_hash=? AND id=? AND version=?",
                    next, crypto.keyId(), vehicle, sql(now), gate, row.id.toString(), row.version);
            if (changed != 1) throw unavailable();
        } finally { Arrays.fill(vehicle, (byte) 0); }
        return next;
    }

    /** Explicitly scheduled by the runtime owner; retains request markers so nothing is reapplied. */
    public int eraseExpiredResponseSecrets() {
        return maintenance.execute(status -> jdbc.update(
                "UPDATE driver_application_command SET response_cipher=NULL WHERE gate_hash=? AND response_cipher IS NOT NULL AND expires_at<=?",
                gate, sql(clock.instant())));
    }

    private Outcome replay(UUID account, String request, String payload, Instant now) {
        var rows = jdbc.query("SELECT payload_mac,key_id,response_cipher,created_at,expires_at FROM driver_application_command WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                (rs, n) -> new CommandRow(rs.getString("payload_mac"), rs.getString("key_id"), rs.getBytes("response_cipher"),
                        instant(rs.getObject("created_at", LocalDateTime.class)), instant(rs.getObject("expires_at", LocalDateTime.class))),
                gate, request);
        if (rows.isEmpty()) return null;
        CommandRow previous = rows.getFirst();
        if (!AdmissionCrypto.equal(previous.payloadMac, payload)) return new Outcome(null, AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
        if (previous.cipher == null || !now.isBefore(previous.expiresAt)) {
            jdbc.update("UPDATE driver_application_command SET response_cipher=NULL WHERE gate_hash=? AND request_mac=? AND response_cipher IS NOT NULL",
                    gate, request);
            return new Outcome(null, AdmissionException.Code.REPLAY_EXPIRED);
        }
        if (!crypto.keyId().equals(previous.keyId)) throw unavailable();
        byte[] plain = crypto.decrypt(previous.cipher, commandAad(account.toString(), request, payload, previous));
        try { return new Outcome(decodeResponse(account, plain), null); }
        finally { Arrays.fill(plain, (byte) 0); }
    }

    private void remember(String actor, String request, String payload, ApplicationView view, Instant now) {
        Instant expires = now.plus(responseLifetime);
        CommandRow created = new CommandRow(payload, crypto.keyId(), null, now, expires);
        byte[] plain = encodeResponse(view);
        byte[] cipher;
        try { cipher = crypto.encrypt(plain, commandAad(actor, request, payload, created)); }
        finally { Arrays.fill(plain, (byte) 0); }
        try {
            jdbc.update("INSERT INTO driver_application_command (request_mac,gate_hash,account_id,payload_mac,key_id,response_cipher,created_at,expires_at) VALUES (?,?,?,?,?,?,?,?)",
                    request, gate, actor, payload, crypto.keyId(), cipher, sql(now), sql(expires));
        } finally { Arrays.fill(cipher, (byte) 0); }
    }

    private Row openApplication(UUID account) {
        return single(jdbc.query("SELECT id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application WHERE gate_hash=? AND account_id=? AND open_marker=1" + PersistentSessionService.rowLock(),
                (rs, n) -> row(rs), gate, account.toString()));
    }
    /** R16: the approved file still serving while a change of situation is examined, or null. */
    private Row servingApplication(UUID account) {
        return single(jdbc.query("SELECT id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application WHERE gate_hash=? AND account_id=? AND serving_marker=1" + PersistentSessionService.rowLock(),
                (rs, n) -> row(rs), gate, account.toString()));
    }
    /** The file the driver works with: the serving one during a change of situation, otherwise the open one. */
    private Row profileRow(UUID account) {
        Row serving = servingApplication(account);
        return serving != null ? serving : openApplication(account);
    }
    private Row owned(UUID account, UUID id) {
        return single(jdbc.query("SELECT id,requested_category,state,version,key_id,vehicle_cipher,created_at,updated_at FROM driver_application WHERE gate_hash=? AND id=? AND account_id=?" + PersistentSessionService.rowLock(),
                (rs, n) -> row(rs), gate, id.toString(), account.toString()));
    }
    private static Row row(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Row(UUID.fromString(rs.getString("id")), rs.getString("requested_category"), rs.getString("state"),
                rs.getLong("version"), rs.getString("key_id"), rs.getBytes("vehicle_cipher"),
                instant(rs.getObject("created_at", LocalDateTime.class)), instant(rs.getObject("updated_at", LocalDateTime.class)));
    }
    private static Row single(List<Row> rows) {
        if (rows.size() > 1) throw unavailable();
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private ApplicationView current(UUID account, Row row, Instant serverTime) {
        if (!crypto.keyId().equals(row.keyId)) throw unavailable();
        byte[] plain = crypto.decrypt(row.cipher, vehicleAad(account.toString(), row.id, row.version, row.updatedAt, row.keyId));
        try {
            VehicleFields fields = VehicleFields.read(new DataInputStream(new ByteArrayInputStream(plain)));
            return view(row.id, account, row.category, row.state, row.version, fields, row.createdAt, row.updatedAt, serverTime, false);
        } catch (IOException hidden) { throw unavailable(); }
        finally { Arrays.fill(plain, (byte) 0); }
    }
    private byte[] encryptVehicle(String actor, UUID id, long version, Instant updated, VehicleFields fields) {
        byte[] plain = encodeVehicle(fields);
        try { return crypto.encrypt(plain, vehicleAad(actor, id, version, updated, crypto.keyId())); }
        finally { Arrays.fill(plain, (byte) 0); }
    }
    private static byte[] encodeVehicle(VehicleFields fields) {
        try {
            var bytes = new ByteArrayOutputStream(); var output = new DataOutputStream(bytes);
            fields.write(output); output.flush(); return bytes.toByteArray();
        } catch (IOException hidden) { throw unavailable(); }
    }
    private byte[] vehicleAad(String actor, UUID id, long version, Instant updated, String keyId) {
        return AdmissionCrypto.aad("waka-admission-vehicle-v1", gate, actor, id.toString(), Long.toString(version),
                updated.toString(), keyId);
    }
    private byte[] commandAad(String actor, String request, String payload, CommandRow row) {
        return AdmissionCrypto.aad("waka-admission-response-v1", gate, actor, request, payload,
                row.keyId, row.createdAt.toString(), row.expiresAt.toString());
    }

    private static ApplicationView view(UUID id, UUID account, String category, String state, long version,
            VehicleFields fields, Instant created, Instant updated, Instant server, boolean replay) {
        return new ApplicationView(id, account, category, state, version, fields, fields.missing(), created, updated, server, replay);
    }
    private static byte[] encodeResponse(ApplicationView view) {
        try {
            var bytes = new ByteArrayOutputStream(); var output = new DataOutputStream(bytes);
            output.writeUTF(view.applicationId.toString()); output.writeUTF(view.requestedCategory);
            output.writeUTF(view.state); output.writeLong(view.version);
            view.vehicleFields.write(output);
            output.writeUTF(view.createdAt.toString()); output.writeUTF(view.updatedAt.toString());
            output.writeUTF(view.serverTime.toString());
            output.flush(); return bytes.toByteArray();
        } catch (IOException hidden) { throw unavailable(); }
    }
    private static ApplicationView decodeResponse(UUID account, byte[] plain) {
        try {
            var input = new DataInputStream(new ByteArrayInputStream(plain));
            UUID id = UUID.fromString(input.readUTF());
            String category = input.readUTF(), state = input.readUTF();
            long version = input.readLong();
            VehicleFields fields = VehicleFields.read(input);
            Instant created = Instant.parse(input.readUTF()), updated = Instant.parse(input.readUTF()),
                    server = Instant.parse(input.readUTF());
            if (input.available() != 0 || version < 1 || version > MAX_VERSION || !STATES.contains(state)
                    || !("taxi".equals(category) || "private".equals(category))) throw unavailable();
            return view(id, account, category, state, version, fields, created, updated, server, true);
        } catch (IOException | IllegalArgumentException hidden) { throw unavailable(); }
    }

    private static ApplicationView unwrap(Outcome outcome) {
        if (outcome.refusal != null) throw new AdmissionException(outcome.refusal);
        return outcome.view;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static AdmissionException invalid() { return new AdmissionException(AdmissionException.Code.INVALID_REQUEST); }
    private static AdmissionException unavailable() { return new AdmissionException(AdmissionException.Code.SERVICE_UNAVAILABLE); }
    @Override public String toString() { return "PersistentDriverApplicationService[REDACTED]"; }
}
