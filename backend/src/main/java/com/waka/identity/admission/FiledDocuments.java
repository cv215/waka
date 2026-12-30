package com.waka.identity.admission;

import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.CameroonCities;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import java.text.Collator;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.function.Function;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K101 (founder, 26 December 2026): « fais en sorte que les doc envoyé une fois validé ou non soit ranger et classer et daté
 * et nommé par le nom du chauffeur dans un lot chauffeur + nom de sa ville pareil pour les clients c'est important ». By
 * form: in the administration, one document at a time.
 * <ul>
 *   <li>Two lots: « drivers », who sent a driver's file, and « clients », the others who filmed their identity video. In
 *   each, the town the person first connected from (V118), fixed; then the person, then every document sent, replaced ones
 *   included, with its result and its dates. A file still being filled in is nobody's yet.</li>
 *   <li>Nothing is copied: the files stay where they are, encrypted, and open by the routes that already check and write
 *   each reading. A video erased 30 days after its decision keeps its line.</li>
 *   <li>Exactly what an examiner may already open (ADMISSION): never his own, the founder excepted. The accounts closed or
 *   deleted leave the lots.</li>
 * </ul>
 */
public final class FiledDocuments {
    public static final int PEOPLE_SHOWN = 500, DOCUMENTS_SHOWN = 500, DAILY_PEOPLE = 100;
    static final String DRIVERS = "drivers", CLIENTS = "clients";
    static final Map<String, String> VIEWS = Map.of("PH01", "Photo de la voiture, avant avec la plaque", "PH02", "Photo de la voiture, arrière avec la plaque",
            "PH03", "Photo de la voiture, côté gauche", "PH04", "Photo de la voiture, côté droit", "PH05", "Photo de l’habitacle avant",
            "PH06", "Photo de l’habitacle arrière");

    public record Folder(String lot, String city, String label, int people, int documents) { }
    public record Folders(List<Folder> folders) { }
    /** {@code name}: null when there is none or it cannot be read. */
    public record Person(UUID accountId, String name, int documents, int waiting, int refused, Instant lastSentAt) {
        @Override public String toString() { return "Person[REDACTED]"; }
    }
    public record People(List<Person> people, boolean more) {
        @Override public String toString() { return "People[REDACTED]"; }
    }
    /**
     * {@code kind}: document, photo or video. {@code state}: accepted, refused, waiting, or replaced (by the person, before
     * anybody examined it). {@code available}: its content is still kept.
     */
    public record Filed(UUID id, String kind, String code, String label, String state, Instant sentAt, Instant decidedAt, LocalDate validUntil,
            boolean current, boolean available, String extension) { }
    public record Sheet(UUID accountId, String name, String lot, String city, String cityLabel, List<Filed> documents) {
        @Override public String toString() { return "Sheet[REDACTED]"; }
    }
    private record Out<T>(T value, AdmissionException.Code refusal) { }
    private record Allowed(boolean founder, String agent, Instant now) { }

    /** Everything sent, one line each: who, when, and what became of it. {@code one}: of :account alone, read by its own indexes. */
    private static String sent(boolean one) {
        String of = one ? " AND %s.account_id=:account" : "";
        return "(SELECT d.account_id,d.id,'document' AS kind,d.document_type AS code,d.review_state AS state,d.created_at,d.reviewed_at AS decided_at,"
                + "d.valid_until,d.current_marker,1 AS kept,'jpg' AS extension FROM driver_document d WHERE d.gate_hash=:g" + of.formatted("d")
                // A photo carries no result of its own: the latest one, given with the file or after the approval.
                + " UNION ALL SELECT p.account_id,p.id,'photo',p.photo_view,COALESCE(v.state,'received'),p.created_at,v.decided_at,NULL,p.current_marker,1,'jpg' "
                + "FROM vehicle_photo p LEFT JOIN (SELECT photo,SUBSTRING_INDEX(GROUP_CONCAT(state ORDER BY decided_at DESC),',',1) AS state,MAX(decided_at) AS decided_at FROM ("
                + "SELECT r.file_id AS photo,IF(r.result='acceptable','accepted','to_correct') AS state,c.decided_at FROM admission_photo_review r "
                + "JOIN admission_decision c ON c.gate_hash=r.gate_hash AND c.id=r.decision_id "
                + (one ? "JOIN vehicle_photo q ON q.gate_hash=r.gate_hash AND q.id=r.file_id AND q.account_id=:account " : "") + "WHERE r.gate_hash=:g"
                + " UNION ALL SELECT w.photo_id,w.state,w.decided_at FROM driver_piece_review w WHERE w.gate_hash=:g AND w.photo_id IS NOT NULL AND w.decided_at IS NOT NULL"
                + of.formatted("w") + ") results GROUP BY photo) v ON v.photo=p.id WHERE p.gate_hash=:g" + of.formatted("p")
                // The photos of a change still being prepared are not sent either.
                + " AND NOT EXISTS (SELECT 1 FROM driver_application n WHERE n.gate_hash=p.gate_hash AND n.id=p.application_id AND n.state='draft')"
                + " UNION ALL SELECT i.account_id,i.id,'video','IDENTITY_VIDEO',i.state,i.created_at,i.decided_at,NULL,i.current_marker,"
                + "i.content_erased_at IS NULL AND (i.erase_after IS NULL OR i.erase_after>:now),i.container FROM identity_video i WHERE i.gate_hash=:g" + of.formatted("i") + ")";
    }
    private static final String DRIVER = "EXISTS (SELECT 1 FROM driver_application f WHERE f.gate_hash=a.gate_hash AND f.account_id=a.id AND f.state<>'draft')";
    /** The papers of a file still being filled in are not sent: only a video examined apart shows before it. */
    private static final String FILED = " AND (s.kind='video' OR " + DRIVER + ")", NOT_OWN = " AND a.id<>:agent" + FounderShield.outside("a.gate_hash", "a.id");

    private final PersistentAdminService admin;
    private final PersistentDriverApplicationService applications;
    private final PersistentSessionService sessions;
    private final PersistentProfileService profiles;
    private final org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate named;
    private final JdbcTemplate jdbc;
    private final String gate;

    public FiledDocuments(PersistentSessionService sessions, PersistentAdminService admin, PersistentDriverApplicationService applications,
            PersistentProfileService profiles, JdbcTemplate jdbc) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.applications = Objects.requireNonNull(applications);
        this.profiles = Objects.requireNonNull(profiles);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILED_DOCUMENTS_MISMATCH");
        this.named = new org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate(jdbc);
        this.gate = sessions.identityGateHash();
    }

    /** The first town the person connects from, never moved after; a place outside every town of the list waits for one. */
    public static void fix(JdbcTemplate jdbc, String gate, String account, String city, Instant now) {
        if (CameroonCities.city(city) == null) return;
        jdbc.update("INSERT IGNORE INTO filing_city (gate_hash,account_id,city_code,fixed_at) VALUES (?,?,?,?)", gate, account, city,
                sql(now.truncatedTo(ChronoUnit.MICROS)));
    }

    /** The lots and their towns, the biggest first. */
    public Folders folders(char[] token, String client, char[] adminToken) {
        Allowed allowed = allowed(token, client, adminToken, "LOTS", null, null);
        return sessions.afterwards(() -> new Folders(named.query("SELECT lot,city,COUNT(*) AS people,SUM(documents) AS documents FROM (SELECT IF(" + DRIVER
                + ",'drivers','clients') AS lot,COALESCE(t.city_code,'" + CameroonCities.UNKNOWN + "') AS city,COUNT(*) AS documents FROM " + sent(false)
                + " s JOIN identity_account a ON a.gate_hash=:g AND a.id=s.account_id AND a.status IN ('ACTIVE','DISABLED') "
                + "LEFT JOIN filing_city t ON t.gate_hash=a.gate_hash AND t.account_id=a.id WHERE 1=1" + FILED + (allowed.founder ? "" : NOT_OWN)
                + " GROUP BY a.id,lot,city) q GROUP BY lot,city ORDER BY lot DESC,people DESC,city", parameters(allowed),
                (rs, n) -> new Folder(rs.getString(1), rs.getString(2), label(rs.getString(2)), rs.getInt(3), rs.getInt(4)))));
    }

    /** The people of one lot and town, by name; the ones without a name last. */
    public People people(char[] token, String client, char[] adminToken, String lot, String city) {
        if (!Set.of(DRIVERS, CLIENTS).contains(lot) || city == null || !(CameroonCities.UNKNOWN.equals(city) || CameroonCities.city(city) != null)) {
            throw new AdmissionException(AdmissionException.Code.INVALID_REQUEST);
        }
        Allowed allowed = allowed(token, client, adminToken, "TOWN", lot + ":" + city, null);
        return sessions.afterwards(() -> {
            var parameters = parameters(allowed);
            parameters.put("city", city);
            List<Person> found = named.query("SELECT a.id,COUNT(*),SUM(s.state='received' AND s.current_marker IS NOT NULL),SUM(s.state IN ('to_correct','refused')),MAX(s.created_at) FROM "
                    + sent(false) + " s JOIN identity_account a ON a.gate_hash=:g AND a.id=s.account_id AND a.status IN ('ACTIVE','DISABLED') "
                    + "LEFT JOIN filing_city t ON t.gate_hash=a.gate_hash AND t.account_id=a.id WHERE " + (DRIVERS.equals(lot) ? "" : "NOT ") + DRIVER
                    + " AND COALESCE(t.city_code,'" + CameroonCities.UNKNOWN + "')=:city" + FILED + (allowed.founder ? "" : NOT_OWN)
                    + " GROUP BY a.id ORDER BY MAX(s.created_at) DESC,a.id LIMIT " + (PEOPLE_SHOWN + 1), parameters,
                    (rs, n) -> new Person(UUID.fromString(rs.getString(1)), null, rs.getInt(2), rs.getInt(3), rs.getInt(4), instant(rs, 5)));
            boolean more = found.size() > PEOPLE_SHOWN;
            List<Person> kept = more ? found.subList(0, PEOPLE_SHOWN) : found;
            var names = profiles.namesForReading(kept.stream().map(Person::accountId).toList());
            Collator french = Collator.getInstance(Locale.FRENCH);
            List<Person> shown = new ArrayList<>(kept.stream().map(p -> new Person(p.accountId, names.get(p.accountId), p.documents, p.waiting, p.refused, p.lastSentAt)).toList());
            shown.sort(Comparator.comparing(Person::name, Comparator.nullsLast(french::compare)).thenComparing(Person::accountId));
            return new People(List.copyOf(shown), more);
        });
    }

    /** Every document one person sent, the latest first. */
    public Sheet of(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw new AdmissionException(AdmissionException.Code.INVALID_REQUEST);
        Allowed allowed = allowed(token, client, adminToken, "PERSON", null, accountId);
        Sheet sheet = sessions.afterwards(() -> {
            var parameters = parameters(allowed);
            parameters.put("account", accountId.toString());
            record Who(boolean driver, String city, String category) { }
            var who = named.query("SELECT " + DRIVER + ",t.city_code,(SELECT f.requested_category FROM driver_application f WHERE f.gate_hash=a.gate_hash AND f.account_id=a.id "
                    + "ORDER BY f.serving_marker IS NULL,f.open_marker IS NULL,f.created_at DESC LIMIT 1) FROM identity_account a "
                    + "LEFT JOIN filing_city t ON t.gate_hash=a.gate_hash AND t.account_id=a.id WHERE a.gate_hash=:g AND a.id=:account AND a.status IN ('ACTIVE','DISABLED')"
                    + (allowed.founder ? "" : NOT_OWN), parameters, (rs, n) -> new Who(rs.getBoolean(1), rs.getString(2), rs.getString(3)));
            if (who.isEmpty()) return null;
            Who person = who.getFirst();
            List<Filed> documents = named.query("SELECT s.id,s.kind,s.code,s.state,s.created_at,s.decided_at,s.valid_until,s.current_marker,s.kept,s.extension FROM " + sent(true)
                    + " s" + (person.driver ? "" : " WHERE s.kind='video'") + " ORDER BY s.created_at DESC,s.id LIMIT " + DOCUMENTS_SHOWN, parameters, (rs, n) -> {
                boolean current = rs.getObject(8) != null;
                String state = rs.getString(4);
                return new Filed(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), name(rs.getString(2), rs.getString(3), person.category),
                        switch (state) {
                            case "accepted" -> "accepted";
                            case "to_correct", "refused" -> "refused";
                            default -> current ? "waiting" : "replaced";
                        }, instant(rs, 5), instant(rs, 6), rs.getObject(7, LocalDate.class), current, rs.getBoolean(9), rs.getString(10));
            });
            // A person who sent nothing is in no lot.
            if (documents.isEmpty()) return null;
            String city = person.city == null ? CameroonCities.UNKNOWN : person.city;
            return new Sheet(accountId, profiles.namesForReading(List.of(accountId)).get(accountId), person.driver ? DRIVERS : CLIENTS, city, label(city), documents);
        });
        // Said here: a refusal thrown inside the reading would come out as a service down.
        if (sheet == null) throw new AdmissionException(AdmissionException.Code.NOT_FOUND);
        return sheet;
    }

    private String name(String kind, String code, String category) {
        if ("video".equals(kind)) return "Vidéo d’identité";
        if ("photo".equals(kind)) return VIEWS.getOrDefault(code, code);
        var requirement = applications.requirement(code);
        return requirement == null ? code : requirement.documentFor(category);
    }
    static String label(String city) { return CameroonCities.UNKNOWN.equals(city) ? "Ville inconnue" : CameroonCities.label(city); }

    /**
     * The right, the daily limit and the journal, in the common queue; the reading itself comes after. The journal says which
     * lot and town, or whose documents; nothing is written for somebody the agent may not read.
     */
    private Allowed allowed(char[] token, String client, char[] adminToken, String reason, String town, UUID whose) {
        Out<Allowed> out = admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            String agent = context.accountId().toString(), person = whose == null ? null : whose.toString();
            if (person != null) {
                Integer readable = jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND status IN ('ACTIVE','DISABLED')",
                        Integer.class, gate, person);
                if (readable == null || readable == 0 || (!founder && (person.equals(agent) || FounderShield.covers(jdbc, gate, person, context)))) return new Out<Allowed>(null, AdmissionException.Code.NOT_FOUND);
                if (!founder && !DailyReadings.counted(jdbc, gate, agent, "papers", person, DAILY_PEOPLE, session.serverTime())) return new Out<Allowed>(null, AdmissionException.Code.TOO_MANY_REQUESTS);
            }
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(session.serverTime()), "FILED_DOCUMENTS_READ", agent, "ADMISSION", person == null ? "filed_documents" : "identity_account",
                    person == null ? town : person, reason, "GRANTED", context.adminSessionId().toString());
            return new Out<>(new Allowed(founder, agent, session.serverTime()), null);
        }, code -> new Out<Allowed>(null, switch (code) {
            case NOT_AUTHORIZED -> AdmissionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> AdmissionException.Code.INVALID_ADMIN_SESSION;
            default -> AdmissionException.Code.SERVICE_UNAVAILABLE;
        }));
        if (out.refusal != null) throw new AdmissionException(out.refusal);
        return out.value;
    }
    private Map<String, Object> parameters(Allowed allowed) {
        return new java.util.HashMap<>(Map.of("g", gate, "agent", allowed.agent, "now", sql(allowed.now)));
    }
    private static Instant instant(java.sql.ResultSet rs, int column) throws java.sql.SQLException {
        LocalDateTime value = rs.getObject(column, LocalDateTime.class);
        return value == null ? null : value.toInstant(ZoneOffset.UTC);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "FiledDocuments[REDACTED]"; }
}
