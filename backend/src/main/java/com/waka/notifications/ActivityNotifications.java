package com.waka.notifications;

import com.waka.identity.admin.CameroonCities;
import com.waka.identity.session.PersistentSessionService;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import java.time.DayOfWeek;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.format.TextStyle;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The notifications that make clients open Ouimoon (founder, 13 December 2026: « 5 notifications minimum par jour et des
 * notifications qui donnent envie de faire une course »), on the website and in the Android app.
 *
 * <p>Each person's day has as many slots as the founder's setting says (5 by default), spread between its hours (8:00 to
 * 20:00 in Douala by default, never at night) with a different moment for each person. At each slot the first kind that
 * fits, on real data only, is sent:
 * <ol>
 *   <li><b>first_ride</b>: the day after a sign-up with no ride yet, once;</li>
 *   <li><b>monthly_offer</b> (K88, founder, 22 December 2026): the person's own offer of the month, once accepted by the
 *       founder and while they agree to « Mes offres sur mesure », with its real amount, rides and last day, once a month;</li>
 *   <li><b>voyage_seats</b>: a published intercity voyage with free seats on a route the person looked for, its real
 *       price and day, once per voyage and at most once a day;</li>
 *   <li><b>drivers_nearby</b>: at rush hours, when at least three drivers are online within 3 km of the person's last
 *       departure (counted per cell of about 1 km: never a driver nor a position), once per rush hour;</li>
 *   <li><b>city_moment</b>: rain announced in the person's town (MET Norway), Friday evening, the end of the month, each once;</li>
 *   <li><b>city_moment / ride_done</b> (founder, 15 December 2026: « une course dans ta ville a été effectuée et toi tu attends
 *       quoi »): a ride really finished in the person's town in the last two hours, someone else's, at least ten minutes ago,
 *       told twice a day at most; the town only, never a place, a person or an exact time;</li>
 *   <li><b>weekly_rides</b>: the real number of rides finished in the person's town over seven days, when it reaches the
 *       founder's threshold, at most once every six days;</li>
 *   <li><b>ride_wish</b>: otherwise a message that is always true and has no figure, never the same as the last eight.</li>
 * </ol>
 * Place names come from Ouimoon's own list of towns only, never from a text someone typed. The payload carries the
 * kind and the notification's own id, nothing about the person. A slot is written before anything leaves, so two rounds
 * or two servers never send it twice. Nothing leaves before the person said yes (« Activer » in the sheet shown once after
 * a first useful action, or the switch « Activité et bons plans » in Compte: push_reminders, off by default since V74),
 * and the switch turns it all off; the ride alerts are separate and untouched.
 */
public final class ActivityNotifications {
    public static final String CHANNEL = PushSender.SILENT_CHANNEL;
    static final java.time.ZoneId DOUALA = NotificationService.DOUALA;
    static final int MIN_DRIVERS = 3;
    static final double NEARBY_KM = 3.0;
    static final Duration MIN_GAP = Duration.ofMinutes(20), RECENT_VISIT = Duration.ofMinutes(20), RECENT_RIDE = Duration.ofMinutes(60),
            HISTORY = Duration.ofDays(35), DEPARTURE_MEMORY = Duration.ofDays(90), ROUTE_MEMORY = Duration.ofDays(60),
            KEPT = Duration.ofDays(90), ROUND_BUDGET = Duration.ofSeconds(120),
            // Security review of 13 December 2026: nothing is sent this close to the end of the sending hours.
            LAST_CALL = Duration.ofMinutes(5);
    static final int STOP_AFTER_FAILURES = 20, WISH_VARIANTS = 16, WISHES_REMEMBERED = 8;
    /** « Une course a été effectuée à Douala »: how fresh, how long after, how often, and from how many the day is told. */
    static final Duration RIDE_DONE_FRESH = Duration.ofHours(2), RIDE_DONE_DELAY = Duration.ofMinutes(10);
    static final int RIDE_DONE_PER_DAY = 2, RIDES_DONE_COUNTED = 3;
    /** « M'envoyer une notification maintenant » (founder, 14 December 2026): three an hour per account, kept ten minutes. */
    static final int TRIALS_PER_HOUR = 3, TRIAL_TTL_SECONDS = 600, TRIALS_REMEMBERED = 50_000;
    static final Duration TRIAL_WINDOW = Duration.ofHours(1);

    /** The founder's setting. No row: 5 a day, 8:00 to 20:00 in Douala, a city's week told from 100 rides. */
    public record Settings(int perDay, int startHour, int endHour, int weeklyRidesMin) {
        public static final Settings DEFAULT = new Settings(5, 8, 20, 100);
        public Settings {
            if (!valid(perDay, startHour, endHour, weeklyRidesMin)) throw new IllegalArgumentException("ACTIVITY_SETTINGS");
        }
        public static boolean valid(int perDay, int startHour, int endHour, int weeklyRidesMin) {
            return perDay >= 0 && perDay <= 10 && startHour >= 7 && startHour <= 19 && endHour >= 9 && endHour <= 21
                    && endHour - startHour >= 2 && weeklyRidesMin >= 1 && weeklyRidesMin <= 1_000_000;
        }
    }

    /** Where the real data comes from; each part may be missing (nothing is then sent of that kind). */
    public record Sources(DriverCells drivers, LastDeparture departures, OpenSeats seats, RainForecast rain) {
        public interface DriverCells { List<PersistentRideService.DriverCell> cells(Instant now); }
        public interface LastDeparture { int[] cell(UUID account, Instant since); }
        public interface OpenSeats { List<PersistentVoyageService.OpenSection> sections(Instant now, Instant from, Instant to); }
        public Sources {
            rain = rain == null ? RainForecast.NONE : rain;
        }
        public static Sources of(PersistentRideService rides, PersistentQuoteService quotes, PersistentVoyageService voyages, RainForecast rain) {
            return new Sources(rides == null ? null : rides::onlineDriverCells, quotes == null ? null : quotes::lastDepartureCell,
                    voyages == null ? null : voyages::openSections, rain);
        }
    }

    /** What a round did. */
    public record Round(int sent, int failed, int none, int skipped, boolean stopped) { }
    /** How a trial ended: taken by this phone's push service, failed there, not a phone of this account with the switch on, too many. */
    public enum Trial { SENT, FAILED, NOT_REGISTERED, TOO_MANY }

    /** What is about to be sent: its kind, its variant, what it was about, and its texts. */
    record Choice(String kind, String variant, String ref, String title, String body, int ttlSeconds) { }
    private record Past(String kind, String variant, String ref, Instant at) { }
    private record Person(String id, String language, int countToday, Instant lastToday, Instant createdAt) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final NotificationService notifications;
    private final Sources sources;
    private final String gate;
    private List<PersistentVoyageService.OpenSection> sections;
    private Instant sectionsAt;
    private Map<String, Integer> cityRides;
    private Instant cityRidesAt;
    private Instant sweptAt;
    /** The trials of the last hour by account, in memory only (forgotten within the hour); guarded by itself, not by the rounds. */
    private final Map<String, List<Instant>> trials = new HashMap<>();
    private Instant trialsSweptAt;

    public ActivityNotifications(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications, Sources sources) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("ACTIVITY_MISMATCH");
        this.notifications = Objects.requireNonNull(notifications);
        this.sources = Objects.requireNonNull(sources);
        this.gate = sessions.identityGateHash();
    }

    // ---- The founder's setting ----

    public Settings settings() {
        var rows = jdbc.query("SELECT per_day,start_hour,end_hour,weekly_rides_min FROM activity_notification_setting WHERE gate_hash=?",
                (rs, n) -> new Settings(rs.getInt(1), rs.getInt(2), rs.getInt(3), rs.getInt(4)), gate);
        return rows.isEmpty() ? Settings.DEFAULT : rows.getFirst();
    }

    // ---- What the app tells ----

    /**
     * The app says a notification was opened: only the caller's own, once. Another person's id, an unknown one and a
     * second report all end the same way, so nothing can be learnt from it.
     */
    public void opened(char[] token, String client, UUID id) {
        if (id == null) throw new NotificationService.NotificationException(NotificationService.NotificationException.Code.INVALID_REQUEST);
        sessions.withAuthenticatedSession(token, client, session -> jdbc.update("UPDATE activity_notification_sent SET opened_at=? "
                + "WHERE gate_hash=? AND id=? AND account_id=? AND state='sent' AND opened_at IS NULL",
                sql(micros(session.serverTime())), gate, id.toString(), session.accountId().toString()));
    }

    /**
     * Founder, 14 December 2026 (« fais un test réel pour que je puisse vérifier »): « M'envoyer une notification
     * maintenant » in Compte, Notifications. One real notification, the one the rounds would choose for the person now,
     * to this phone or browser only and right away, at any hour since the person asks for it. Only a phone of the
     * caller's own account, with « Activité et bons plans » on; three an hour per account. It is not one of the day's
     * notifications (nothing is written), carries no id (its opening is not counted), and its push service keeps it ten
     * minutes at most. Never call it inside a transaction: it waits for the push service.
     */
    public Trial trial(char[] token, String client, String deviceToken) {
        if (deviceToken == null || !NotificationService.DEVICE_TOKEN.matcher(deviceToken).matches()) {
            throw new NotificationService.NotificationException(NotificationService.NotificationException.Code.INVALID_REQUEST);
        }
        record Caller(String id, Instant now) { }
        Caller caller = sessions.withAuthenticatedSession(token, client,
                session -> new Caller(session.accountId().toString(), micros(session.serverTime())));
        Instant now = caller.now();
        LocalDate today = now.atZone(DOUALA).toLocalDate();
        List<Person> found = jdbc.query("SELECT a.id, COALESCE(p.language,'fr') AS language, a.created_at,"
                + " (SELECT COUNT(*) FROM activity_notification_sent s WHERE s.gate_hash=a.gate_hash AND s.account_id=a.id AND s.slot_day=?) AS today"
                + " FROM identity_account a JOIN notification_preference p ON p.gate_hash=a.gate_hash AND p.account_id=a.id AND p.push_reminders=1"
                + " WHERE a.gate_hash=? AND a.id=? AND a.status='ACTIVE'",
                (rs, n) -> new Person(rs.getString("id"), rs.getString("language"), rs.getInt("today"), null,
                        instant(rs.getObject("created_at", LocalDateTime.class))), today, gate, caller.id());
        if (found.isEmpty()) return Trial.NOT_REGISTERED;
        int earlier = trialAllowed(caller.id(), now);
        if (earlier < 0) return Trial.TOO_MANY;
        Person person = found.getFirst();
        // Another always-true message for each trial of the hour, as the day's next slots would give.
        Choice choice = choose(new Person(person.id, person.language, person.countToday + earlier, null, person.createdAt), today, now, settings());
        PushSender.Message message = new PushSender.Message(choice.title, choice.body, choice.kind, Map.of(), CHANNEL, TRIAL_TTL_SECONDS, false);
        return switch (notifications.deliverTo(UUID.fromString(caller.id()), deviceToken, message, now)) {
            case SENT -> Trial.SENT;
            case FAILED -> Trial.FAILED;
            case NONE -> Trial.NOT_REGISTERED;
        };
    }

    /** The account's trials in the last hour before this one, this one counted; -1 when three were already sent. */
    private int trialAllowed(String account, Instant now) {
        synchronized (trials) {
            Instant since = now.minus(TRIAL_WINDOW);
            // Swept once a minute (security review of 14 December 2026): nothing of an account stays past the hour, even
            // in memory, and a full map is never walked at every request.
            if (trialsSweptAt == null || !now.isBefore(trialsSweptAt.plusSeconds(60)) || now.isBefore(trialsSweptAt)) {
                trials.values().removeIf(times -> times.isEmpty() || !times.getLast().isAfter(since));
                trialsSweptAt = now;
            }
            if (trials.size() >= TRIALS_REMEMBERED && !trials.containsKey(account)) return -1;
            List<Instant> times = trials.computeIfAbsent(account, key -> new ArrayList<>());
            times.removeIf(at -> !at.isAfter(since));
            if (times.size() >= TRIALS_PER_HOUR) return -1;
            times.add(now);
            return times.size() - 1;
        }
    }

    /**
     * The app says the person looked for an intercity route between two towns of Ouimoon's list (never the typed text).
     * Five routes at most per person, the most recent kept.
     */
    public void rememberRoute(char[] token, String client, String fromCity, String toCity) {
        if (CameroonCities.city(fromCity) == null || CameroonCities.city(toCity) == null || fromCity.equals(toCity)) {
            throw new NotificationService.NotificationException(NotificationService.NotificationException.Code.INVALID_REQUEST);
        }
        sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            jdbc.update("INSERT INTO voyage_route_interest (gate_hash,account_id,from_city,to_city,searched_at) VALUES (?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE searched_at=VALUES(searched_at)", gate, actor, fromCity, toCity, sql(now));
            List<String[]> older = jdbc.query("SELECT from_city,to_city FROM voyage_route_interest WHERE gate_hash=? AND account_id=? "
                    + "ORDER BY searched_at DESC,from_city,to_city LIMIT 100 OFFSET 5", (rs, n) -> new String[] { rs.getString(1), rs.getString(2) },
                    gate, actor);
            for (String[] route : older) {
                jdbc.update("DELETE FROM voyage_route_interest WHERE gate_hash=? AND account_id=? AND from_city=? AND to_city=?",
                        gate, actor, route[0], route[1]);
            }
            return null;
        });
    }

    // ---- The rounds ----

    /** One round (every five minutes): the slots that are due get their notification. Never inside a transaction. */
    public synchronized Round run(Instant at, int limit) {
        Instant now = micros(at);
        Settings settings = settings();
        ZonedDateTime local = now.atZone(DOUALA);
        sweep(now);
        if (!notifications.pushConfigured() || settings.perDay() == 0 || limit < 1 || local.getHour() < settings.startHour() || local.getHour() >= settings.endHour()) {
            return new Round(0, 0, 0, 0, false);
        }
        LocalDate today = local.toLocalDate();
        Instant dayStart = today.atStartOfDay(DOUALA).toInstant();
        // Security review of 13 December 2026: a phone that comes back online later still shows a notification its push
        // service kept, so none may outlive the sending hours (never at night). The round's own length is counted too.
        long secondsLeft = Duration.between(now, today.atTime(settings.endHour(), 0).atZone(DOUALA).toInstant()).minus(ROUND_BUDGET).getSeconds();
        if (secondsLeft < LAST_CALL.getSeconds()) return new Round(0, 0, 0, 0, false);
        List<Person> people = new ArrayList<>();
        // Active accounts with a phone or browser, that said yes to « Activité et bons plans » (the sheet's « Activer » or
        // the switch in Compte: never by default), not approved drivers, signed up before today, with slots left today.
        // The day's notifications are read in one pass (index ix_activity_sent_day, V75), never once per account: the load
        // check of 13 December 2026 saw that per-account reading pass 5 seconds with 2 500 accounts.
        jdbc.query("SELECT a.id, COALESCE(p.language,'fr') AS language, a.created_at, COALESCE(s.today,0) AS today, s.last_at"
                + " FROM identity_account a JOIN notification_preference p ON p.gate_hash=a.gate_hash AND p.account_id=a.id AND p.push_reminders=1"
                + " LEFT JOIN (SELECT account_id, COUNT(*) AS today, MAX(created_at) AS last_at FROM activity_notification_sent"
                + " WHERE gate_hash=? AND slot_day=? GROUP BY account_id) s ON s.account_id=a.id"
                + " WHERE a.gate_hash=? AND a.status='ACTIVE' AND a.created_at<? AND COALESCE(s.today,0)<?"
                + " AND EXISTS (SELECT 1 FROM push_device d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id)"
                + " AND NOT EXISTS (SELECT 1 FROM driver_application x WHERE x.gate_hash=a.gate_hash AND x.account_id=a.id AND x.state='approved')"
                + " ORDER BY a.id LIMIT 20000",
                rs -> {
                    LocalDateTime last = rs.getObject("last_at", LocalDateTime.class);
                    people.add(new Person(rs.getString("id"), rs.getString("language"), rs.getInt("today"),
                            last == null ? null : instant(last), instant(rs.getObject("created_at", LocalDateTime.class))));
                },
                gate, java.sql.Date.valueOf(today), gate, sql(dayStart), settings.perDay());
        int sent = 0, failed = 0, none = 0, skipped = 0, failuresInRow = 0;
        long started = System.nanoTime();
        for (Person person : people) {
            if (sent + failed + none >= limit) break;
            if (System.nanoTime() - started > ROUND_BUDGET.toNanos()) return new Round(sent, failed, none, skipped, true);
            // The time the round has already taken counts too (second security review, 13 December 2026).
            long left = secondsLeft - (System.nanoTime() - started) / 1_000_000_000L;
            if (left < LAST_CALL.getSeconds()) return new Round(sent, failed, none, skipped, false);
            if (!due(person, today, now, settings)) continue;
            String claimed = null;
            try {
                if (busy(person.id, now)) { skipped++; continue; }
                Choice choice = choose(person, today, now, settings);
                claimed = claim(person, today, choice, now);
                if (claimed == null) continue;
                PushSender.Message message = new PushSender.Message(choice.title, choice.body, choice.kind, Map.of("id", claimed),
                        CHANNEL, (int) Math.min(choice.ttlSeconds, left), false);
                NotificationService.Delivery delivery = notifications.deliver(UUID.fromString(person.id), message, now);
                String state = switch (delivery) { case SENT -> "sent"; case FAILED -> "failed"; case NONE -> "none"; };
                jdbc.update("UPDATE activity_notification_sent SET state=? WHERE gate_hash=? AND id=?", state, gate, claimed);
                switch (delivery) {
                    case SENT -> { sent++; failuresInRow = 0; }
                    case NONE -> none++;
                    case FAILED -> { failed++; failuresInRow++; }
                }
            } catch (RuntimeException broken) {
                failed++;
                failuresInRow++;
                if (claimed != null) {
                    try { jdbc.update("UPDATE activity_notification_sent SET state='failed' WHERE gate_hash=? AND id=?", gate, claimed); }
                    catch (RuntimeException ignored) { /* counted above */ }
                }
            }
            // The push services are failing: the others wait for the next round instead of being marked.
            if (failuresInRow >= STOP_AFTER_FAILURES) return new Round(sent, failed, none, skipped, true);
        }
        return new Round(sent, failed, none, skipped, false);
    }

    /** The moments of a person's slots today: one per part of the day, each at its own place within its part. */
    static List<Instant> slots(String account, LocalDate day, Settings settings) {
        List<Instant> out = new ArrayList<>();
        if (settings.perDay() == 0) return out;
        long window = (settings.endHour() - settings.startHour()) * 60L;
        long part = window / settings.perDay();
        ZonedDateTime start = day.atTime(settings.startHour(), 0).atZone(DOUALA);
        for (int i = 0; i < settings.perDay(); i++) {
            // Somewhere in the middle 70 % of its part, different for each person and each day.
            long spread = Math.max(1, part * 7 / 10);
            long offset = part * 15 / 100 + Math.floorMod(mix(account, day, i), spread);
            out.add(start.plusMinutes(i * part + offset).toInstant());
        }
        return out;
    }

    private static boolean due(Person person, LocalDate today, Instant now, Settings settings) {
        if (person.countToday >= settings.perDay()) return false;
        List<Instant> slots = slots(person.id, today, settings);
        if (slots.get(person.countToday).isAfter(now)) return false;
        long part = (settings.endHour() - settings.startHour()) * 60L / settings.perDay();
        Duration gap = Duration.ofMinutes(Math.max(MIN_GAP.toMinutes(), part / 2));
        return person.lastToday == null || !now.isBefore(person.lastToday.plus(gap));
    }

    /** In the app right now, or in a ride: this slot waits for a later round. */
    private boolean busy(String account, Instant now) {
        Integer visits = jdbc.queryForObject("SELECT COUNT(*) FROM identity_session WHERE gate_hash=? AND account_id=? AND last_seen_at>?",
                Integer.class, gate, account, sql(now.minus(RECENT_VISIT)));
        if (visits != null && visits > 0) return true;
        Integer rides = jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND client_account_id=? AND created_at>?",
                Integer.class, gate, account, sql(now.minus(RECENT_RIDE)));
        return rides != null && rides > 0;
    }

    /** The slot is written before anything leaves: null when another round already took it. */
    private String claim(Person person, LocalDate today, Choice choice, Instant now) {
        String id = UUID.randomUUID().toString();
        // Only while the account is active (second review of 14 December 2026): a round that started before the person
        // closed their account adds nothing after the closing erased what the notifications kept. At MySQL's default
        // isolation the account row is read with a shared lock, so the closing and this slot never cross; in any case the
        // final erasure removes the account's slots again.
        int inserted = jdbc.update("INSERT IGNORE INTO activity_notification_sent (gate_hash,id,account_id,slot_day,slot_index,kind,variant,ref_key,state,created_at) "
                + "SELECT ?,?,?,?,?,?,?,?,'claimed',? FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", gate, id, person.id,
                java.sql.Date.valueOf(today), person.countToday, choice.kind, choice.variant, choice.ref, sql(now), gate, person.id);
        return inserted == 1 ? id : null;
    }

    // ---- Choosing ----

    private Choice choose(Person person, LocalDate today, Instant now, Settings settings) {
        boolean en = "en".equals(person.language);
        List<Past> history = jdbc.query("SELECT kind,variant,ref_key,created_at FROM activity_notification_sent WHERE gate_hash=? AND account_id=? "
                + "AND created_at>? ORDER BY created_at DESC,id LIMIT 300", (rs, n) -> new Past(rs.getString(1), rs.getString(2), rs.getString(3),
                instant(rs.getObject(4, LocalDateTime.class))), gate, person.id, sql(now.minus(HISTORY)));
        ZonedDateTime local = now.atZone(DOUALA);
        // 1. The day after a sign-up with no ride yet.
        if (person.createdAt.atZone(DOUALA).toLocalDate().equals(today.minusDays(1)) && never(history, "first_ride", null) && noRideYet(person.id)) {
            return en ? new Choice("first_ride", "first", null, "Your first ride is waiting",
                    "Tell us where you're going: Ouimoon shows you the price before you book.", 6 * 3600)
                    : new Choice("first_ride", "first", null, "Ta première course t'attend",
                    "Dis-nous où tu vas : Ouimoon te montre le prix avant que tu commandes.", 6 * 3600);
        }
        // K88: the person's own offer of the month, once.
        var offer = com.waka.finance.PromotionService.monthly(jdbc, gate, person.id, now);
        if (offer != null && never(history, "monthly_offer", offer.promotionId().toString())) return monthlyOffer(offer, en);
        // 2. Free seats on a route the person looked for.
        if (sources.seats() != null && !sentToday(history, "voyage_seats", today)) {
            Set<String> routes = routes(person.id, now);
            if (!routes.isEmpty()) {
                for (PersistentVoyageService.OpenSection s : sections(now)) {
                    if (!routes.contains(s.fromCity() + ">" + s.toCity()) || s.driver().toString().equals(person.id)
                            || !never(history, "voyage_seats", s.voyageId().toString()) || booked(person.id, s.voyageId())) continue;
                    return voyage(s, en, today);
                }
            }
        }
        // 3. Rush hour, at least three drivers online near the last departure.
        String rush = rush(local.toLocalTime());
        if (rush != null && sources.drivers() != null && sources.departures() != null && never(history, "drivers_nearby", rush + "-" + today)) {
            int[] cell = sources.departures().cell(UUID.fromString(person.id), now.minus(DEPARTURE_MEMORY));
            if (cell != null) {
                int drivers = 0;
                for (PersistentRideService.DriverCell c : driverCells(now)) {
                    if (DriverAlerts.kilometres(cell[0], cell[1], c.lat(), c.lng()) <= NEARBY_KM) drivers += c.drivers();
                }
                if (drivers >= MIN_DRIVERS) {
                    return en ? new Choice("drivers_nearby", "near", rush + "-" + today, "Drivers near you",
                            drivers + " drivers are online near where you last set off. It's a good time to book.", 1800)
                            : new Choice("drivers_nearby", "near", rush + "-" + today, "Des chauffeurs près de toi",
                            drivers + " chauffeurs sont en ligne près de ton dernier départ. C'est le bon moment pour commander.", 1800);
                }
            }
        }
        String city = city(person.id, now);
        String town = city == null ? null : CameroonCities.label(city);
        // 4. Rain announced in the person's town.
        if (city != null && never(history, "city_moment", "rain-" + today) && sources.rain().rainSoon(city, now)) {
            return en ? new Choice("city_moment", "rain", "rain-" + today, "Rain expected in " + town,
                    "Stay dry: book a ride and your driver picks you up where you are.", 3 * 3600)
                    : new Choice("city_moment", "rain", "rain-" + today, "Pluie annoncée à " + town,
                    "Reste au sec : commande ta course, le chauffeur vient te chercher là où tu es.", 3 * 3600);
        }
        // 5. A ride someone else has just finished in the person's town.
        if (city != null) {
            Choice done = rideDone(person.id, city, town, history, today, now, en);
            if (done != null) return done;
        }
        // 6. The town's real week, when it is good.
        if (city != null && !since(history, "weekly_rides", now.minus(Duration.ofDays(6)))) {
            int rides = cityRides(now).getOrDefault(city, 0);
            if (rides >= settings.weeklyRidesMin()) {
                String week = "week-" + today;
                return en ? new Choice("weekly_rides", "week", week, number(rides, true) + " rides in " + town + " this week",
                        "People in " + town + " are getting around with Ouimoon. Where are you going today?", 6 * 3600)
                        : new Choice("weekly_rides", "week", week, number(rides, false) + " courses à " + town + " cette semaine",
                        "Les habitants " + of(town) + " se déplacent avec Ouimoon. Et toi, où vas-tu aujourd'hui ?", 6 * 3600);
            }
        }
        // 7. Friday evening.
        if (local.getDayOfWeek() == DayOfWeek.FRIDAY && local.getHour() >= 16 && never(history, "city_moment", "friday-" + today)) {
            return en ? new Choice("city_moment", "friday", "friday-" + today, "It's Friday evening",
                    "Going out tonight? Book your Ouimoon ride and know the price before you go.", 4 * 3600)
                    : new Choice("city_moment", "friday", "friday-" + today, "C'est vendredi soir",
                    "Une sortie ce soir ? Commande ta course Ouimoon, tu connais le prix avant de partir.", 4 * 3600);
        }
        // 8. The end of the month (its last three days).
        String month = "month-" + today.getYear() + "-" + today.getMonthValue();
        if (today.getDayOfMonth() > today.lengthOfMonth() - 3 && never(history, "city_moment", month)) {
            return en ? new Choice("city_moment", "month_end", month, "End of the month",
                    "Errands, visits, nights out: with Ouimoon you know the price before you go.", 6 * 3600)
                    : new Choice("city_moment", "month_end", month, "C'est la fin du mois",
                    "Courses, visites, sorties : avec Ouimoon, tu connais le prix avant de partir.", 6 * 3600);
        }
        // 9. Always true, no figure, never one of the last eight.
        return wish(person.id, today, person.countToday, history, en);
    }

    /**
     * Founder, 15 December 2026: « une course dans ta ville a été effectuée et toi tu attends quoi ». Real rides only; from three
     * finished in the town today, their number. The second of the day needs a ride finished since the first.
     */
    private Choice rideDone(String account, String city, String town, List<Past> history, LocalDate today, Instant now, boolean en) {
        int told = 0;
        Instant last = null;
        for (Past p : history) {
            if (!"city_moment".equals(p.kind) || !"ride_done".equals(p.variant) || !p.at.atZone(DOUALA).toLocalDate().equals(today)) continue;
            told++;
            if (last == null || p.at.isAfter(last)) last = p.at;
        }
        if (told >= RIDE_DONE_PER_DAY) return null;
        RidesDone done = ridesDone(now);
        for (Done ride : done.rides) {
            if (!ride.city.equals(city) || ride.client.equals(account) || ride.driver.equals(account) || (last != null && !ride.at.isAfter(last))) continue;
            int rides = done.today.getOrDefault(city, 0);
            String ref = "ride-" + today + "-" + (told + 1);
            if (rides >= RIDES_DONE_COUNTED) {
                return en ? new Choice("city_moment", "ride_done", ref, number(rides, true) + " rides in " + town + " today",
                        "What are you waiting for? Your ride is a few taps away, and the price shows before you book.", 2 * 3600)
                        : new Choice("city_moment", "ride_done", ref, number(rides, false) + " courses à " + town + " aujourd'hui",
                        "Et toi, tu attends quoi ? Ta course est à quelques gestes, le prix s'affiche avant de commander.", 2 * 3600);
            }
            return en ? new Choice("city_moment", "ride_done", ref, "Someone took a ride in " + town,
                    "What are you waiting for? Book yours, the price shows before you go.", 3600)
                    : new Choice("city_moment", "ride_done", ref, "Une course a été effectuée à " + town,
                    "Et toi, tu attends quoi ? Commande la tienne, le prix s'affiche avant de partir.", 3600);
        }
        return null;
    }

    /** The always-true messages (founder: « des notifications qui donnent envie de faire une course »). */
    static final String[][] WISHES_FR = {
            { "Envie de bouger ?", "Ta prochaine course est à quelques gestes. Le prix s'affiche avant de commander." },
            { "On t'emmène où aujourd'hui ?", "Choisis ta destination, Ouimoon trouve un chauffeur pour toi." },
            { "Pas envie d'attendre au bord de la route ?", "Commande depuis ton téléphone et suis ton chauffeur sur la carte." },
            { "Un rendez-vous, une course, une visite ?", "Ouimoon t'y conduit, au prix affiché avant de partir." },
            { "Partage ta course, paie moins", "En place partagée, tu paies seulement ta place." },
            { "Envie de confort ?", "Choisis VIP et garde la voiture rien que pour toi." },
            { "Tes adresses t'attendent", "Tes adresses enregistrées et tes trajets récents sont à un toucher dans Ouimoon." },
            { "Un trajet entre deux villes ?", "Trouve un voyage et réserve ta place dans Ouimoon." },
            { "Et toi, tu attends quoi ?", "Ta prochaine course se commande en quelques gestes, au prix affiché avant de partir." },
            { "Marché, école, boulot ?", "Ouimoon t'emmène tous les jours, au prix affiché avant de partir." },
            { "Tu rentres comment ?", "Commande ta course et regarde ton chauffeur venir jusqu'à toi sur la carte." },
            { "Un rendez-vous important ?", "Pars tranquille : Ouimoon te prévient quand ton chauffeur est tout près." },
            { "Combien coûte ton trajet ?", "Regarde le prix dans Ouimoon : ça ne t'engage à rien." },
            { "Parle d'Ouimoon autour de toi", "Plus on est nombreux, plus il est facile de partager une course." },
            { "Tu pars avec des amis ?", "À partir de trois, compare : la voiture entière en VIP coûte souvent moins cher que vos places." },
            { "La course de tous les jours", "Enregistre ta maison et ton travail : la prochaine fois, un toucher suffit." } };
    static final String[][] WISHES_EN = {
            { "Feel like going out?", "Your next ride is a few taps away. The price shows before you book." },
            { "Where to today?", "Pick your destination, Ouimoon finds you a driver." },
            { "Tired of waiting by the road?", "Book from your phone and follow your driver on the map." },
            { "A meeting, an errand, a visit?", "Ouimoon gets you there, at the price shown before you go." },
            { "Share your ride, pay less", "With a shared seat, you only pay for your seat." },
            { "Feel like comfort?", "Choose VIP and keep the car just for you." },
            { "Your places are ready", "Your saved places and recent trips are one tap away in Ouimoon." },
            { "Travelling between towns?", "Find a trip and book your seat in Ouimoon." },
            { "What are you waiting for?", "Your next ride is a few taps away, at the price shown before you go." },
            { "Market, school, work?", "Ouimoon takes you there every day, at the price shown before you go." },
            { "How are you getting home?", "Book your ride and watch your driver come to you on the map." },
            { "An important meeting?", "Relax: Ouimoon tells you when your driver is close by." },
            { "How much is your trip?", "See the price in Ouimoon: it commits you to nothing." },
            { "Tell people around you about Ouimoon", "The more of us there are, the easier it is to share a ride." },
            { "Leaving as a group?", "From three people, compare: the whole car as VIP often costs less than your seats." },
            { "Your everyday ride", "Save your home and your work: next time, one tap is enough." } };

    private static Choice wish(String account, LocalDate today, int slot, List<Past> history, boolean en) {
        Set<String> recent = new LinkedHashSet<>();
        for (Past p : history) {
            if (!"ride_wish".equals(p.kind)) continue;
            recent.add(p.variant);
            if (recent.size() >= WISHES_REMEMBERED) break;
        }
        List<Integer> free = new ArrayList<>();
        for (int i = 0; i < WISH_VARIANTS; i++) if (!recent.contains("w" + (i + 1))) free.add(i);
        int pick = free.get(Math.floorMod(mix(account, today, 100 + slot), free.size()));
        String[] text = (en ? WISHES_EN : WISHES_FR)[pick];
        return new Choice("ride_wish", "w" + (pick + 1), null, text[0], text[1], 6 * 3600);
    }

    private static Choice voyage(PersistentVoyageService.OpenSection s, boolean en, LocalDate today) {
        String from = CameroonCities.label(s.fromCity()), to = CameroonCities.label(s.toCity());
        ZonedDateTime at = s.departureAt().atZone(DOUALA);
        String ref = s.voyageId().toString();
        if (en) {
            return new Choice("voyage_seats", "seats", ref, "Free seats " + from + " → " + to,
                    day(at.toLocalDate(), today, true) + " at " + String.format(Locale.ROOT, "%02d:%02d", at.getHour(), at.getMinute()) + ": "
                            + s.freeSeats() + (s.freeSeats() == 1 ? " seat" : " seats") + " at " + money(s.seatPriceXaf(), true)
                            + ". Book yours on Ouimoon.", 6 * 3600);
        }
        return new Choice("voyage_seats", "seats", ref, "Places libres " + from + " → " + to,
                day(at.toLocalDate(), today, false) + " à " + at.getHour() + " h" + (at.getMinute() == 0 ? "" : String.format(Locale.ROOT, " %02d", at.getMinute()))
                        + " : " + s.freeSeats() + (s.freeSeats() == 1 ? " place" : " places") + " à " + money(s.seatPriceXaf(), false)
                        + ". Réserve la tienne sur Ouimoon.", 6 * 3600);
    }

    /** « Aujourd'hui », « Demain » or « Samedi 14 décembre »; « Today », « Tomorrow » or « Saturday 14 December ». */
    static String day(LocalDate day, LocalDate today, boolean en) {
        if (day.equals(today)) return en ? "Today" : "Aujourd'hui";
        if (day.equals(today.plusDays(1))) return en ? "Tomorrow" : "Demain";
        Locale locale = en ? Locale.ENGLISH : Locale.FRENCH;
        String weekday = day.getDayOfWeek().getDisplayName(TextStyle.FULL, locale);
        return Character.toUpperCase(weekday.charAt(0)) + weekday.substring(1) + " " + day.getDayOfMonth() + " "
                + day.getMonth().getDisplayName(TextStyle.FULL, locale);
    }

    /** « de Douala », « d'Ebolowa », « d'Édéa »: French elision before a vowel. */
    static String of(String town) {
        return "AEIOUYÉÈÊ".indexOf(Character.toUpperCase(town.charAt(0))) >= 0 ? "d'" + town : "de " + town;
    }

    /** « 6 500 F » (narrow no-break space) or « 6,500 F ». */
    /** « −100 F sur tes 2 prochaines courses, jusqu'au 31 janvier. »: what is left to this person, never what they spent. */
    static Choice monthlyOffer(com.waka.finance.PromotionService.Monthly offer, boolean en) {
        LocalDate last = offer.endsAt().minusSeconds(1).atZone(DOUALA).toLocalDate();
        String amount = "\u2212" + money((int) offer.discountXaf(), en), ref = offer.promotionId().toString();
        String day = last.getDayOfMonth() + " " + last.getMonth().getDisplayName(TextStyle.FULL, en ? Locale.ENGLISH : Locale.FRENCH);
        int left = offer.ridesLeft();
        return en ? new Choice("monthly_offer", "ready", ref, "Your discount of the month is ready",
                amount + " on your next " + (left == 1 ? "ride" : left + " rides") + ", until " + day + ". It applies by itself.", 6 * 3600)
                : new Choice("monthly_offer", "ready", ref, "Ta remise du mois est prête",
                amount + (left == 1 ? " sur ta prochaine course" : " sur tes " + left + " prochaines courses") + ", jusqu'au " + day
                        + ". Elle s'applique toute seule.", 6 * 3600);
    }

    static String money(int amount, boolean en) { return number(amount, en) + " F"; }

    static String number(int value, boolean en) {
        String plain = String.format(Locale.ROOT, "%,d", value);
        return en ? plain : plain.replace(',', ' ');
    }

    /** Morning rush 6:30 to 9:30, evening rush 16:00 to 19:30 (Douala); null otherwise. */
    static String rush(LocalTime time) {
        if (!time.isBefore(LocalTime.of(6, 30)) && time.isBefore(LocalTime.of(9, 30))) return "am";
        if (!time.isBefore(LocalTime.of(16, 0)) && time.isBefore(LocalTime.of(19, 30))) return "pm";
        return null;
    }

    private static boolean never(List<Past> history, String kind, String ref) {
        for (Past p : history) if (kind.equals(p.kind) && Objects.equals(ref, p.ref)) return false;
        return true;
    }
    private static boolean since(List<Past> history, String kind, Instant from) {
        for (Past p : history) if (kind.equals(p.kind) && p.at.isAfter(from)) return true;
        return false;
    }
    private static boolean sentToday(List<Past> history, String kind, LocalDate today) {
        for (Past p : history) if (kind.equals(p.kind) && p.at.atZone(DOUALA).toLocalDate().equals(today)) return true;
        return false;
    }

    private boolean noRideYet(String account) {
        Integer rides = jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND client_account_id=? AND boarded_at IS NOT NULL",
                Integer.class, gate, account);
        Integer trips = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=? AND client_account_id=? AND state IN ('confirmed','boarded')",
                Integer.class, gate, account);
        return (rides == null || rides == 0) && (trips == null || trips == 0);
    }

    private boolean booked(String account, UUID voyage) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_reservation WHERE gate_hash=? AND client_account_id=? AND voyage_id=? "
                + "AND state IN ('awaiting_payment','confirmed','boarded')", Integer.class, gate, account, voyage.toString());
        return n != null && n > 0;
    }

    /** The routes looked for in the app, and the person's own intercity requests, as « FROM>TO » town codes. */
    private Set<String> routes(String account, Instant now) {
        Set<String> routes = new LinkedHashSet<>();
        jdbc.query("SELECT from_city,to_city FROM voyage_route_interest WHERE gate_hash=? AND account_id=? AND searched_at>?",
                rs -> { routes.add(rs.getString(1) + ">" + rs.getString(2)); }, gate, account, sql(now.minus(ROUTE_MEMORY)));
        jdbc.query("SELECT from_place,to_place FROM voyage_request WHERE gate_hash=? AND client_account_id=? AND created_at>? ORDER BY created_at DESC LIMIT 20",
                rs -> {
                    String from = CameroonCities.code(rs.getString(1)), to = CameroonCities.code(rs.getString(2));
                    if (CameroonCities.city(from) != null && CameroonCities.city(to) != null && !from.equals(to)) routes.add(from + ">" + to);
                }, gate, account, sql(now.minus(ROUTE_MEMORY)));
        return routes;
    }

    /** The person's town: the last one the app reported, else the town of their last price request; null when unknown. */
    private String city(String account, Instant now) {
        List<String> seen = jdbc.queryForList("SELECT city_code FROM connection_city WHERE gate_hash=? AND account_id=?", String.class, gate, account);
        if (!seen.isEmpty() && CameroonCities.city(seen.getFirst()) != null) return seen.getFirst();
        List<String> quoted = jdbc.queryForList("SELECT city_code FROM quote WHERE gate_hash=? AND account_id=? AND created_at>? "
                + "ORDER BY created_at DESC LIMIT 1", String.class, gate, account, sql(now.minus(DEPARTURE_MEMORY)));
        return !quoted.isEmpty() && CameroonCities.city(quoted.getFirst()) != null ? quoted.getFirst() : null;
    }

    /** Voyages leaving in two hours to seven days; read again every 15 minutes. */
    private List<PersistentVoyageService.OpenSection> sections(Instant now) {
        if (sections == null || sectionsAt == null || now.isAfter(sectionsAt.plus(Duration.ofMinutes(15))) || now.isBefore(sectionsAt)) {
            List<PersistentVoyageService.OpenSection> found;
            try { found = sources.seats().sections(now, now.plus(Duration.ofHours(2)), now.plus(Duration.ofDays(7))); }
            catch (RuntimeException e) { found = List.of(); }
            sections = found.stream().sorted(java.util.Comparator.comparing(PersistentVoyageService.OpenSection::departureAt)).toList();
            sectionsAt = now;
        }
        return sections;
    }

    /** Read once per round: the drivers move. */
    private List<PersistentRideService.DriverCell> driverCells(Instant now) {
        if (cellsAt == null || !cellsAt.equals(now)) {
            try { cells = sources.drivers().cells(now); }
            catch (RuntimeException e) { cells = List.of(); }
            cellsAt = now;
        }
        return cells;
    }
    private List<PersistentRideService.DriverCell> cells;
    private Instant cellsAt;

    /** A finished ride: its town and when; its client and driver only so that nobody is told about their own. */
    private record Done(String city, Instant at, String client, String driver) {
        @Override public String toString() { return "Done[REDACTED]"; }
    }
    private record RidesDone(Instant at, List<Done> rides, Map<String, Integer> today) { }
    private volatile RidesDone ridesDone;

    /** The rides finished lately and the day's number per town; read once a minute at most, when someone's turn comes. */
    private RidesDone ridesDone(Instant now) {
        RidesDone known = ridesDone;
        if (known == null || now.isBefore(known.at) || !now.isBefore(known.at.plusSeconds(60))) {
            String from = " FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id "
                    + "JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id WHERE r.gate_hash=? AND r.state='finished' AND r.ended_at>=? AND r.ended_at<=? ";
            Instant until = now.minus(RIDE_DONE_DELAY);
            List<Done> found = new ArrayList<>();
            jdbc.query("SELECT q.city_code,r.ended_at,r.client_account_id,r.driver_account_id" + from + "ORDER BY r.ended_at DESC LIMIT 2000", rs -> {
                if (rs.getString(1) != null && CameroonCities.city(rs.getString(1)) != null) {
                    found.add(new Done(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)), rs.getString(3), rs.getString(4)));
                }
            }, gate, sql(now.minus(RIDE_DONE_FRESH)), sql(until));
            Map<String, Integer> counts = new HashMap<>();
            if (!found.isEmpty()) {
                jdbc.query("SELECT q.city_code,COUNT(*)" + from + "GROUP BY q.city_code", rs -> {
                    if (rs.getString(1) != null) counts.put(rs.getString(1), rs.getInt(2));
                }, gate, sql(now.atZone(DOUALA).toLocalDate().atStartOfDay(DOUALA).toInstant()), sql(until));
            }
            known = new RidesDone(now, List.copyOf(found), Map.copyOf(counts));
            ridesDone = known;
        }
        return known;
    }

    /** Rides finished over the last seven days, per town; read again every hour. */
    private Map<String, Integer> cityRides(Instant now) {
        if (cityRides == null || cityRidesAt == null || now.isAfter(cityRidesAt.plus(Duration.ofHours(1))) || now.isBefore(cityRidesAt)) {
            Map<String, Integer> counts = new HashMap<>();
            jdbc.query("SELECT q.city_code,COUNT(*) FROM ride_reservation r JOIN ride_search s ON s.gate_hash=r.gate_hash AND s.id=r.search_id "
                    + "JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id WHERE r.gate_hash=? AND r.state='finished' AND r.ended_at>=? "
                    + "GROUP BY q.city_code", rs -> {
                        if (rs.getString(1) != null) counts.put(rs.getString(1), rs.getInt(2));
                    }, gate, sql(now.minus(Duration.ofDays(7))));
            cityRides = Map.copyOf(counts);
            cityRidesAt = now;
        }
        return cityRides;
    }

    /**
     * Old slots and turn-offs (90 days) and old routes (60 days) go, a little at each round; the register of who turned
     * off today (founder, 14 December 2026) keeps two days at most.
     */
    private void sweep(Instant now) {
        if (sweptAt != null && now.isBefore(sweptAt.plus(Duration.ofHours(1))) && !now.isBefore(sweptAt)) return;
        sweptAt = now;
        try {
            jdbc.update("DELETE FROM activity_notification_sent WHERE gate_hash=? AND created_at<? LIMIT 5000", gate, sql(now.minus(KEPT)));
            jdbc.update("DELETE FROM voyage_route_interest WHERE gate_hash=? AND searched_at<? LIMIT 5000", gate, sql(now.minus(ROUTE_MEMORY)));
            jdbc.update("DELETE FROM activity_notification_optout WHERE gate_hash=? AND created_at<? LIMIT 5000", gate, sql(now.minus(KEPT)));
            jdbc.update("DELETE FROM activity_optout_day WHERE gate_hash=? AND slot_day<? LIMIT 5000", gate,
                    LocalDate.ofInstant(now, NotificationService.DOUALA).minusDays(1));
        } catch (RuntimeException ignored) { /* again in an hour */ }
    }

    /** A stable mix of a person, a day and a slot (SplitMix64): the same moment at every round, a different one each day. */
    static long mix(String account, LocalDate day, int slot) {
        long z = account.hashCode() * 0x9E3779B97F4A7C15L + day.toEpochDay() * 0xBF58476D1CE4E5B9L + slot * 0x94D049BB133111EBL;
        z = (z ^ (z >>> 30)) * 0xBF58476D1CE4E5B9L;
        z = (z ^ (z >>> 27)) * 0x94D049BB133111EBL;
        return z ^ (z >>> 31);
    }

    private static Instant micros(Instant value) { return value.truncatedTo(java.time.temporal.ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "ActivityNotifications[REDACTED]"; }
}
