package com.waka.identity.admin;

import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K92 (founder, 24 December 2026): the commercials who sign drivers up in the street, and « Comment as-tu connu Ouimoon ? ».
 * <ul>
 *   <li>Each commercial has a code of six characters (a sponsor's has eight). The person types it, or scans the commercial's
 *   QR code; the commercial's first name and initial are shown before it is kept.</li>
 *   <li>« À l'envoi, sans correction »: before the driver's file is first sent, once; nobody changes it afterwards, the
 *   founder included. No route does it.</li>
 *   <li>Apart from the referral: a commercial receives nothing here, no amount is kept nor paid.</li>
 *   <li>« Toi, l'adjoint, les finances » read the counts: exactly those who hold PROMOTION_APPROVAL, which comes with their
 *   post, or which the founder gives alone (K104). The drivers' names are for those who examine the files too (ADMISSION): the founder and the deputy. Only the
 *   founder creates, stops or resumes a commercial (DIRECTION, which he may give, K106).</li>
 * </ul>
 * A driver counts as approved the month of the first approval of any of his files, which never moves. Nothing is taken off
 * by itself: {@code toCheck} says how many of them to look at before paying, because the account is suspended or closed, or
 * because another account sent a file for the same car.
 */
public final class Commercials {
    public static final Pattern CODE = Pattern.compile("[" + PersistentReferralService.ALPHABET + "]{6}");
    public static final List<String> SOURCES = List.of("COMMERCIAL", "FRIEND", "DRIVER", "FLYER", "SOCIAL", "SEARCH", "OTHER", "SKIPPED");
    public static final List<String> CITIES = List.of("YAOUNDE", "DOUALA", "OTHER");
    /** The question is asked to a new account only: nobody who already uses Ouimoon is stopped by it. */
    static final Duration ASKED_FOR = Duration.ofDays(7);
    static final int MOST = 500, DRIVERS_SHOWN = 300;
    private static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private static final YearMonth FIRST_MONTH = YearMonth.of(2026, 12);
    /** At least two words, so that the initial can be shown. */
    private static final Pattern NAME = Pattern.compile("\\p{L}[\\p{L}'’.-]{0,38}( \\p{L}[\\p{L}'’.-]{0,38}){1,4}");

    /** {@code ask}: the question waits for this account. {@code commercial}: who signed the person up, « Paul E. », or null. */
    public record WelcomeView(boolean ask, String source, String commercial, boolean codeOpen) { }
    public record CommercialName(String name, String city) { }
    public record LinkView(String name, Instant attachedAt, boolean created) { }
    /** Drivers of one commercial: the month's and all of them. {@code registered}: the code kept, whatever came next.
     *  {@code toCheck}: among the month's approved ones. */
    public record CommercialView(UUID id, String name, String city, String code, boolean active, Instant createdAt,
            int registered, int sent, int approved, int toCheck, int allRegistered, int allSent, int allApproved) {
        @Override public String toString() { return "CommercialView[REDACTED]"; }
    }
    public record SourceCount(String source, int count) { }
    /** {@code mayManage}: may create, stop, resume. {@code mayReadDrivers}: may open the list of a commercial's drivers. */
    public record MonthView(String month, List<CommercialView> commercials, List<SourceCount> sources, boolean mayManage, boolean mayReadDrivers) { }
    /** {@code name}: null when there is none or the account is closed. {@code fileState}: his latest file's, null without one.
     *  {@code account}: open, suspended or closed. {@code sameCar}: another account sent a file for the same car. */
    public record DriverView(UUID accountId, String name, String category, String fileState, String account, boolean sameCar, Instant linkedAt,
            Instant sentAt, Instant approvedAt) {
        @Override public String toString() { return "DriverView[REDACTED]"; }
    }
    public record DriversView(List<DriverView> drivers, boolean more) { }
    private record Row(String id, String keyId, byte[] name, String city, String code, boolean active, Instant createdAt) { }
    private record Read(boolean manages, boolean examines, Instant at) { }
    private record Outcome<T>(T value, ReferralException.Code refusal) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final SecureRandom random;
    private final String gate;

    public Commercials(PersistentSessionService sessions, PersistentAdminService admin, PersistentProfileService profiles,
            PersistentDriverApplicationService applications, SecureRandom random) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.profiles = Objects.requireNonNull(profiles);
        this.applications = Objects.requireNonNull(applications);
        this.random = Objects.requireNonNull(random);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !gate.equals(sessions.identityGateHash())) {
            throw new IllegalArgumentException("COMMERCIAL_DEPENDENCIES_MISMATCH");
        }
    }

    // ---- The person ----

    public WelcomeView welcome(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session ->
                new Outcome<>(view(session.accountId().toString(), session.serverTime()), null)));
    }

    /** The first answer stays: another one, later or from another phone, changes nothing. */
    public WelcomeView answer(char[] token, String client, String source) {
        if (source == null || !SOURCES.contains(source)) throw new ReferralException(ReferralException.Code.INVALID_REQUEST);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            if (source(actor) == null) {
                jdbc.update("INSERT INTO account_welcome (gate_hash,account_id,source,answered_at) VALUES (?,?,?,?)", gate, actor, source, sql(now));
            }
            return new Outcome<>(view(actor, now), null);
        }));
    }

    /** Whose code this is, before it is kept for good. An unknown code and a stopped commercial get the same answer. */
    public CommercialName look(char[] token, String client, String code) {
        requireCode(code);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            var found = find(session.accountId().toString(), code, micros(session.serverTime()));
            return found.refusal != null ? new Outcome<CommercialName>(null, found.refusal)
                    : new Outcome<>(new CommercialName(shown(found.value), found.value.city), null);
        }));
    }

    /** Keeps the commercial, once, before the first sending. The same code again finds the same link and changes nothing. */
    public LinkView attach(char[] token, String client, String code) {
        requireCode(code);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, actor);
            var existing = jdbc.query("SELECT c.id,c.key_id,c.name_cipher,c.city,c.code,c.active,l.linked_at FROM commercial_link l "
                    + "JOIN commercial c ON c.gate_hash=l.gate_hash AND c.id=l.commercial_id WHERE l.gate_hash=? AND l.account_id=?", (rs, n) -> row(rs), gate, actor);
            if (!existing.isEmpty()) {
                // The row's last date is the link's here.
                Row kept = existing.getFirst();
                return kept.code.equals(code) ? new Outcome<>(new LinkView(shown(kept), kept.createdAt, false), null)
                        : new Outcome<LinkView>(null, ReferralException.Code.REFERRER_ALREADY_SET);
            }
            if (sentOnce(actor)) return new Outcome<LinkView>(null, ReferralException.Code.WINDOW_CLOSED);
            var found = find(actor, code, now);
            if (found.refusal != null) return new Outcome<LinkView>(null, found.refusal);
            jdbc.update("INSERT INTO commercial_link (gate_hash,account_id,commercial_id,linked_at) VALUES (?,?,?,?)", gate, actor, found.value.id, sql(now));
            return new Outcome<>(new LinkView(shown(found.value), now, true), null);
        }));
    }

    /** Called with the sending of a driver's file, in its transaction: the first one only is kept. */
    public static void fileSent(JdbcTemplate jdbc, String gate, String account, Instant now) {
        jdbc.update("UPDATE commercial_link SET sent_at=? WHERE gate_hash=? AND account_id=? AND sent_at IS NULL", sql(now), gate, account);
    }

    /** Five codes not recognized in 24 hours, a sponsor's and a commercial's counted together. */
    private Outcome<Row> find(String actor, String code, Instant now) {
        Integer failures = jdbc.queryForObject("SELECT COUNT(*) FROM referral_attempt WHERE gate_hash=? AND account_id=? AND attempted_at>?",
                Integer.class, gate, actor, sql(now.minus(PersistentReferralService.ATTEMPT_WINDOW)));
        if (failures != null && failures >= PersistentReferralService.MAX_FAILED_ATTEMPTS) return new Outcome<>(null, ReferralException.Code.TOO_MANY_ATTEMPTS);
        var rows = jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at FROM commercial WHERE gate_hash=? AND code=? AND active=1",
                (rs, n) -> row(rs), gate, code);
        if (!rows.isEmpty()) return new Outcome<>(rows.getFirst(), null);
        jdbc.update("INSERT INTO referral_attempt (gate_hash,id,account_id,attempted_at) VALUES (?,?,?,?)", gate, UUID.randomUUID().toString(), actor, sql(now));
        return new Outcome<>(null, ReferralException.Code.CODE_NOT_RECOGNIZED);
    }

    private WelcomeView view(String account, Instant now) {
        String source = source(account);
        var linked = jdbc.query("SELECT c.id,c.key_id,c.name_cipher,c.city,c.code,c.active,c.created_at FROM commercial_link l "
                + "JOIN commercial c ON c.gate_hash=l.gate_hash AND c.id=l.commercial_id WHERE l.gate_hash=? AND l.account_id=?", (rs, n) -> row(rs), gate, account);
        Integer recent = source != null ? 0 : jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND created_at>?",
                Integer.class, gate, account, sql(now.minus(ASKED_FOR)));
        return new WelcomeView(recent != null && recent > 0, source, linked.isEmpty() ? null : shown(linked.getFirst()),
                linked.isEmpty() && !sentOnce(account));
    }
    private String source(String account) {
        var rows = jdbc.queryForList("SELECT source FROM account_welcome WHERE gate_hash=? AND account_id=?", String.class, gate, account);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** Any file of this account already sent, whatever became of it. */
    private boolean sentOnce(String account) {
        Integer sent = jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND submitted_at IS NOT NULL",
                Integer.class, gate, account);
        return sent != null && sent > 0;
    }

    // ---- The team ----

    /** {@code month}: « 2026-12 », read in Cameroon's time. */
    public MonthView month(char[] token, String client, char[] adminToken, String month) {
        YearMonth asked = month(month);
        Read read = granted(admin.withAdmin(token, client, adminToken, AdminFunction.PROMOTION_APPROVAL, (session, context) ->
                new Out<>(new Read(context.allows(AdminFunction.DIRECTION), context.allows(AdminFunction.ADMISSION),
                        micros(session.serverTime())), null), code -> new Out<Read>(null, code)));
        return sessions.afterwards(() -> new MonthView(asked.toString(), counted(asked, null, read.at), sources(asked), read.manages, read.examines));
    }

    /** {@code id} is chosen by the page: the same request again creates nothing. The code is drawn here. */
    public CommercialView create(char[] token, String client, char[] adminToken, UUID id, String name, String city) {
        String typed = name == null ? "" : name.strip().replaceAll("\\s+", " ");
        if (id == null || typed.length() > 80 || !NAME.matcher(typed).matches() || city == null || !CITIES.contains(city)) throw invalid();
        return granted(admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) -> {
            Instant now = micros(session.serverTime());
            var existing = one(id);
            if (existing != null) {
                return typed.equals(name(existing)) && city.equals(existing.city) ? new Out<>(single(existing, now), null)
                        : new Out<CommercialView>(null, AdminException.Code.INVALID_REQUEST);
            }
            Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM commercial WHERE gate_hash=?", Integer.class, gate);
            if (count != null && count >= MOST) return new Out<CommercialView>(null, AdminException.Code.TOO_MANY_REQUESTS);
            String code = freeCode();
            if (code == null) return new Out<CommercialView>(null, AdminException.Code.SERVICE_UNAVAILABLE);
            jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,created_by,created_at,updated_at) VALUES (?,?,?,?,?,?,1,?,?,?)",
                    gate, id.toString(), admin.crypto().keyId(), admin.crypto().encrypt(typed.getBytes(StandardCharsets.UTF_8), aad(id.toString())), city, code,
                    context.accountId().toString(), sql(now), sql(now));
            audit(now, "COMMERCIAL_CREATED", context, AdminFunction.DIRECTION, id, "CITY_" + city);
            return new Out<>(single(one(id), now), null);
        }, code -> new Out<CommercialView>(null, code)));
    }

    /** A stopped commercial's code is refused at once; the drivers already counted stay. */
    public CommercialView change(char[] token, String client, char[] adminToken, UUID id, boolean active) {
        if (id == null) throw invalid();
        return granted(admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) -> {
            Instant now = micros(session.serverTime());
            Row row = one(id);
            if (row == null) return new Out<CommercialView>(null, AdminException.Code.NOT_FOUND);
            if (row.active != active) {
                jdbc.update("UPDATE commercial SET active=?,updated_at=? WHERE gate_hash=? AND id=?", active ? 1 : 0, sql(now), gate, id.toString());
                audit(now, active ? "COMMERCIAL_RESUMED" : "COMMERCIAL_STOPPED", context, AdminFunction.DIRECTION, id, "FOUNDER_CHOICE");
            }
            return new Out<>(single(one(id), now), null);
        }, code -> new Out<CommercialView>(null, code)));
    }

    /** Names, the newest first; each reading is in the journal. */
    public DriversView drivers(char[] token, String client, char[] adminToken, UUID id) {
        if (id == null) throw invalid();
        Instant at = granted(admin.withAdmin(token, client, adminToken, AdminFunction.PROMOTION_APPROVAL, (session, context) -> {
            if (!context.allows(AdminFunction.ADMISSION)) return new Out<Instant>(null, AdminException.Code.NOT_AUTHORIZED);
            if (one(id) == null) return new Out<Instant>(null, AdminException.Code.NOT_FOUND);
            audit(micros(session.serverTime()), "COMMERCIAL_DRIVERS_READ", context, AdminFunction.ADMISSION, id, "DRIVER_NAMES");
            return new Out<>(micros(session.serverTime()), null);
        }, code -> new Out<Instant>(null, code)));
        return sessions.afterwards(() -> {
            var rows = jdbc.query("SELECT l.account_id,l.linked_at,l.sent_at,a.status,"
                    + "(SELECT CONCAT(d.requested_category,'|',d.state) FROM driver_application d WHERE d.gate_hash=l.gate_hash AND d.account_id=l.account_id "
                    + "ORDER BY d.created_at DESC,d.id DESC LIMIT 1),"
                    + "(SELECT MIN(e.decided_at) FROM driver_application f JOIN admission_decision e ON e.gate_hash=f.gate_hash AND e.application_id=f.id "
                    + "AND e.action='approve' WHERE f.gate_hash=l.gate_hash AND f.account_id=l.account_id) "
                    + "FROM commercial_link l JOIN identity_account a ON a.gate_hash=l.gate_hash AND a.id=l.account_id "
                    + "WHERE l.gate_hash=? AND l.commercial_id=? ORDER BY l.linked_at DESC,l.account_id LIMIT " + (DRIVERS_SHOWN + 1), (rs, n) -> {
                String file = rs.getString(5);
                String[] parts = file == null ? new String[] { null, null } : file.split("\\|");
                String account = switch (rs.getString(4)) { case "ACTIVE" -> "open"; case "DISABLED" -> "suspended"; default -> "closed"; };
                return new Object[] { new DriverView(UUID.fromString(rs.getString(1)), null, parts[0], parts[1], account, false, instant(rs.getObject(2, LocalDateTime.class)),
                        instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class))), !account.equals("closed") };
            }, gate, id.toString());
            Set<UUID> shared = rows.isEmpty() ? Set.of() : applications.accountsSharingACar(at);
            boolean more = rows.size() > DRIVERS_SHOWN;
            var shown = more ? rows.subList(0, DRIVERS_SHOWN) : rows;
            var names = profiles.namesForReading(shown.stream().filter(r -> (boolean) r[1]).map(r -> ((DriverView) r[0]).accountId()).toList());
            return new DriversView(shown.stream().map(r -> (DriverView) r[0]).map(d -> new DriverView(d.accountId, names.get(d.accountId), d.category,
                    d.fileState, d.account, shared.contains(d.accountId), d.linkedAt, d.sentAt, d.approvedAt)).toList(), more);
        });
    }

    private CommercialView single(Row row, Instant now) {
        return counted(YearMonth.from(now.atZone(DOUALA)), row.id, now).getFirst();
    }

    /** Those who still work first, then by name. */
    private List<CommercialView> counted(YearMonth month, String only, Instant now) {
        LocalDateTime from = sql(month.atDay(1).atStartOfDay(DOUALA).toInstant()), to = sql(month.plusMonths(1).atDay(1).atStartOfDay(DOUALA).toInstant());
        Map<String, int[]> counts = new HashMap<>();
        List<Object> arguments = new ArrayList<>(List.of(from, to, from, to, from, to, gate, gate));
        if (only != null) arguments.add(only);
        jdbc.query("SELECT l.commercial_id,SUM(l.linked_at>=? AND l.linked_at<?),SUM(COALESCE(l.sent_at>=? AND l.sent_at<?,0)),"
                + "SUM(COALESCE(f.approved_at>=? AND f.approved_at<?,0)),COUNT(*),SUM(l.sent_at IS NOT NULL),SUM(f.approved_at IS NOT NULL) "
                + "FROM commercial_link l LEFT JOIN (SELECT k.account_id,MIN(d.decided_at) approved_at FROM commercial_link k "
                + "JOIN driver_application a ON a.gate_hash=k.gate_hash AND a.account_id=k.account_id "
                + "JOIN admission_decision d ON d.gate_hash=a.gate_hash AND d.application_id=a.id AND d.action='approve' "
                + "WHERE k.gate_hash=? GROUP BY k.account_id) f ON f.account_id=l.account_id "
                + "WHERE l.gate_hash=?" + (only == null ? "" : " AND l.commercial_id=?") + " GROUP BY l.commercial_id", rs -> {
            int[] c = new int[6];
            for (int i = 0; i < 6; i++) c[i] = rs.getInt(i + 2);
            counts.put(rs.getString(1), c);
        }, arguments.toArray());
        Map<String, Integer> doubts = doubts(from, to, now);
        List<CommercialView> out = new ArrayList<>();
        for (Row row : only == null ? jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at FROM commercial WHERE gate_hash=?", (rs, n) -> row(rs), gate)
                : List.of(Objects.requireNonNull(one(UUID.fromString(only))))) {
            int[] c = counts.getOrDefault(row.id, new int[6]);
            out.add(new CommercialView(UUID.fromString(row.id), name(row), row.city, row.code, row.active, row.createdAt, c[0], c[1], c[2], doubts.getOrDefault(row.id, 0), c[3], c[4], c[5]));
        }
        out.sort(Comparator.comparing((CommercialView c) -> !c.active()).thenComparing(CommercialView::name, String.CASE_INSENSITIVE_ORDER));
        return List.copyOf(out);
    }

    /** Among those approved in the month, how many to look at before paying, by commercial. */
    private Map<String, Integer> doubts(LocalDateTime from, LocalDateTime to, Instant now) {
        record Approved(String commercial, UUID account, boolean active) { }
        var approved = jdbc.query("SELECT l.commercial_id,l.account_id,i.status FROM commercial_link l "
                + "JOIN identity_account i ON i.gate_hash=l.gate_hash AND i.id=l.account_id "
                + "JOIN driver_application a ON a.gate_hash=l.gate_hash AND a.account_id=l.account_id "
                + "JOIN admission_decision d ON d.gate_hash=a.gate_hash AND d.application_id=a.id AND d.action='approve' "
                + "WHERE l.gate_hash=? GROUP BY l.commercial_id,l.account_id,i.status HAVING MIN(d.decided_at)>=? AND MIN(d.decided_at)<?",
                (rs, n) -> new Approved(rs.getString(1), UUID.fromString(rs.getString(2)), "ACTIVE".equals(rs.getString(3))), gate, from, to);
        if (approved.isEmpty()) return Map.of();
        Set<UUID> shared = applications.accountsSharingACar(now);
        Map<String, Integer> out = new HashMap<>();
        for (var one : approved) if (!one.active || shared.contains(one.account)) out.merge(one.commercial, 1, Integer::sum);
        return out;
    }

    private List<SourceCount> sources(YearMonth month) {
        Map<String, Integer> counts = new HashMap<>();
        jdbc.query("SELECT source,COUNT(*) FROM account_welcome WHERE gate_hash=? AND answered_at>=? AND answered_at<? GROUP BY source",
                rs -> { counts.put(rs.getString(1), rs.getInt(2)); }, gate, sql(month.atDay(1).atStartOfDay(DOUALA).toInstant()),
                sql(month.plusMonths(1).atDay(1).atStartOfDay(DOUALA).toInstant()));
        return SOURCES.stream().map(source -> new SourceCount(source, counts.getOrDefault(source, 0))).toList();
    }

    private String freeCode() {
        for (int attempt = 0; attempt < 5; attempt++) {
            var code = new StringBuilder(6);
            for (int i = 0; i < 6; i++) code.append(PersistentReferralService.ALPHABET.charAt(random.nextInt(PersistentReferralService.ALPHABET.length())));
            Integer taken = jdbc.queryForObject("SELECT COUNT(*) FROM commercial WHERE gate_hash=? AND code=?", Integer.class, gate, code.toString());
            if (taken != null && taken == 0) return code.toString();
        }
        return null;
    }
    private Row one(UUID id) {
        var rows = jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at FROM commercial WHERE gate_hash=? AND id=?", (rs, n) -> row(rs), gate, id.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private static Row row(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Row(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getString(4), rs.getString(5), rs.getInt(6) == 1,
                instant(rs.getObject(7, LocalDateTime.class)));
    }
    private String name(Row row) {
        if (!admin.crypto().keyId().equals(row.keyId)) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        return new String(admin.crypto().decrypt(row.name, aad(row.id)), StandardCharsets.UTF_8);
    }
    /** « Paul E. »: enough for the driver to recognize who stands in front of him. */
    private String shown(Row row) {
        String[] words = name(row).split(" ");
        return words[0] + " " + words[words.length - 1].substring(0, words[words.length - 1].offsetByCodePoints(0, 1)) + ".";
    }
    private byte[] aad(String id) { return AdminCrypto.aad("waka-commercial-name-v1", gate, id); }
    private void audit(Instant now, String event, PersistentAdminService.AdminContext context, AdminFunction function, UUID id, String reason) {
        admin.auditEvent(now, event, context.accountId().toString(), function == AdminFunction.DIRECTION ? context.scope(function) : function.name(), "commercial", id.toString(), reason, context.adminSessionId().toString());
    }
    private static YearMonth month(String value) {
        if (value == null || !value.matches("20[0-9]{2}-(0[1-9]|1[0-2])")) throw invalid();
        YearMonth month = YearMonth.parse(value);
        if (month.isBefore(FIRST_MONTH)) throw invalid();
        return month;
    }
    private static void requireCode(String code) {
        if (code == null || !CODE.matcher(code).matches()) throw new ReferralException(ReferralException.Code.INVALID_REQUEST);
    }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new ReferralException(outcome.refusal);
        return outcome.value;
    }
    private static <T> T granted(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "Commercials[REDACTED]"; }
}
