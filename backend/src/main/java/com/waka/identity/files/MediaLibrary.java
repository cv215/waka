package com.waka.identity.files;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admin.StaffPost;
import com.waka.identity.session.PersistentSessionService;
import java.nio.file.Path;
import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * E6 (founder, 5 December 2026): the media library of the marketing, advertising, design and graphic posts (MEDIA).
 * Shared by every holder of MEDIA: each one sees, downloads and adds files; deleting is for the person who sent the
 * file, a chief whose post holds MEDIA, the deputy and the super administrator.
 * <ul>
 *   <li>The bytes are cleaned by {@link MediaSanitizer} and kept encrypted in the private storage, never in a public
 *   folder; the content route serves them only as a download.</li>
 *   <li>Every upload and every deletion is written to the audit journal, with opaque references only.</li>
 *   <li>50 uploads per agent per Douala day and 2 GiB stored for the whole library, both checked again in the
 *   transaction of the insert, under the lock of the identity gate, so parallel uploads cannot pass them.</li>
 *   <li>Decoding and writing the file happen between two short transactions, never while the gate is held.</li>
 *   <li>Second review of E6 (L2, 6 December 2026): the library has its own folder and its own keys, which nothing else
 *   uses, so {@link #sweep} can remove what no live row names without ever touching a driver's file.</li>
 * </ul>
 * Not assembled by default.
 */
public final class MediaLibrary {
    /**
     * {@code width} and {@code height} are null for a PDF; {@code uploadedBy} is the post of the person who sent the file
     * ({@link AdminTeam#postLabels}), never an address or an identifier.
     */
    public record MediaView(UUID id, String name, String contentType, int sizeBytes, Integer width, Integer height,
            String uploadedBy, Instant uploadedAt, boolean mine) {
        @Override public String toString() { return "MediaView[REDACTED]"; }
    }
    /** {@code created} false when the same Idempotency-Key, name and bytes came again. */
    public record Upload(MediaView item, boolean created) { }
    public record Content(byte[] bytes, String contentType, String fileName) {
        @Override public String toString() { return "MediaContent[REDACTED]"; }
    }
    /** The limits: uploads per agent per Douala day, and bytes stored for the whole library. */
    public record Limits(int uploadsPerDay, long totalBytes) {
        public Limits {
            if (uploadsPerDay < 1 || totalBytes < 1) throw new IllegalArgumentException("MEDIA_LIMITS");
        }
        public static Limits standard() { return new Limits(50, 2L * 1024 * 1024 * 1024); }
    }
    /** What one {@link #sweep} removed: files no row names, temporary files, bytes of deleted rows; and what it could not. */
    public record Sweep(int orphans, int temporary, int deleted, int failed) {
        public int removed() { return orphans + temporary + deleted; }
    }
    /** A file is left this long before it counts as abandoned: an upload writes its file before the row that names it. */
    public static final Duration SWEEP_AGE = Duration.ofHours(1);
    /**
     * The library's own folder inside the private files' folder {@code privateFiles}: a subfolder that the drivers'
     * documents and vehicle photos (stored directly in {@code privateFiles}) never use, and the only one {@link #sweep}
     * lists.
     */
    public static Path folder(Path privateFiles) { return privateFiles.resolve("medias"); }
    static final int LIST_LIMIT = 500, NAME_MAX = 80;
    static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private record Outcome<T>(T value, MediaException.Code refusal, long retryAfter) {
        static <T> Outcome<T> of(T value) { return new Outcome<>(value, null, 0); }
        MediaException exception() { return new MediaException(refusal, retryAfter); }
    }
    private record Row(String id, String name, String contentType, int size, Integer width, Integer height, String uploadedBy,
            Instant uploadedAt) {
        MediaView view(String shownName, String actor) {
            return new MediaView(UUID.fromString(id), name, contentType, size, width, height, shownName, uploadedAt, uploadedBy.equals(actor));
        }
    }
    private static final String COLUMNS = "id,name,content_type,size_bytes,width,height,uploaded_by,uploaded_at";

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final PrivateFileStore store;
    private final Limits limits;
    private final String gate;

    public MediaLibrary(PersistentSessionService sessions, PersistentAdminService admin, AdminTeam team, JdbcTemplate jdbc,
            PrivateFileStore store, Limits limits) {
        Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.limits = Objects.requireNonNull(limits);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("MEDIA_DEPENDENCIES_MISMATCH");
        if (store.reusesSessionKey(sessions)) throw new IllegalArgumentException("MEDIA_SESSION_KEY_REUSE");
        this.gate = sessions.identityGateHash();
    }

    /** Newest first, 500 at most, deleted files left out. */
    public List<MediaView> list(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.MEDIA, (session, context) -> {
            String actor = context.accountId().toString();
            List<Row> rows = jdbc.query("SELECT " + COLUMNS + " FROM media_item WHERE gate_hash=? AND deleted_at IS NULL "
                    + "ORDER BY uploaded_at DESC,id DESC LIMIT " + LIST_LIMIT, (rs, n) -> row(rs), gate);
            Map<String, String> names = team.postLabels(rows.stream().map(Row::uploadedBy).toList());
            return Outcome.of(rows.stream().map(row -> row.view(names.get(row.uploadedBy()), actor)).toList());
        }, MediaLibrary::refused));
    }

    /**
     * Adds a file. {@code declaredType} and {@code fileName} come from the multipart part and may only refuse a file;
     * the name shown in the library is {@code rawName}, cleaned.
     */
    public Upload upload(char[] token, String client, char[] adminToken, UUID key, String rawName, byte[] received,
            String declaredType, String fileName) {
        if (key == null || received == null) throw new MediaException(MediaException.Code.INVALID_REQUEST);
        String name = cleanName(rawName);
        if (received.length > MediaSanitizer.MAX_BYTES) throw new MediaException(MediaException.Code.MEDIA_TOO_LARGE);
        String content = store.contentMac("media-received-v1", received);
        // Session, function, a repeated key and both limits first: a refused caller never makes the server decode or write.
        Outcome<Upload> early = admin.withAdmin(token, client, adminToken, AdminFunction.MEDIA, (session, context) -> {
            String actor = context.accountId().toString();
            Outcome<Upload> replay = replay(actor, key, name, content);
            return replay != null ? replay : limits(actor, session.serverTime(), 0);
        }, MediaLibrary::refused);
        if (early.refusal() != null) throw early.exception();
        if (early.value() != null) return early.value();

        MediaSanitizer.Sanitized clean = MediaSanitizer.sanitize(received, declaredType, fileName);
        UUID id = UUID.randomUUID();
        boolean kept = false;
        try {
            try { store.write(id, gate, clean.bytes()); }
            catch (FileException storage) { throw new MediaException(MediaException.Code.SERVICE_UNAVAILABLE); }
            Outcome<Upload> outcome = admin.withAdmin(token, client, adminToken, AdminFunction.MEDIA, (session, context) -> {
                String actor = context.accountId().toString();
                Instant now = session.serverTime();
                Outcome<Upload> replay = replay(actor, key, name, content);
                if (replay != null) return replay;
                // Checked again here, in the transaction of the insert and under the gate lock: the first check was only early.
                Outcome<Upload> limit = limits(actor, now, clean.bytes().length);
                if (limit.refusal() != null) return limit;
                MediaSanitizer.Kind kind = clean.kind();
                jdbc.update("INSERT INTO media_item (gate_hash,id,name,content_type,size_bytes,width,height,key_id,uploaded_by,uploaded_at,request_mac,payload_mac) "
                        + "VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", gate, id.toString(), name, kind.contentType(), clean.bytes().length,
                        clean.width(), clean.height(), store.keyId(), actor, sql(now), requestMac(actor, key), payloadMac(actor, name, content));
                audit(now, "MEDIA_UPLOADED", actor, id, kind.name(), context.adminSessionId());
                String shown = team.postLabels(List.of(actor)).get(actor);
                return Outcome.of(new Upload(new MediaView(id, name, kind.contentType(), clean.bytes().length, clean.width(),
                        clean.height(), shown, now, true), true));
            }, MediaLibrary::refused);
            if (outcome.refusal() != null) throw outcome.exception();
            kept = outcome.value().created();
            return outcome.value();
        } finally {
            Arrays.fill(clean.bytes(), (byte) 0);
            if (!kept) store.deleteQuietly(id);
        }
    }

    /**
     * The bytes of a file still in the library, with the type served and a safe download name. Bytes that the storage no
     * longer gives back (a deletion that went through just after the row was read, for instance) are NOT_FOUND.
     */
    public Content content(char[] token, String client, char[] adminToken, UUID id) {
        if (id == null) throw new MediaException(MediaException.Code.INVALID_REQUEST);
        Outcome<String[]> outcome = admin.withAdmin(token, client, adminToken, AdminFunction.MEDIA, (session, context) -> {
            var rows = jdbc.query("SELECT name,content_type FROM media_item WHERE gate_hash=? AND id=? AND deleted_at IS NULL",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, id.toString());
            return rows.isEmpty() ? new Outcome<String[]>(null, MediaException.Code.NOT_FOUND, 0) : Outcome.of(rows.getFirst());
        }, MediaLibrary::refused);
        if (outcome.refusal() != null) throw outcome.exception();
        MediaSanitizer.Kind kind = MediaSanitizer.Kind.ofContentType(outcome.value()[1]);
        if (kind == null) throw new MediaException(MediaException.Code.SERVICE_UNAVAILABLE);
        byte[] bytes;
        try { bytes = store.read(id, gate); }
        catch (FileException missing) { throw new MediaException(MediaException.Code.NOT_FOUND); }
        return new Content(bytes, kind.contentType(), downloadName(outcome.value()[0]) + "." + kind.extension());
    }

    /**
     * For the person who sent the file, a chief whose post holds MEDIA, the deputy and the super administrator; anyone
     * else holding MEDIA gets POST_NOT_ALLOWED. The row stays without its bytes (the daily limit still counts it); the
     * bytes leave the private storage after the commit.
     */
    public void delete(char[] token, String client, char[] adminToken, UUID id) {
        if (id == null) throw new MediaException(MediaException.Code.INVALID_REQUEST);
        Outcome<Boolean> outcome = admin.withAdmin(token, client, adminToken, AdminFunction.MEDIA, (session, context) -> {
            String actor = context.accountId().toString();
            var rows = jdbc.query("SELECT uploaded_by FROM media_item WHERE gate_hash=? AND id=? AND deleted_at IS NULL FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, id.toString());
            if (rows.isEmpty()) return new Outcome<Boolean>(null, MediaException.Code.NOT_FOUND, 0);
            String basis = deletionBasis(context, actor, rows.getFirst());
            if (basis == null) return new Outcome<Boolean>(null, MediaException.Code.POST_NOT_ALLOWED, 0);
            Instant now = session.serverTime();
            jdbc.update("UPDATE media_item SET deleted_at=?,deleted_by=? WHERE gate_hash=? AND id=? AND deleted_at IS NULL",
                    sql(now), actor, gate, id.toString());
            audit(now, "MEDIA_DELETED", actor, id, basis, context.adminSessionId());
            return Outcome.of(Boolean.TRUE);
        }, MediaLibrary::refused);
        if (outcome.refusal() != null) throw outcome.exception();
        store.deleteQuietly(id);
    }

    /**
     * Second review of E6 (L2, 6 December 2026), every hour: in the library's own folder only, removes the files no live
     * row names and the temporary files of an interrupted write, both once older than {@link #SWEEP_AGE}, and at once the
     * bytes of rows already marked deleted (their removal after the commit may have failed). {@code now}: the time of the
     * files' clock. A file that cannot be removed is counted and tried again at the next sweep; a folder or a link is
     * never touched.
     */
    public Sweep sweep(Instant now) {
        Instant abandoned = Objects.requireNonNull(now).minus(SWEEP_AGE);
        // The files first, then the rows: a file written after the listing waits for the next sweep, and an upload that
        // inserts its row meanwhile left a file younger than an hour.
        List<PrivateFileStore.StoredFile> files = store.files();
        Set<String> live = new HashSet<>(jdbc.queryForList("SELECT id FROM media_item WHERE gate_hash=? AND deleted_at IS NULL", String.class, gate));
        int orphans = 0, temporary = 0, deleted = 0, failed = 0;
        for (PrivateFileStore.StoredFile file : files) {
            UUID id = file.id();
            if (id != null && live.contains(id.toString())) continue;
            boolean old = file.modifiedAt().isBefore(abandoned);
            boolean deletedRow = id != null && count("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND id=? AND deleted_at IS NOT NULL",
                    gate, id.toString()) > 0;
            if (!old && !deletedRow) continue;
            if (!store.delete(file)) { failed++; continue; }
            if (deletedRow) deleted++;
            else if (id == null && file.temporary()) temporary++;
            else orphans++;
        }
        return new Sweep(orphans, temporary, deleted, failed);
    }

    // ---- Rules ----

    /** Why this agent may delete a file of {@code uploader}, or null. */
    private String deletionBasis(PersistentAdminService.AdminContext context, String actor, String uploader) {
        if (actor.equals(uploader)) return "UPLOADER";
        if (context.allows(AdminFunction.HABILITATIONS)) return "SUPER_ADMIN";
        var posts = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)) }, gate, actor);
        if (posts.isEmpty() || posts.getFirst()[0] == null || posts.getFirst()[1] == null
                || !com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.POST, actor)) return null;
        StaffPost post = (StaffPost) posts.getFirst()[0];
        StaffPost.Level level = (StaffPost.Level) posts.getFirst()[1];
        if (post == StaffPost.SUPPLEANT) return "DEPUTY";
        if (level == StaffPost.Level.CHEF && admin.postFunctions(post, level).contains(AdminFunction.MEDIA)) return "CHIEF";
        return null;
    }

    /** Null when the key is new for this agent; otherwise the earlier file, or the refusal. */
    private Outcome<Upload> replay(String actor, UUID key, String name, String content) {
        var rows = jdbc.query("SELECT " + COLUMNS + ",payload_mac,deleted_at FROM media_item WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                (rs, n) -> new Object[] { row(rs), rs.getString("payload_mac"), rs.getObject("deleted_at", LocalDateTime.class) },
                gate, requestMac(actor, key));
        if (rows.isEmpty()) return null;
        Object[] previous = rows.getFirst();
        if (!payloadMac(actor, name, content).equals(previous[1])) {
            return new Outcome<>(null, MediaException.Code.IDEMPOTENCY_KEY_REUSED, 0);
        }
        if (previous[2] != null) return new Outcome<>(null, MediaException.Code.NOT_FOUND, 0);
        Row row = (Row) previous[0];
        return Outcome.of(new Upload(row.view(team.postLabels(List.of(actor)).get(actor), actor), false));
    }

    /** The daily limit of the agent (deleted files included), then the total stored, with {@code size} more bytes. */
    private Outcome<Upload> limits(String actor, Instant now, long size) {
        LocalDate today = LocalDate.ofInstant(now, DOUALA);
        Integer sent = jdbc.queryForObject("SELECT COUNT(*) FROM media_item WHERE gate_hash=? AND uploaded_by=? AND uploaded_at>=?",
                Integer.class, gate, actor, sql(today.atStartOfDay(DOUALA).toInstant()));
        if (sent != null && sent >= limits.uploadsPerDay()) {
            Duration wait = Duration.between(now, today.plusDays(1).atStartOfDay(DOUALA).toInstant());
            return new Outcome<>(null, MediaException.Code.TOO_MANY_REQUESTS, Math.max(1, (wait.toMillis() + 999) / 1000));
        }
        Long stored = jdbc.queryForObject("SELECT COALESCE(SUM(size_bytes),0) FROM media_item WHERE gate_hash=? AND deleted_at IS NULL",
                Long.class, gate);
        long total = stored == null ? 0 : stored;
        if (total >= limits.totalBytes() || total + size > limits.totalBytes()) {
            return new Outcome<>(null, MediaException.Code.MEDIA_LIBRARY_FULL, 0);
        }
        return Outcome.of(null);
    }

    /**
     * 1 to 80 characters once the spaces around are removed. Control characters, the marks that change the reading
     * direction, line separators, a lone half of a surrogate pair and non-characters are refused anywhere.
     */
    static String cleanName(String raw) {
        if (raw == null || raw.length() > 4 * NAME_MAX) throw invalid();
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
            if (hidden(c)) throw invalid();
            if (Character.isHighSurrogate(c)) {
                if (i + 1 >= raw.length() || !Character.isLowSurrogate(raw.charAt(i + 1))) throw invalid();
                i++;
            } else if (Character.isLowSurrogate(c)) throw invalid();
        }
        int start = 0, end = raw.length();
        while (start < end && space(raw.charAt(start))) start++;
        while (end > start && space(raw.charAt(end - 1))) end--;
        String name = raw.substring(start, end);
        if (name.isEmpty() || name.length() > NAME_MAX) throw invalid();
        return name;
    }

    /** ASCII letters, digits, '-' and '_' (accents dropped), other characters as single spaces; "fichier" when nothing is left. */
    static String downloadName(String name) {
        String folded = Normalizer.normalize(name, Normalizer.Form.NFKD);
        StringBuilder safe = new StringBuilder();
        for (int i = 0; i < folded.length() && safe.length() < NAME_MAX; i++) {
            char c = folded.charAt(i);
            if (Character.getType(c) == Character.NON_SPACING_MARK) continue;
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_') safe.append(c);
            else if (!safe.isEmpty() && safe.charAt(safe.length() - 1) != ' ') safe.append(' ');
        }
        String result = safe.toString().trim();
        return result.isEmpty() ? "fichier" : result;
    }

    private static boolean hidden(char c) {
        return c <= 0x1F || (c >= 0x7F && c <= 0x9F) || c == 0x061C || c == 0x200E || c == 0x200F
                || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069) || c == 0x2028 || c == 0x2029
                || c == 0xFEFF || c == 0xFFFE || c == 0xFFFF;
    }

    /** The spaces the administration's trim removes (Unicode White_Space), so it finds the name already trimmed. */
    private static boolean space(char c) {
        return c == ' ' || c == 0xA0 || c == 0x1680 || c == 0x180E || (c >= 0x2000 && c <= 0x200A) || c == 0x202F
                || c == 0x205F || c == 0x3000;
    }

    // ---- Helpers ----

    private String requestMac(String actor, UUID key) { return store.mac("media-request-v1", actor, key.toString()); }
    private String payloadMac(String actor, String name, String content) { return store.mac("media-payload-v1", actor, name, content); }

    /** Opaque references and codes only: never the name of the file or its content. */
    private void audit(Instant now, String event, String actor, UUID id, String reason, UUID adminSession) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, actor, AdminFunction.MEDIA.name(), "media_item", id.toString(), reason, "APPLIED", adminSession.toString());
    }

    private long count(String query, Object... arguments) {
        Long value = jdbc.queryForObject(query, Long.class, arguments);
        return value == null ? 0 : value;
    }

    private static Row row(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Row(rs.getString("id"), rs.getString("name"), rs.getString("content_type"), rs.getInt("size_bytes"),
                rs.getObject("width", Integer.class), rs.getObject("height", Integer.class), rs.getString("uploaded_by"),
                rs.getObject("uploaded_at", LocalDateTime.class).toInstant(ZoneOffset.UTC));
    }
    private static <T> Outcome<T> refused(AdminException.Code code) {
        return new Outcome<>(null, switch (code) {
            case NOT_AUTHORIZED -> MediaException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> MediaException.Code.INVALID_ADMIN_SESSION;
            default -> MediaException.Code.SERVICE_UNAVAILABLE;
        }, 0);
    }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw outcome.exception();
        return outcome.value();
    }
    private static MediaException invalid() { return new MediaException(MediaException.Code.INVALID_REQUEST); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "MediaLibrary[REDACTED]"; }
}
