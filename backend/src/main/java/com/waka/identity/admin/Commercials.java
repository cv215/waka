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
 * K92 (founder, 24 December 2026): who signs people up in the street, and « Comment as-tu connu Ouimoon ? ». Since K119
 * (1 January 2027) they are prospectors: a post of the team, with a Ouimoon account ({@link Prospectors}). The commercials of
 * before keep their code and the drivers already counted, until their code is linked to their account.
 * <ul>
 *   <li>Each code has six characters (a sponsor's has eight). The person types it, or scans the QR code; the short name
 *   of whose code it is is shown before it is kept.</li>
 *   <li>« À l'envoi, sans correction »: a driver gives it before the file is first sent, a client before a first ride or
 *   voyage, once; nobody changes it afterwards, the founder included. No route does it.</li>
 *   <li>It takes the place of the sponsor's code: one or the other, the first one kept, never both. Nobody receives anything
 *   here, no amount is kept nor paid.</li>
 *   <li>Drivers and clients are counted apart, and nobody twice: a client who opens a driver's file is a driver from then on.</li>
 *   <li>« Toi, l'adjoint, les finances » read the counts: exactly those who hold PROMOTION_APPROVAL, which comes with their
 *   post, or which the founder gives alone (K104). The names are for those who examine the files too (ADMISSION): the founder
 *   and the deputy. A prospector reads his own people only ({@link #mine}), by a short name.</li>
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
    /** The door somebody came through: the site of the drivers, or the app of the clients. */
    public enum Side { DRIVER, CLIENT }

    /**
     * {@code ask}: the question waits for this account. {@code commercial}: who signed the person up, « Paul E. », or null.
     * {@code codeOpen}: a code may still be given by a driver; {@code clientOpen}: and by a client, before a first ride. An app
     * of before K119 refuses a field it does not know: it is told nothing of the last one ({@link #before}).
     */
    public record WelcomeView(boolean ask, String source, String commercial, boolean codeOpen,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) Boolean clientOpen) {
        public WelcomeView before() { return new WelcomeView(ask, source, commercial, codeOpen, null); }
    }
    public record CommercialName(String name, String city) { }
    public record LinkView(String name, Instant attachedAt, boolean created) { }
    /**
     * The people of one code: the month's and all of them. {@code registered}, {@code sent}, {@code approved}: the drivers, the
     * code kept, the file sent, the file approved; {@code toCheck}: among the month's approved ones. {@code clients}: those who
     * never opened a driver's file; {@code clientsRidden}: of them, after a first ride or voyage. {@code holder}: NONE for a
     * commercial of before, without an account; WORKING, PAUSED, or LEFT when he is no longer a prospector. {@code active}: the
     * code counts people today. {@code accountId}: the prospector's own account while in post, for whoever may open their sheet.
     */
    public record CommercialView(UUID id, String name, String city, String code, boolean active, String holder, UUID accountId, Instant createdAt,
            int registered, int sent, int approved, int toCheck, int allRegistered, int allSent, int allApproved,
            int clients, int clientsRidden, int allClients, int allClientsRidden) {
        @Override public String toString() { return "CommercialView[REDACTED]"; }
    }
    public record SourceCount(String source, int count) { }
    /** {@code mayManage}: may stop or resume a commercial of before. {@code mayReadDrivers}: may open the list of somebody's people. */
    public record MonthView(String month, List<CommercialView> commercials, List<SourceCount> sources, boolean mayManage, boolean mayReadDrivers) { }
    /** {@code name}: null when there is none or the account is closed. {@code fileState}: his latest file's, null without one.
     *  {@code account}: open, suspended or closed. {@code sameCar}: another account sent a file for the same car. {@code side}:
     *  driver or client; {@code firstRideAt}: a client's first ride or voyage, null before. */
    public record DriverView(UUID accountId, String name, String category, String fileState, String account, boolean sameCar, Instant linkedAt,
            Instant sentAt, Instant approvedAt, String side, Instant firstRideAt) {
        @Override public String toString() { return "DriverView[REDACTED]"; }
    }
    public record DriversView(List<DriverView> drivers, boolean more) { }
    /**
     * One person of « Mes inscrits ». {@code name}: « Serge N. », or null; {@code nameKept}: false for somebody who came before
     * they were told that the prospector sees it. {@code closed}: the account is closed, no name will come. {@code side}: driver or client. {@code step}: registered, sent or approved for
     * a driver; registered or ridden for a client.
     */
    public record MyPerson(String name, boolean nameKept, boolean closed, String side, String step, Instant linkedAt) {
        @Override public String toString() { return "MyPerson[REDACTED]"; }
    }
    /** {@code active}: the code counts people today. The {@code month} ones: since the first of the month, in Cameroon. */
    public record MyPeople(String name, String city, String code, boolean active, int drivers, int driversSent, int driversApproved,
            int clients, int clientsRidden, int monthDrivers, int monthClients, List<MyPerson> people, boolean more) {
        @Override public String toString() { return "MyPeople[REDACTED]"; }
    }
    private record Row(String id, String keyId, byte[] name, String city, String code, boolean active, Instant createdAt, String account) { }
    private record Read(boolean manages, boolean examines, Instant at) { }
    private record Outcome<T>(T value, ReferralException.Code refusal) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final String gate;

    public Commercials(PersistentSessionService sessions, PersistentAdminService admin, PersistentProfileService profiles,
            PersistentDriverApplicationService applications, SecureRandom random) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.profiles = Objects.requireNonNull(profiles);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !gate.equals(sessions.identityGateHash())) {
            throw new IllegalArgumentException("COMMERCIAL_DEPENDENCIES_MISMATCH");
        }
        // The team names the prospectors: their codes are drawn by the one who reads them.
        admin.prospectors(new Prospectors(admin, profiles, random));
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

    /** From an app of before K119: the person was not told that the prospector would see a name. */
    public LinkView attach(char[] token, String client, String code) { return attach(token, client, code, null, false); }

    /**
     * Keeps the code, once: a driver before the first sending, a client before a first ride or voyage. The same code again finds
     * the same link and changes nothing. Somebody who already gave a sponsor's code keeps the sponsor. {@code named}: the person
     * has just read that the prospector sees their short name. {@code side} null: an app of before K119, the clients'
     * as well as the drivers', which does not say which one it is. With the clients, then, until they open a driver's file.
     */
    public LinkView attach(char[] token, String client, String code, Side side, boolean named) {
        requireCode(code);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, actor);
            var existing = jdbc.query("SELECT c.id,c.key_id,c.name_cipher,c.city,c.code,c.active,l.linked_at,c.account_id FROM commercial_link l "
                    + "JOIN commercial c ON c.gate_hash=l.gate_hash AND c.id=l.commercial_id WHERE l.gate_hash=? AND l.account_id=?", (rs, n) -> row(rs), gate, actor);
            if (!existing.isEmpty()) {
                // The row's last date is the link's here.
                Row kept = existing.getFirst();
                return kept.code.equals(code) ? new Outcome<>(new LinkView(shown(kept), kept.createdAt, false), null)
                        : new Outcome<LinkView>(null, ReferralException.Code.REFERRER_ALREADY_SET);
            }
            if (sponsored(actor)) return new Outcome<LinkView>(null, ReferralException.Code.REFERRER_ALREADY_SET);
            boolean driver = side == Side.DRIVER || side == null && opened(actor);
            if (sentOnce(actor) || !driver && served(actor)) return new Outcome<LinkView>(null, ReferralException.Code.WINDOW_CLOSED);
            var found = find(actor, code, now);
            if (found.refusal != null) return new Outcome<LinkView>(null, found.refusal);
            jdbc.update("INSERT INTO commercial_link (gate_hash,account_id,commercial_id,linked_at,side,named) VALUES (?,?,?,?,?,?)",
                    gate, actor, found.value.id, sql(now), (driver ? Side.DRIVER : Side.CLIENT).name(), named ? 1 : 0);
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
        var rows = jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at,account_id FROM commercial WHERE gate_hash=? AND code=? AND active=1",
                (rs, n) -> row(rs), gate, code);
        if (!rows.isEmpty() && counts(rows.getFirst())) {
            return actor.equals(rows.getFirst().account) ? new Outcome<>(null, ReferralException.Code.SELF_REFERRAL) : new Outcome<>(rows.getFirst(), null);
        }
        jdbc.update("INSERT INTO referral_attempt (gate_hash,id,account_id,attempted_at) VALUES (?,?,?,?)", gate, UUID.randomUUID().toString(), actor, sql(now));
        return new Outcome<>(null, ReferralException.Code.CODE_NOT_RECOGNIZED);
    }

    /** A commercial of before, or a prospector at work whose code is really his. */
    private boolean counts(Row row) {
        return row.active && (row.account == null || Prospectors.atWork(jdbc, gate, row.account)
                && com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.PROSPECTOR, row.id));
    }

    private WelcomeView view(String account, Instant now) {
        String source = source(account);
        var linked = jdbc.query("SELECT c.id,c.key_id,c.name_cipher,c.city,c.code,c.active,c.created_at,c.account_id FROM commercial_link l "
                + "JOIN commercial c ON c.gate_hash=l.gate_hash AND c.id=l.commercial_id WHERE l.gate_hash=? AND l.account_id=?", (rs, n) -> row(rs), gate, account);
        Integer recent = source != null ? 0 : jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND created_at>?",
                Integer.class, gate, account, sql(now.minus(ASKED_FOR)));
        boolean open = linked.isEmpty() && !sentOnce(account) && !sponsored(account);
        return new WelcomeView(recent != null && recent > 0, source, linked.isEmpty() ? null : shown(linked.getFirst()), open, open && !served(account));
    }
    private String source(String account) {
        var rows = jdbc.queryForList("SELECT source FROM account_welcome WHERE gate_hash=? AND account_id=?", String.class, gate, account);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** A sponsor already kept: the prospector's code does not take their place. */
    private boolean sponsored(String account) {
        Integer links = jdbc.queryForObject("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND account_id=?", Integer.class, gate, account);
        return links != null && links > 0;
    }
    /** A paid service begun or finished: not a new client any more (the rule of a sponsor's code, R12). */
    private boolean served(String account) {
        return com.waka.referrals.ReferralBonuses.firstService(jdbc, gate, account) != null || PersistentReferralService.serviceUnderway(jdbc, gate, account);
    }
    /** A driver's file begun, sent or not. */
    private boolean opened(String account) {
        Integer files = jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=?", Integer.class, gate, account);
        return files != null && files > 0;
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
        return sessions.afterwards(() -> new MonthView(asked.toString(), counted(asked, null, read.at, read.examines), sources(asked), read.manages, read.examines));
    }

    /**
     * A stopped commercial's code is refused at once; the drivers already counted stay. Only somebody without an account: a
     * prospector is put on a break or removed like everybody in the team ({@link AdminTeam}).
     */
    public CommercialView change(char[] token, String client, char[] adminToken, UUID id, boolean active) {
        if (id == null) throw invalid();
        return granted(admin.withAdmin(token, client, adminToken, AdminFunction.DIRECTION, (session, context) -> {
            Instant now = micros(session.serverTime());
            Row row = one(id);
            if (row == null) return new Out<CommercialView>(null, AdminException.Code.NOT_FOUND);
            if (row.account != null) return new Out<CommercialView>(null, AdminException.Code.INVALID_REQUEST);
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
                    + "AND e.action='approve' WHERE f.gate_hash=l.gate_hash AND f.account_id=l.account_id)," + IS_DRIVER + "," + FIRST_RIDE + " "
                    + "FROM commercial_link l JOIN identity_account a ON a.gate_hash=l.gate_hash AND a.id=l.account_id "
                    + "WHERE l.gate_hash=? AND l.commercial_id=? ORDER BY l.linked_at DESC,l.account_id LIMIT " + (DRIVERS_SHOWN + 1), (rs, n) -> {
                String file = rs.getString(5);
                String[] parts = file == null ? new String[] { null, null } : file.split("\\|");
                String account = switch (rs.getString(4)) { case "ACTIVE" -> "open"; case "DISABLED" -> "suspended"; default -> "closed"; };
                return new Object[] { new DriverView(UUID.fromString(rs.getString(1)), null, parts[0], parts[1], account, false, instant(rs.getObject(2, LocalDateTime.class)),
                        instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class)), rs.getBoolean(7) ? "driver" : "client",
                        instant(rs.getObject(8, LocalDateTime.class))), !account.equals("closed") };
            }, gate, id.toString());
            Set<UUID> shared = rows.isEmpty() ? Set.of() : applications.accountsSharingACar(at);
            boolean more = rows.size() > DRIVERS_SHOWN;
            var shown = more ? rows.subList(0, DRIVERS_SHOWN) : rows;
            var names = profiles.namesForReading(shown.stream().filter(r -> (boolean) r[1]).map(r -> ((DriverView) r[0]).accountId()).toList());
            return new DriversView(shown.stream().map(r -> (DriverView) r[0]).map(d -> new DriverView(d.accountId, names.get(d.accountId), d.category,
                    d.fileState, d.account, shared.contains(d.accountId), d.linkedAt, d.sentAt, d.approvedAt, d.side, d.firstRideAt)).toList(), more);
        });
    }

    // ---- The prospector ----

    /**
     * « Mes inscrits »: the code of whoever reads, and the people who came with it. Nothing is asked from the page, so there is
     * nothing to change to read somebody else's. In the journal once a day.
     */
    public MyPeople mine(char[] token, String client, char[] adminToken) {
        record Mine(String commercial, Instant at) { }
        Mine mine = granted(admin.withAdmin(token, client, adminToken, AdminFunction.PROSPECTION, (session, context) -> {
            Instant now = micros(session.serverTime());
            String code = admin.prospectors().codeOf(context.accountId().toString());
            if (code == null) return new Out<Mine>(null, AdminException.Code.NOT_FOUND);
            Integer today = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE object_type='commercial' AND object_ref=? AND occurred_at>? "
                    + "AND event_type='PROSPECTING_READ'", Integer.class, code, sql(now.minus(Duration.ofDays(1))));
            if (today == null || today == 0) audit(now, "PROSPECTING_READ", context, AdminFunction.PROSPECTION, UUID.fromString(code), "OWN_PEOPLE");
            return new Out<>(new Mine(code, now), null);
        }, code -> new Out<Mine>(null, code)));
        return sessions.afterwards(() -> {
            Row row = one(UUID.fromString(mine.commercial));
            int[] c = counts(YearMonth.from(mine.at.atZone(DOUALA)), row.id).getOrDefault(row.id, new int[10]);
            record Person(UUID account, boolean named, boolean closed, boolean driver, String step, Instant at) { }
            var rows = jdbc.query("SELECT l.account_id,l.named=1 AND a.status IN ('ACTIVE','DISABLED')," + IS_DRIVER + ",l.sent_at IS NOT NULL,EXISTS (SELECT 1 "
                    + "FROM driver_application f JOIN admission_decision e ON e.gate_hash=f.gate_hash AND e.application_id=f.id AND e.action='approve' "
                    + "WHERE f.gate_hash=l.gate_hash AND f.account_id=l.account_id)," + FIRST_RIDE + " IS NOT NULL,l.linked_at,l.named,a.status NOT IN ('ACTIVE','DISABLED') FROM commercial_link l "
                    + "JOIN identity_account a ON a.gate_hash=l.gate_hash AND a.id=l.account_id WHERE l.gate_hash=? AND l.commercial_id=? "
                    + "ORDER BY l.linked_at DESC,l.account_id LIMIT " + (DRIVERS_SHOWN + 1), (rs, n) -> {
                boolean driver = rs.getBoolean(3);
                String step = driver ? rs.getBoolean(5) ? "approved" : rs.getBoolean(4) ? "sent" : "registered" : rs.getBoolean(6) ? "ridden" : "registered";
                return new Object[] { new Person(UUID.fromString(rs.getString(1)), rs.getBoolean(2), rs.getBoolean(9), driver, step, instant(rs.getObject(7, LocalDateTime.class))),
                        rs.getBoolean(8) };
            }, gate, row.id);
            boolean more = rows.size() > DRIVERS_SHOWN;
            var shown = more ? rows.subList(0, DRIVERS_SHOWN) : rows;
            var names = profiles.namesForReading(shown.stream().map(one -> (Person) one[0]).filter(Person::named).map(Person::account).toList());
            var people = shown.stream().map(one -> {
                Person person = (Person) one[0];
                String name = names.get(person.account);
                return new MyPerson(name == null || name.isBlank() ? null : Prospectors.shortName(name), (boolean) one[1], person.closed, person.driver ? "driver" : "client",
                        person.step, person.at);
            }).toList();
            return new MyPeople(name(row), row.city, row.code, counts(row), c[3], c[4], c[5], c[8], c[9], c[0], c[6], people, more);
        });
    }

    private CommercialView single(Row row, Instant now) {
        return counted(YearMonth.from(now.atZone(DOUALA)), row.id, now, true).getFirst();
    }

    /** Of a « commercial_link l »: a driver, by the door he came through or by the file he opened since. */
    private static final String IS_DRIVER = "(l.side='DRIVER' OR EXISTS (SELECT 1 FROM driver_application o WHERE o.gate_hash=l.gate_hash AND o.account_id=l.account_id))";
    /** Of a « commercial_link l »: the first ride or voyage a client finished or boarded; null for a driver. */
    private static final String FIRST_RIDE = "(CASE WHEN l.side='CLIENT' THEN (SELECT MIN(w.at) FROM (SELECT r.gate_hash,r.client_account_id,r.ended_at AS at "
            + "FROM ride_reservation r WHERE r.state='finished' UNION ALL SELECT v.gate_hash,v.client_account_id,v.boarded_at FROM voyage_reservation v "
            + "WHERE v.state='boarded') w WHERE w.gate_hash=l.gate_hash AND w.client_account_id=l.account_id) END)";

    /**
     * By code: the drivers registered, sent and approved in the month, then all of them; the clients registered and ridden in
     * the month, then all of them.
     */
    private Map<String, int[]> counts(YearMonth month, String only) {
        LocalDateTime from = sql(month.atDay(1).atStartOfDay(DOUALA).toInstant()), to = sql(month.plusMonths(1).atDay(1).atStartOfDay(DOUALA).toInstant());
        Map<String, int[]> counts = new HashMap<>();
        List<Object> arguments = new ArrayList<>(List.of(from, to, from, to, from, to, from, to, from, to, gate, gate));
        if (only != null) arguments.add(only);
        jdbc.query("SELECT t.commercial_id,SUM(t.driving AND t.linked_at>=? AND t.linked_at<?),SUM(t.driving AND COALESCE(t.sent_at>=? AND t.sent_at<?,0)),"
                + "SUM(t.driving AND COALESCE(t.approved_at>=? AND t.approved_at<?,0)),SUM(t.driving),SUM(t.driving AND t.sent_at IS NOT NULL),"
                + "SUM(t.driving AND t.approved_at IS NOT NULL),SUM(NOT t.driving AND t.linked_at>=? AND t.linked_at<?),"
                + "SUM(NOT t.driving AND COALESCE(t.ridden_at>=? AND t.ridden_at<?,0)),SUM(NOT t.driving),SUM(NOT t.driving AND t.ridden_at IS NOT NULL) "
                + "FROM (SELECT l.commercial_id,l.linked_at,l.sent_at,f.approved_at," + IS_DRIVER + " AS driving," + FIRST_RIDE + " AS ridden_at "
                + "FROM commercial_link l LEFT JOIN (SELECT k.account_id,MIN(d.decided_at) approved_at FROM commercial_link k "
                + "JOIN driver_application a ON a.gate_hash=k.gate_hash AND a.account_id=k.account_id "
                + "JOIN admission_decision d ON d.gate_hash=a.gate_hash AND d.application_id=a.id AND d.action='approve' "
                + "WHERE k.gate_hash=? GROUP BY k.account_id) f ON f.account_id=l.account_id "
                + "WHERE l.gate_hash=?" + (only == null ? "" : " AND l.commercial_id=?") + ") t GROUP BY t.commercial_id", rs -> {
            int[] c = new int[10];
            for (int i = 0; i < 10; i++) c[i] = rs.getInt(i + 2);
            counts.put(rs.getString(1), c);
        }, arguments.toArray());
        return counts;
    }

    /** Those who still work first, then by name. */
    private List<CommercialView> counted(YearMonth month, String only, Instant now, boolean accounts) {
        LocalDateTime from = sql(month.atDay(1).atStartOfDay(DOUALA).toInstant()), to = sql(month.plusMonths(1).atDay(1).atStartOfDay(DOUALA).toInstant());
        Map<String, int[]> counts = counts(month, only);
        Map<String, Integer> doubts = doubts(from, to, now);
        List<CommercialView> out = new ArrayList<>();
        for (Row row : only == null ? jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at,account_id FROM commercial WHERE gate_hash=?", (rs, n) -> row(rs), gate)
                : List.of(Objects.requireNonNull(one(UUID.fromString(only))))) {
            int[] c = counts.getOrDefault(row.id, new int[10]);
            String holder = row.account == null ? "NONE" : Prospectors.atWork(jdbc, gate, row.account) ? "WORKING"
                    : Prospectors.inPost(jdbc, gate, row.account) ? "PAUSED" : "LEFT";
            out.add(new CommercialView(UUID.fromString(row.id), name(row), row.city, row.code, counts(row), holder,
                    accounts && (holder.equals("WORKING") || holder.equals("PAUSED")) ? UUID.fromString(row.account) : null, row.createdAt, c[0], c[1], c[2],
                    doubts.getOrDefault(row.id, 0), c[3], c[4], c[5], c[6], c[7], c[8], c[9]));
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

    private Row one(UUID id) {
        var rows = jdbc.query("SELECT id,key_id,name_cipher,city,code,active,created_at,account_id FROM commercial WHERE gate_hash=? AND id=?", (rs, n) -> row(rs), gate, id.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private static Row row(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Row(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getString(4), rs.getString(5), rs.getInt(6) == 1,
                instant(rs.getObject(7, LocalDateTime.class)), rs.getString(8));
    }
    private String name(Row row) {
        // Erased with the account of the prospector; the people he signed up stay counted.
        if (row.name.length == 0) return "Compte fermé";
        if (!admin.crypto().keyId().equals(row.keyId)) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        return new String(admin.crypto().decrypt(row.name, aad(row.id)), StandardCharsets.UTF_8);
    }
    /** « Paul E. »: enough for the driver to recognize who stands in front of him. */
    private String shown(Row row) { return row.name.length == 0 ? "Compte fermé" : java.util.Objects.requireNonNullElse(Prospectors.shortName(name(row)), "Ouimoon"); }
    private byte[] aad(String id) { return Prospectors.aad(gate, id); }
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
