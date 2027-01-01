package com.waka.identity.admin;

import com.waka.finance.PaymentService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.email.EmailAddress;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * « Personnes » (founder, 21 December 2026: « il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des
 * chauffeurs »): the list of the open accounts, a search, and the full sheet of one person, client or driver. Reads what the
 * server already keeps; the only rows ever written here are the journal and the agent's own daily count.
 * <ul>
 *   <li>The super administrator (HABILITATIONS) reads everything, without a daily count. An agent of ASSISTANCE reads
 *   {@link #DAILY_LISTS} pages or searches and opens {@link #DAILY_SHEETS} different sheets in 24 hours; the addresses are
 *   partly hidden in his list and whole in a sheet. The accounts of the team do not exist for him ({@link AccountSuspensions}).</li>
 *   <li>A closed or erased account is shown to nobody. An unknown, closed or team identifier gives the same 404.</li>
 *   <li>Every page, search and sheet is written to the audit journal: a code and an account identifier, never the words
 *   searched, a name nor an address.</li>
 *   <li>The right, the count and the journal are decided in the common queue, in a few short questions; the reading itself
 *   comes after ({@link PersistentSessionService#afterwards}), beside everybody's bookings and unable to write.</li>
 *   <li>The names are encrypted: a search by name reads them in blocks, the newest accounts first, {@link #NAMES_READ} at
 *   most, and says so when it stopped there.</li>
 * </ul>
 */
public final class PeopleDirectory {
    public static final int PAGE = 30, LATEST = 20, DAILY_SHEETS = 60, DAILY_LISTS = 120, NAMES_READ = 20_000;
    private static final int BLOCK = 1_000, NAME_MIN = 2, NAME_MAX = 80;
    private static final Duration DAY = Duration.ofDays(1);
    private static final Pattern ID = Pattern.compile("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern CURSOR = Pattern.compile("[0-9]{1,17}_" + ID.pattern());

    /**
     * {@code kind}: client, application (a driver's file under way), taxi or private (an approved driver). {@code state}:
     * active or suspended. {@code name}, {@code email}: null when there is none or it cannot be read.
     */
    public record Person(UUID accountId, String name, String email, String kind, boolean team, Instant registeredAt, Instant lastOpenedAt, String state) {
        @Override public String toString() { return "Person[REDACTED]"; }
    }
    /** The open accounts (suspended included), of which drivers approved and the others (clients), and those suspended. */
    public record Totals(long accounts, long clients, long drivers, long suspended) { }
    /**
     * {@code next}: the cursor of the following page, null at the end. {@code capReached}: a search by name stopped after the
     * {@code namesRead} newest accounts, older ones were not read. {@code totals}: with the first page of the list only.
     * {@code remaining}: the pages the agent may still read in 24 hours, null without a limit.
     */
    public record People(List<Person> people, String next, boolean capReached, int namesRead, Totals totals, Integer remaining) {
        @Override public String toString() { return "People[REDACTED]"; }
    }
    /** {@code earningsXaf}: the other pocket, which a client who sponsors people fills too. */
    public record AsClient(int ridesFinished, int ridesCancelled, int voyageSeats, long spentXaf, long heldXaf, long creditXaf, long earningsXaf) { }
    public record Vehicle(String brand, String model, Integer year, String color, String registration, Integer seats) {
        @Override public String toString() { return "Vehicle[REDACTED]"; }
    }
    /**
     * {@code applicationId}: only for an agent who examines the files too (ADMISSION), null otherwise. {@code subscriptionOn}:
     * the founder asks for the subscription; off, nobody's trial or paid days run, so both ends are null and
     * {@code paidDaysLeft} says what he keeps ({@link com.waka.controls.SubscriptionPolicy}).
     */
    public record AsDriver(String category, UUID applicationId, String fileState, Instant submittedAt, Instant updatedAt, Vehicle vehicle,
            boolean subscriptionOn, Instant trialStartedAt, Instant trialEndsAt, Instant paidUntil, int paidDaysLeft, int ridesDriven, int voyagesDriven,
            long earningsXaf, long earnedXaf, long withdrawnXaf) { }
    /** {@code registered}: the account has a verified number; {@code lastDigits}: its two last digits when they can be read. */
    public record WithdrawalNumber(boolean registered, String lastDigits) { }
    public record Incidents(int reported, int against) { }
    /**
     * {@code kind}: ride or voyage; {@code role}: client or driver. A city ride keeps the town it left from only
     * ({@code to} null). {@code priceXaf}: what the client pays; for a voyage driven, the seats sold.
     */
    public record Trip(String kind, String role, Instant at, String from, String to, int seats, long priceXaf, String state) {
        @Override public String toString() { return "Trip[REDACTED]"; }
    }
    /** {@code account}: the state and the suspension, exactly as {@link AccountSuspensions#sheet}. {@code driver}: null without any file.
     *  {@code origin}: the sponsor and the prospector (K119), for the founder only, null for everybody else. */
    public record PersonSheet(UUID accountId, String name, String shownToDrivers, String email, boolean emailVerified, List<String> signIn,
            String kind, Instant registeredAt, Instant lastOpenedAt, List<AccountDevices.Seen> devices, AccountSuspensions.AccountSheet account,
            AsClient client, AsDriver driver, WithdrawalNumber withdrawalNumber, Incidents incidents, List<Trip> latest, Integer remaining,
            GivenSponsors.Origin origin) {
        @Override public String toString() { return "PersonSheet[REDACTED]"; }
    }

    private enum Filter {
        ALL(""), CLIENTS(" AND NOT EXISTS " + APPROVED), DRIVERS(" AND EXISTS " + APPROVED), SUSPENDED("");
        private final String condition;
        Filter(String condition) { this.condition = condition; }
        static Filter of(String code) {
            for (Filter filter : values()) if (filter.name().toLowerCase(Locale.ROOT).equals(code)) return filter;
            throw invalid();
        }
        /**
         * Without this, MySQL reads a page far down the list along the older index of the dates, from the newest account on
         * (measured with 100 000 accounts). The drivers are few: their own files lead to them.
         */
        String accounts() { return " FROM identity_account a" + (this == DRIVERS ? "" : " FORCE INDEX (ix_identity_account_people)"); }
        List<String> statuses() { return this == SUSPENDED ? List.of("DISABLED") : List.of("ACTIVE", "DISABLED"); }
    }
    private static final String APPROVED = "(SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id "
            + "AND d.state='approved' AND (d.open_marker=1 OR d.serving_marker=1))";
    /** The rule of AccountSuspensions: any access or any post makes a member of the team. */
    private static final String NOT_TEAM = " AND NOT EXISTS (SELECT 1 FROM admin_grant g WHERE g.gate_hash=a.gate_hash AND g.account_id=a.id "
            + "AND g.revoked_at IS NULL) AND NOT EXISTS (SELECT 1 FROM admin_staff_post p WHERE p.gate_hash=a.gate_hash AND p.account_id=a.id)";

    /** What is searched: exactly one of an address (its keyed value), an identifier, or the words of a name. */
    private record Wanted(String emailMac, String account, List<String> words) {
        boolean exact() { return words == null; }
        String reason() { return emailMac != null ? "SEARCH_EMAIL" : account != null ? "SEARCH_ACCOUNT" : "SEARCH_NAME"; }
    }
    private record Row(String id, String status, Instant createdAt) { }
    private record Allowed(boolean founder, boolean examines, String actor, Instant now, Integer remaining, AdminException.Code refusal, long retryAfter) {
        static Allowed refused(AdminException.Code code, long retryAfter) { return new Allowed(false, false, null, null, null, code, retryAfter); }
    }
    private record Found(List<Row> rows, String next, boolean capReached) { }

    private final PersistentAdminService admin;
    private final PersistentSessionService sessions;
    private final AccountSuspensions suspensions;
    private final EmailAccounts emails;
    private final PersistentProfileService profiles;
    private final PersistentDriverApplicationService applications;
    private final PaymentService payments;
    private final GivenSponsors sponsors;
    private final int namesRead;
    private final JdbcTemplate jdbc;
    private final String gate;

    /** {@code namesRead}: how many names a search reads at most ({@link #NAMES_READ}). */
    public PeopleDirectory(PersistentAdminService admin, AccountSuspensions suspensions, EmailAccounts emails, PersistentProfileService profiles,
            PersistentDriverApplicationService applications, PaymentService payments, int namesRead) {
        this.admin = Objects.requireNonNull(admin);
        this.suspensions = Objects.requireNonNull(suspensions);
        this.emails = Objects.requireNonNull(emails);
        this.profiles = Objects.requireNonNull(profiles);
        this.applications = Objects.requireNonNull(applications);
        this.payments = Objects.requireNonNull(payments);
        this.sponsors = new GivenSponsors(admin, profiles);
        if (namesRead < 1) throw new IllegalArgumentException("PEOPLE_NAMES_READ");
        this.namesRead = namesRead;
        this.sessions = admin.sessions();
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    // ---- The list and the search ----

    /**
     * One page, the newest accounts first. {@code filter}: all, clients, drivers or suspended. {@code search}: null, or a
     * whole e-mail address, an account identifier, or a part of a name (accents, capitals and the order of the words do not
     * matter). {@code cursor}: the {@code next} of the page before, or null.
     */
    public People list(char[] token, String client, char[] adminToken, String filter, String search, String cursor) {
        Filter asked = Filter.of(filter);
        Object[] after = cursor(cursor);
        Wanted wanted = wanted(search);
        if (wanted != null && wanted.exact() && after != null) throw invalid();
        Allowed allowed = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            String actor = context.accountId().toString(), object = "ALL";
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            Integer remaining = null;
            if (!founder) {
                oneAtATime(actor);
                List<Instant> recent = jdbc.query("SELECT looked_at FROM people_lookup WHERE gate_hash=? AND agent_account_id=? AND kind='list' "
                        + "AND looked_at>? ORDER BY looked_at DESC LIMIT " + DAILY_LISTS, (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)),
                        gate, actor, sql(now.minus(DAY)));
                if (recent.size() >= DAILY_LISTS) return Allowed.refused(AdminException.Code.RATE_LIMITED, wait(now, recent.getLast()));
                count(actor, "list", null, now);
                remaining = DAILY_LISTS - recent.size() - 1;
            }
            if (wanted != null && wanted.exact()) {
                List<Row> found = exact(wanted, asked, founder);
                object = found.isEmpty() ? "NONE" : found.getFirst().id();
            }
            audit(now, context, founder, "PEOPLE_LIST_READ", object, wanted == null ? "LIST_" + asked.name() : wanted.reason());
            return new Allowed(founder, false, actor, now, remaining, null, 0);
        }, code -> Allowed.refused(code, 0)));
        boolean founder = allowed.founder();
        if (wanted != null && !wanted.exact()) {
            Found found = byName(wanted.words(), asked, founder, after);
            // Read again as they are now: an account closed while the names were read is not shown.
            List<Person> people = sessions.afterwards(() -> describe(stillOpen(found.rows(), founder), founder));
            return new People(people, found.next(), found.capReached(), namesRead, null, allowed.remaining());
        }
        return sessions.afterwards(() -> {
            if (wanted != null) return new People(describe(exact(wanted, asked, founder), founder), null, false, namesRead, null, allowed.remaining());
            Found found = cut(page(asked, founder, after, PAGE + 1), false);
            return new People(describe(found.rows(), founder), found.next(), false, namesRead, after == null ? totals(founder) : null, allowed.remaining());
        });
    }

    /** The names of the newest accounts, block by block, each block in its own short reading and matched outside of it. */
    private Found byName(List<String> words, Filter filter, boolean founder, Object[] after) {
        // The pages of one search share the same bound: what the pages before have read counts.
        int left = namesRead - (after == null ? 0 : sessions.afterwards(() -> upTo(filter, founder, after)));
        List<Row> matches = new ArrayList<>();
        Object[] from = after;
        while (left > 0 && matches.size() <= PAGE) {
            int size = Math.min(BLOCK, left);
            Object[] start = from;
            List<Row> rows = new ArrayList<>();
            Map<UUID, String> names = sessions.afterwards(() -> {
                rows.addAll(page(filter, founder, start, size));
                return profiles.namesForReading(rows.stream().map(row -> UUID.fromString(row.id())).toList());
            });
            for (Row row : rows) {
                String name = names.get(UUID.fromString(row.id()));
                if (name != null && matches(name, words)) matches.add(row);
            }
            left -= rows.size();
            if (rows.size() < size) return cut(matches, false);
            from = new Object[] { sql(rows.getLast().createdAt()), rows.getLast().id() };
        }
        if (matches.size() > PAGE) return cut(matches, false);
        Object[] last = from;
        boolean older = !sessions.afterwards(() -> page(filter, founder, last, 1)).isEmpty();
        return new Found(List.copyOf(matches), null, older);
    }

    private static Found cut(List<Row> rows, boolean capReached) {
        if (rows.size() <= PAGE) return new Found(List.copyOf(rows), null, capReached);
        List<Row> shown = List.copyOf(rows.subList(0, PAGE));
        Row last = shown.getLast();
        return new Found(shown, ChronoUnit.MICROS.between(Instant.EPOCH, last.createdAt()) + "_" + last.id(), capReached);
    }

    private List<Row> page(Filter filter, boolean founder, Object[] after, int limit) {
        return jdbc.query(pageSql(filter, founder, after, limit), PeopleDirectory::row, arguments(filter, after));
    }
    static String pageSql(String filter, boolean founder, Object[] after, int limit) { return pageSql(Filter.of(filter), founder, after, limit); }
    /** One range of ix_identity_account_people per state, each already in order: the page costs the same with 100 000 accounts. */
    private static String pageSql(Filter filter, boolean founder, Object[] after, int limit) {
        String order = " DESC LIMIT " + limit;
        return String.join(" UNION ALL ", filter.statuses().stream().map(status -> "(SELECT a.id,a.status,a.created_at"
                + from(status, filter, founder, after) + " ORDER BY a.created_at DESC,a.id" + order + ")").toList()) + " ORDER BY created_at DESC,id" + order;
    }
    private static String from(String status, Filter filter, boolean founder, Object[] after) {
        return filter.accounts() + " WHERE a.gate_hash=? AND a.status='" + status + "'"
                + (after == null ? "" : " AND a.created_at<=? AND (a.created_at<? OR a.id<?)") + filter.condition + (founder ? "" : NOT_TEAM);
    }
    private Object[] arguments(Filter filter, Object[] after) {
        List<Object> arguments = new ArrayList<>();
        for (int i = 0; i < filter.statuses().size(); i++) {
            arguments.add(gate);
            if (after != null) Collections.addAll(arguments, after[0], after[0], after[1]);
        }
        return arguments.toArray();
    }
    /** How many accounts of this list come before the cursor, itself included. */
    private int upTo(Filter filter, boolean founder, Object[] cursor) {
        int count = 0;
        for (String status : filter.statuses()) {
            Integer newer = jdbc.queryForObject("SELECT COUNT(*)" + filter.accounts() + " WHERE a.gate_hash=? AND a.status='" + status + "' AND a.created_at>=? "
                    + "AND (a.created_at>? OR a.id>=?)" + filter.condition + (founder ? "" : NOT_TEAM), Integer.class, gate, cursor[0], cursor[0], cursor[1]);
            count += newer == null ? 0 : newer;
        }
        return count;
    }
    /** At most one account, by the unique index of its address or of its identifier. */
    private List<Row> exact(Wanted wanted, Filter filter, boolean founder) {
        return jdbc.query("SELECT a.id,a.status,a.created_at FROM identity_account a WHERE a.gate_hash=? AND "
                + (wanted.account() == null ? "a.email_lookup_mac=?" : "a.id=?") + " AND a.status IN ('" + String.join("','", filter.statuses()) + "')"
                + filter.condition + (founder ? "" : NOT_TEAM), PeopleDirectory::row, gate, wanted.account() == null ? wanted.emailMac() : wanted.account());
    }
    private List<Row> stillOpen(List<Row> rows, boolean founder) {
        if (rows.isEmpty()) return rows;
        Map<String, Row> now = new HashMap<>();
        jdbc.query("SELECT a.id,a.status,a.created_at FROM identity_account a WHERE a.gate_hash=? AND a.status IN ('ACTIVE','DISABLED') AND a.id IN ("
                + marks(rows.size()) + ")" + (founder ? "" : NOT_TEAM), rs -> { Row row = row(rs, 0); now.put(row.id(), row); }, with(gate, rows.stream().map(Row::id).toList()));
        return rows.stream().map(row -> now.get(row.id())).filter(Objects::nonNull).toList();
    }

    /** The rows as the administration shows them: one question per kind of information, whatever the number of people. */
    private List<Person> describe(List<Row> rows, boolean founder) {
        if (rows.isEmpty()) return List.of();
        List<String> ids = rows.stream().map(Row::id).toList();
        List<UUID> accounts = ids.stream().map(UUID::fromString).toList();
        Map<UUID, String> names = profiles.namesForReading(accounts), addresses = emails.addressesForReading(accounts);
        Map<String, String> kinds = kinds(ids);
        Map<String, Instant> opened = lastOpenings(ids);
        Set<String> team = founder ? team(ids) : Set.of();
        return rows.stream().map(row -> {
            UUID account = UUID.fromString(row.id());
            String address = addresses.get(account);
            return new Person(account, names.get(account), founder || address == null ? address : masked(address), kinds.getOrDefault(row.id(), "client"),
                    team.contains(row.id()), row.createdAt(), opened.get(row.id()), state(row.status()));
        }).toList();
    }

    private Map<String, String> kinds(List<String> ids) {
        Map<String, String> kinds = new HashMap<>();
        jdbc.query("SELECT account_id,state,requested_category FROM driver_application WHERE gate_hash=? AND account_id IN (" + marks(ids.size()) + ") "
                + "AND (open_marker=1 OR serving_marker=1)", rs -> {
            // An approved file wins over the change of situation its driver has under way.
            if ("approved".equals(rs.getString(2))) kinds.put(rs.getString(1), rs.getString(3));
            else kinds.putIfAbsent(rs.getString(1), "application");
        }, with(gate, ids));
        return kinds;
    }

    /** The last time the app said on what it was opened; for an app that never said it, the last use of a session. */
    private Map<String, Instant> lastOpenings(List<String> ids) {
        Map<String, Instant> opened = new HashMap<>();
        jdbc.query("SELECT account_id,MAX(last_seen_at) FROM identity_session WHERE gate_hash=? AND account_id IN (" + marks(ids.size()) + ") GROUP BY account_id",
                rs -> { opened.put(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class))); }, with(gate, ids));
        jdbc.query("SELECT account_id,MAX(seen_at) FROM account_device WHERE gate_hash=? AND account_id IN (" + marks(ids.size()) + ") GROUP BY account_id",
                rs -> { opened.put(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class))); }, with(gate, ids));
        return opened;
    }

    private Set<String> team(List<String> ids) {
        Set<String> team = new HashSet<>(jdbc.queryForList("SELECT account_id FROM admin_grant WHERE gate_hash=? AND revoked_at IS NULL AND account_id IN ("
                + marks(ids.size()) + ")", String.class, with(gate, ids)));
        team.addAll(jdbc.queryForList("SELECT account_id FROM admin_staff_post WHERE gate_hash=? AND account_id IN (" + marks(ids.size()) + ")",
                String.class, with(gate, ids)));
        return team;
    }

    /** Every number is the size of the list its filter gives. */
    private Totals totals(boolean founder) {
        String team = founder ? "" : NOT_TEAM;
        long[] states = new long[2];
        jdbc.query("SELECT a.status,COUNT(*) FROM identity_account a WHERE a.gate_hash=? AND a.status IN ('ACTIVE','DISABLED')" + team + " GROUP BY a.status",
                rs -> { states["ACTIVE".equals(rs.getString(1)) ? 0 : 1] = rs.getLong(2); }, gate);
        Long drivers = jdbc.queryForObject("SELECT COUNT(DISTINCT a.id) FROM driver_application d JOIN identity_account a ON a.gate_hash=d.gate_hash AND a.id=d.account_id "
                + "WHERE d.gate_hash=? AND d.state='approved' AND (d.open_marker=1 OR d.serving_marker=1) AND a.status IN ('ACTIVE','DISABLED')" + team, Long.class, gate);
        long accounts = states[0] + states[1], driving = drivers == null ? 0 : drivers;
        return new Totals(accounts, accounts - driving, driving, states[1]);
    }

    // ---- The sheet ----

    /** Everything the server keeps of one person. The daily count speaks first: it says nothing of the identifier asked. */
    public PersonSheet sheet(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw invalid();
        Allowed allowed = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            String actor = context.accountId().toString(), account = accountId.toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            Integer remaining = null;
            boolean again = founder;
            if (!founder) {
                oneAtATime(actor);
                List<Instant> recent = new ArrayList<>();
                Set<String> opened = new HashSet<>();
                jdbc.query("SELECT looked_at,opened_account_id FROM people_lookup WHERE gate_hash=? AND agent_account_id=? AND kind='sheet' AND looked_at>? "
                        + "ORDER BY looked_at DESC LIMIT " + DAILY_SHEETS, rs -> {
                    recent.add(instant(rs.getObject(1, LocalDateTime.class)));
                    opened.add(rs.getString(2));
                }, gate, actor, sql(now.minus(DAY)));
                again = opened.contains(account);
                if (!again && recent.size() >= DAILY_SHEETS) return Allowed.refused(AdminException.Code.RATE_LIMITED, wait(now, recent.getLast()));
                remaining = DAILY_SHEETS - recent.size() - (again ? 0 : 1);
            }
            if (!suspensions.reaches(now, context, accountId, "PERSON_SHEET_DENIED")) return Allowed.refused(AdminException.Code.NOT_FOUND, 0);
            if (!again) count(actor, "sheet", account, now);
            audit(now, context, founder, "PERSON_SHEET_READ", account, "FULL_SHEET");
            return new Allowed(founder, context.allows(AdminFunction.ADMISSION), actor, now, remaining, null, 0);
        }, code -> Allowed.refused(code, 0)));
        PersonSheet sheet = sessions.afterwards(() -> read(accountId, allowed));
        // Closed, or a member of the team, between the two readings.
        if (sheet == null) throw new AdminException(AdminException.Code.NOT_FOUND);
        return sheet;
    }

    /** K119: the sponsor the founder gives somebody, with the same profiles as the sheets. */
    public GivenSponsors sponsors() { return sponsors; }

    private PersonSheet read(UUID accountId, Allowed allowed) {
        String account = accountId.toString();
        var state = suspensions.shown(accountId, allowed.actor(), allowed.founder(), allowed.now());
        if (state == null) return null;
        record Identity(Instant createdAt, boolean phone, boolean verified, List<String> signIn) { }
        Identity identity = jdbc.queryForObject("SELECT created_at,phone_lookup_mac IS NOT NULL,email_verified_at IS NOT NULL,password_hash IS NOT NULL,"
                + "google_lookup_mac IS NOT NULL FROM identity_account WHERE gate_hash=? AND id=?", (rs, n) -> {
            List<String> ways = new ArrayList<>();
            if (rs.getBoolean(4)) ways.add("email");
            if (rs.getBoolean(5)) ways.add("google");
            // An account of before 4 December 2026, opened with a code by SMS.
            if (ways.isEmpty()) ways.add("phone");
            return new Identity(instant(rs.getObject(1, LocalDateTime.class)), rs.getBoolean(2), rs.getBoolean(3), List.copyOf(ways));
        }, gate, account);
        List<String> one = List.of(account);
        List<AccountDevices.Seen> devices = jdbc.query("SELECT kind,seen_at FROM account_device WHERE gate_hash=? AND account_id=? ORDER BY seen_at DESC,kind",
                (rs, n) -> new AccountDevices.Seen(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)).toString()), gate, account);
        var money = payments.moneyOf(accountId, allowed.now());
        return new PersonSheet(accountId, profiles.namesForReading(List.of(accountId)).get(accountId), profiles.callNameLocked(accountId),
                emails.addressesForReading(List.of(accountId)).get(accountId), identity.verified(), identity.signIn(),
                kinds(one).getOrDefault(account, "client"), identity.createdAt(), lastOpenings(one).get(account), devices, state,
                asClient(account, money), asDriver(accountId, money, allowed),
                new WithdrawalNumber(identity.phone(), identity.phone() ? payments.payoutNumberEnd(accountId) : null), incidents(account),
                latest(account), allowed.remaining(), allowed.founder() ? sponsors.of(accountId, allowed.now()) : null);
    }

    private AsClient asClient(String account, PaymentService.PersonMoney money) {
        Map<String, Integer> rides = new HashMap<>();
        jdbc.query("SELECT state,COUNT(*) FROM ride_reservation WHERE gate_hash=? AND client_account_id=? GROUP BY state",
                rs -> { rides.put(rs.getString(1), rs.getInt(2)); }, gate, account);
        // A ride never paid (« expired ») is neither.
        int cancelled = rides.getOrDefault("cancelled_by_client", 0) + rides.getOrDefault("cancelled_by_driver", 0) + rides.getOrDefault("client_absent", 0);
        int seats = number("SELECT COALESCE(SUM(seats),0) FROM voyage_reservation WHERE gate_hash=? AND client_account_id=? AND state IN ('confirmed','boarded','no_show')", account);
        return new AsClient(rides.getOrDefault("finished", 0), cancelled, seats, money.spentXaf(), money.heldXaf(), money.creditXaf(), money.earningsXaf());
    }

    /** The file he drives with, otherwise the one under way, otherwise the last one; null when he never opened any. */
    private AsDriver asDriver(UUID accountId, PaymentService.PersonMoney money, Allowed allowed) {
        String account = accountId.toString();
        record File(UUID id, String category, String state, Instant submittedAt, Instant updatedAt) { }
        var files = jdbc.query("SELECT id,requested_category,state,submitted_at,updated_at FROM driver_application WHERE gate_hash=? AND account_id=? "
                + "ORDER BY serving_marker IS NULL,open_marker IS NULL,created_at DESC,id LIMIT 1", (rs, n) -> new File(UUID.fromString(rs.getString(1)),
                rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)), instant(rs.getObject(5, LocalDateTime.class))), gate, account);
        if (files.isEmpty()) return null;
        File file = files.getFirst();
        var trial = jdbc.query("SELECT started_at,ends_at FROM driver_trial WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Instant[] { instant(rs.getObject(1, LocalDateTime.class)), instant(rs.getObject(2, LocalDateTime.class)) }, gate, account);
        Instant paidUntil = instant(jdbc.queryForObject("SELECT MAX(ends_at) FROM subscription_period WHERE gate_hash=? AND account_id=? AND state='paid'",
                LocalDateTime.class, gate, account));
        var policy = com.waka.controls.SubscriptionPolicy.read(jdbc, gate);
        Instant trialEndsAt = policy.active() && !trial.isEmpty() ? policy.trialEnd(trial.getFirst()[1]) : null, used = policy.paidUsedUntil(allowed.now());
        int paidDaysLeft = paidUntil == null || !paidUntil.isAfter(used) ? 0
                : (int) Math.ceilDiv(java.time.Duration.between(used, paidUntil).toSeconds(), java.time.Duration.ofDays(1).toSeconds());
        int rides = number("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND driver_account_id=? AND state='finished'", account);
        int voyages = number("SELECT COUNT(*) FROM voyage v WHERE v.gate_hash=? AND v.driver_account_id=? AND EXISTS (SELECT 1 FROM voyage_reservation r "
                + "WHERE r.gate_hash=v.gate_hash AND r.voyage_id=v.id AND r.state='boarded')", account);
        return new AsDriver(file.category(), allowed.examines() ? file.id() : null, file.state(), file.submittedAt(), file.updatedAt(),
                vehicle(accountId, file.id(), allowed.now()), policy.active(), trial.isEmpty() ? null : trial.getFirst()[0], trialEndsAt,
                policy.active() ? paidUntil : null, paidDaysLeft, rides, voyages, money.earningsXaf(), money.earnedXaf(), money.withdrawnXaf());
    }

    /** The car declared in the file, as the examiners read it; null when nothing was declared or it cannot be read. */
    private Vehicle vehicle(UUID account, UUID application, Instant now) {
        VehicleFields car;
        try { car = applications.vehicleOfLocked(account, application, now); }
        catch (RuntimeException unreadable) { return null; }
        if (car == null || car.equals(VehicleFields.EMPTY)) return null;
        return new Vehicle(car.brand(), car.model(), car.year(), car.color(), car.registration(), car.offeredPassengerSeats());
    }

    private Incidents incidents(String account) {
        return new Incidents(number("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND reporter_account_id=?", account),
                number("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND client_account_id=? AND reporter_role='driver'", account)
                        + number("SELECT COUNT(*) FROM incident WHERE gate_hash=? AND driver_account_id=? AND reporter_role='client'", account));
    }

    /** The {@link #LATEST} newest among his rides and voyages, on both sides of the car. */
    private List<Trip> latest(String account) {
        List<Trip> trips = new ArrayList<>();
        for (String role : List.of("client", "driver")) {
            trips.addAll(jdbc.query("SELECT r.created_at,q.city_code,r.seats,r.price_xaf-r.discount_xaf,r.state FROM ride_reservation r "
                    + "LEFT JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id LEFT JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id "
                    + "WHERE r.gate_hash=? AND r." + role + "_account_id=? ORDER BY r.created_at DESC LIMIT " + LATEST, (rs, n) -> new Trip("ride", role,
                    instant(rs.getObject(1, LocalDateTime.class)), rs.getString(2) == null ? null : CameroonCities.label(rs.getString(2)), null,
                    rs.getInt(3), rs.getLong(4), rs.getString(5)), gate, account));
        }
        trips.addAll(jdbc.query("SELECT f.planned_at,f.place,t.place,r.seats,r.total_xaf,r.state FROM voyage_reservation r "
                + "JOIN voyage_stop f ON f.gate_hash=r.gate_hash AND f.voyage_id=r.voyage_id AND f.stop_index=r.from_index "
                + "JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                + "WHERE r.gate_hash=? AND r.client_account_id=? ORDER BY f.planned_at DESC LIMIT " + LATEST, (rs, n) -> new Trip("voyage", "client",
                instant(rs.getObject(1, LocalDateTime.class)), rs.getString(2), rs.getString(3), rs.getInt(4), rs.getLong(5), rs.getString(6)), gate, account));
        String sold = " FROM voyage_reservation r WHERE r.gate_hash=v.gate_hash AND r.voyage_id=v.id AND r.state IN ('confirmed','boarded','no_show'))";
        trips.addAll(jdbc.query("SELECT v.departure_at,f.place,(SELECT t.place FROM voyage_stop t WHERE t.gate_hash=v.gate_hash AND t.voyage_id=v.id "
                + "ORDER BY t.stop_index DESC LIMIT 1),(SELECT COALESCE(SUM(r.seats),0)" + sold + ",(SELECT COALESCE(SUM(r.total_xaf),0)" + sold + ",v.state "
                + "FROM voyage v JOIN voyage_stop f ON f.gate_hash=v.gate_hash AND f.voyage_id=v.id AND f.stop_index=0 "
                + "WHERE v.gate_hash=? AND v.driver_account_id=? ORDER BY v.departure_at DESC LIMIT " + LATEST, (rs, n) -> new Trip("voyage", "driver",
                instant(rs.getObject(1, LocalDateTime.class)), rs.getString(2), rs.getString(3), rs.getInt(4), rs.getLong(5), rs.getString(6)), gate, account));
        trips.sort(Comparator.comparing(Trip::at).reversed());
        return List.copyOf(trips.subList(0, Math.min(LATEST, trips.size())));
    }

    // ---- What was asked ----

    private Wanted wanted(String search) {
        if (search == null) return null;
        String text = search.strip();
        if (text.indexOf('@') >= 0) {
            String address;
            try { address = EmailAddress.normalize(text); }
            catch (RuntimeException wrong) { throw invalid(); }
            return new Wanted(sessions.emailLookupHash(address), null, null);
        }
        if (ID.matcher(text.toLowerCase(Locale.ROOT)).matches()) return new Wanted(null, text.toLowerCase(Locale.ROOT), null);
        if (text.codePointCount(0, text.length()) > NAME_MAX) throw invalid();
        for (int point : text.codePoints().toArray()) {
            int type = Character.getType(point);
            if (type == Character.CONTROL || type == Character.FORMAT || type == Character.SURROGATE || type == Character.LINE_SEPARATOR
                    || type == Character.PARAGRAPH_SEPARATOR) throw invalid();
        }
        String plain = plain(text);
        if (plain.codePoints().filter(Character::isLetterOrDigit).count() < NAME_MIN) throw invalid();
        return new Wanted(null, null, List.of(plain.split(" ")));
    }

    /** Every word searched is somewhere in the name. */
    private static boolean matches(String name, List<String> words) {
        String plain = plain(name);
        return words.stream().allMatch(plain::contains);
    }

    /** Lower case, without accents, one space between the words. */
    static String plain(String text) {
        return Normalizer.normalize(text.toLowerCase(Locale.ROOT).replace("œ", "oe").replace("æ", "ae").replace("ß", "ss"), Normalizer.Form.NFKD)
                .replaceAll("\\p{M}+", "").replaceAll("[\\s\\p{Z}]+", " ").strip();
    }

    /** « pa…@gmail.com »: two letters at most, never the whole part before the @. */
    static String masked(String address) {
        int at = address.lastIndexOf('@');
        return address.substring(0, Math.min(2, Math.max(0, at - 1))) + "…" + address.substring(at);
    }

    /** A cursor given back by a page, or null; anything else is refused. */
    private static Object[] cursor(String value) {
        if (value == null) return null;
        if (!CURSOR.matcher(value).matches()) throw invalid();
        String[] parts = value.split("_");
        return new Object[] { sql(Instant.EPOCH.plus(Long.parseLong(parts[0]), ChronoUnit.MICROS)), parts[1] };
    }

    // ---- The daily count and the journal ----

    /** One reading at a time for one agent: pages sent together cannot each find the last place free. */
    private void oneAtATime(String actor) {
        jdbc.queryForObject("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, actor);
    }
    private void count(String actor, String kind, String account, Instant now) {
        jdbc.update("DELETE FROM people_lookup WHERE gate_hash=? AND agent_account_id=? AND kind IN ('list','sheet') AND looked_at<=?", gate, actor, sql(now.minus(DAY)));
        jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,?,?,?)", gate, actor, kind, account, sql(now));
    }
    /** Until the oldest of the day leaves the count. */
    private static long wait(Instant now, Instant oldest) { return Math.max(1, Duration.between(now, oldest.plus(DAY)).toSeconds()); }

    private void audit(Instant now, PersistentAdminService.AdminContext context, boolean founder, String event, String object, String reason) {
        admin.auditEvent(now, event, context.accountId().toString(), (founder ? AdminFunction.HABILITATIONS : AdminFunction.ASSISTANCE).name(),
                "identity_account", object, reason, context.adminSessionId().toString());
    }

    // ---- Small things ----

    private int number(String sql, String account) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate, account);
        return value == null ? 0 : value;
    }
    private static Row row(java.sql.ResultSet rs, int n) throws java.sql.SQLException {
        return new Row(rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class)));
    }
    private static String state(String status) { return "DISABLED".equals(status) ? "suspended" : "active"; }
    private static String marks(int count) { return String.join(",", Collections.nCopies(count, "?")); }
    private static Object[] with(String gate, Collection<String> ids) {
        List<Object> arguments = new ArrayList<>(List.of(gate));
        arguments.addAll(ids);
        return arguments.toArray();
    }
    private static Allowed unwrap(Allowed allowed) {
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal(), allowed.retryAfter());
        return allowed;
    }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "PeopleDirectory[REDACTED]"; }
}
