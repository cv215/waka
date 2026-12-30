package com.waka.notifications;

import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.notifications.NotificationService.NotificationException;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 13 December 2026, on real MySQL (opt-in): the notifications that make clients open Ouimoon. « 5
 * notifications minimum par jour et des notifications qui donnent envie de faire une course »: the five kinds on real
 * data only, the always-true message otherwise, five a day spread from 8:00 to 20:00 in Douala and never at night, one
 * slot sent once even by two servers, the account's language, its switch, the openings and the people who turn them off
 * counted by kind. Random keys give each run its own namespace; pushes are captured in memory, never sent; synthetic
 * people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ActivityNotificationsMySqlVerificationTest {
    private record Sent(String token, PushSender.Message message, Instant at) { }
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr", BRUNO = "bruno.mbarga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String PHONE_PAUL = "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001", PHONE_AMINA = "fK3lQ0yR_SuZ:APA91bH-telephone-d-amina-0002",
            PHONE_BRUNO = "gL4mR1zS_TvA:APA91bH-telephone-de-bruno-0003";
    private final String client = UUID.randomUUID().toString();
    private final List<Sent> sent = new CopyOnWriteArrayList<>();
    private final Set<String> gone = new HashSet<>(), refused = new HashSet<>(), failing = new HashSet<>();
    private final java.util.Map<String, Instant> lastDelivered = new java.util.concurrent.ConcurrentHashMap<>();
    private final java.util.Map<String, UUID> accounts = new java.util.HashMap<>();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private PersistentSessionService sessions;
    private EmailAccounts emails;
    private NotificationService notifications;
    private ProfileCrypto vault;
    private byte[] macKey;
    private String gate;
    // The real data, played here: drivers online by cell, the client's last departure, the voyages with free seats, the rain.
    private volatile List<PersistentRideService.DriverCell> drivers = List.of();
    private volatile int[] departure;
    private volatile List<PersistentVoyageService.OpenSection> seats = List.of();
    private volatile boolean rain;
    private final List<String> rainAsked = new CopyOnWriteArrayList<>();
    private com.zaxxer.hikari.HikariDataSource pool;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        // Connections kept open and reused, as the server does (HikariCP): a new encrypted connection for every query
        // would measure the connecting, not the round (load check of 13 December 2026).
        var settings = new com.zaxxer.hikari.HikariConfig();
        settings.setJdbcUrl(url);
        settings.setUsername(required("WAKA_DB_USER"));
        settings.setPassword(required("WAKA_DB_PASSWORD"));
        settings.setMaximumPoolSize(4);
        settings.setPoolName("activity-notifications-check");
        pool = new com.zaxxer.hikari.HikariDataSource(settings);
        var source = pool;
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], emailEnc = new byte[32], emailMac = new byte[32],
                pushEnc = new byte[32], pushMac = new byte[32];
        macKey = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac, macKey }) random.nextBytes(key);
        clock = new MutableClock();
        try {
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofDays(90), Duration.ofDays(60)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(emailEnc, emailMac, "email-local", random),
                    new PasswordHasher(1_000, random), message -> { }, EmailAccounts.Policy.standard(), random);
            vault = new ProfileCrypto(pushEnc, pushMac, "push-local", random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac }) Arrays.fill(key, (byte) 0);
        }
        notifications = new NotificationService(sessions, jdbc, vault, macKey, push(), emails,
                NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc != null && gate != null) {
            for (String table : List.of("promotion_use", "monthly_offer", "personal_offer_consent", "promotion", "ride_reservation", "ride_search", "quote", "web_push_key", "activity_notification_sent", "activity_notification_optout", "activity_optout_day", "activity_notification_setting",
                    "voyage_route_interest", "filing_city", "connection_city", "driver_application", "push_device", "notification_preference", "identity_email_code",
                    "identity_password_failure", "identity_session_recovery", "identity_session", "identity_account", "identity_session_gate")) {
                jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
            }
        }
        if (macKey != null) Arrays.fill(macKey, (byte) 0);
        if (pool != null) pool.close();
    }

    /**
     * The day after signing up without a ride: « Ta première course t'attend » first, in the account's language, then
     * four always-true messages, all different; five a day, spread (72 minutes apart at least), nothing before 8:00 nor
     * after 20:00, nothing the day of the sign-up. Two servers running the same rounds send each slot once.
     */
    @Test void theDayAfterSigningUpFiveSpreadNeverAtNightAndEachSlotOnceEvenWithTwoServers() {
        char[] paul = open(PAUL), amina = open(AMINA);
        String browser = browser();
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        // Amina on the website, Android Chrome: a standard Web Push subscription.
        assertThrows(NotificationException.class, () -> notifications.registerDevice(amina, client, browser, "android"));
        assertThrows(NotificationException.class, () -> notifications.registerDevice(amina, client, PHONE_AMINA, "web"));
        notifications.registerDevice(amina, client, browser, "web");
        notifications.changeLanguage(amina, client, "en");
        assertThrows(NotificationException.class, () -> notifications.changeLanguage(amina, client, "de"));
        var first = activity(sources()); var second = activity(sources());

        clock.atDouala(LocalDate.of(2026, 12, 4), 11, 0);
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), first.run(clock.instant(), 2000), "nothing the day of the sign-up");
        clock.atDouala(LocalDate.of(2026, 12, 5), 6, 0);
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), first.run(clock.instant(), 2000), "never at night");
        clock.atDouala(LocalDate.of(2026, 12, 5), 10, 0);
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), first.run(clock.instant(), 2000),
                "nothing before the person's yes, even with notifications allowed on the phone (security review, 13 December 2026)");
        assertEquals(0, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=?"));
        clock.atDouala(LocalDate.of(2026, 12, 4), 23, 0); // the evening before, both said yes (« Activer » in the sheet)
        notifications.change(paul, client, true, null);
        notifications.change(amina, client, true, null);

        for (int minutes = 0; minutes <= 13 * 60; minutes += 5) {
            clock.atDouala(LocalDate.of(2026, 12, 5), 8, 0);
            clock.advance(minutes * 60L);
            first.run(clock.instant(), 2000);
            second.run(clock.instant(), 2000);
        }
        List<Sent> toPaul = to(PHONE_PAUL), toAmina = to(browser);
        assertEquals(5, toPaul.size(), "five a day, not ten with two servers");
        assertEquals(5, toAmina.size());
        assertEquals(10, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND state='sent'"));

        PushSender.Message welcome = toPaul.getFirst().message();
        assertEquals("first_ride", welcome.kind());
        assertEquals("Ta première course t'attend", welcome.title());
        assertEquals("Dis-nous où tu vas : Ouimoon te montre le prix avant que tu commandes.", welcome.body());
        assertEquals(ActivityNotifications.CHANNEL, welcome.channel(), "its own Android channel, apart from the ride alerts");
        assertEquals(Set.of("id"), welcome.data().keySet(), "the notification's own id, nothing else");
        assertEquals("Your first ride is waiting", toAmina.getFirst().message().title(), "in the account's language");

        for (List<Sent> person : List.of(toPaul, toAmina)) {
            List<String> wishes = person.subList(1, 5).stream().map(s -> s.message().kind() + "/" + s.message().title()).toList();
            assertTrue(wishes.stream().allMatch(w -> w.startsWith("ride_wish/")), wishes.toString());
            assertEquals(4, new HashSet<>(wishes).size(), "never the same message twice in a row: " + wishes);
            for (int i = 0; i < person.size(); i++) {
                var local = person.get(i).at().atZone(ActivityNotifications.DOUALA);
                assertTrue(local.getHour() >= 8 && local.getHour() < 20, local.toString());
                // Kept by the push service no later than 20:00: a phone back online at night shows nothing old.
                assertFalse(person.get(i).at().plusSeconds(person.get(i).message().ttlSeconds())
                        .isAfter(LocalDate.of(2026, 12, 5).atTime(20, 0).atZone(ActivityNotifications.DOUALA).toInstant()), "never shown at night");
                if (i > 0) assertTrue(Duration.between(person.get(i - 1).at(), person.get(i).at()).toMinutes() >= 72, "spread over the day");
                String id = person.get(i).message().data().get("id");
                assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND id='" + UUID.fromString(id) + "' AND state='sent'"));
            }
        }
        assertTrue(to(PHONE_PAUL).stream().noneMatch(s -> s.message().title().contains("Paul") || s.message().body().contains("paul")),
                "no name, no address in a notification");

        clock.atDouala(LocalDate.of(2026, 12, 5), 20, 30);
        assertEquals(0, first.run(clock.instant(), 2000).sent(), "the day is over");
        clock.atDouala(LocalDate.of(2026, 12, 6), 9, 0);
        first.run(clock.instant(), 2000);
        assertTrue(to(PHONE_PAUL).stream().filter(s -> s.message().kind().equals("first_ride")).count() == 1, "the welcome once only");
    }

    /**
     * K88 (founder, 22 December 2026): the person's own offer of the month, with its real figures, once, only once the
     * founder has accepted it and while the person agrees; whoever has none hears nothing about it.
     */
    @Test void theOffersOfTheMonthAreToldOnceToWhoeverHasOne() {
        char[] paul = open(PAUL), amina = open(AMINA);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(amina, client, PHONE_AMINA, "android");
        notifications.change(paul, client, true, null);
        notifications.change(amina, client, true, null);
        String month = UUID.randomUUID().toString();
        var from = LocalDateTime.of(2026, 12, 31, 23, 0);
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,budget_xaf,"
                + "spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'monthly',NULL,'Remise du mois','amount',150,150,3,0,1000,0,?,?,"
                + "'pending',?,?,?)", gate, month, from, from.plusMonths(1), new UUID(0, 0).toString(), from, from);
        for (String person : List.of(PAUL, AMINA)) {
            jdbc.update("INSERT INTO monthly_offer (gate_hash,id,promotion_id,account_id,discount_xaf,rides,created_at) VALUES (?,?,?,?,100,2,?)",
                    gate, UUID.randomUUID().toString(), month, account(person).toString(), from);
        }
        jdbc.update("INSERT INTO personal_offer_consent (gate_hash,account_id,active,notice,agreed_at) VALUES (?,?,1,'2026-12-22',?)", gate, account(PAUL).toString(), from);
        jdbc.update("INSERT INTO personal_offer_consent (gate_hash,account_id,active,notice,agreed_at,stopped_at) VALUES (?,?,0,'2026-12-22',?,?)", gate,
                account(AMINA).toString(), from, from);
        var activity = activity(sources());
        clock.atDouala(LocalDate.of(2027, 1, 4), 9, 30);
        next(activity, PHONE_PAUL);
        assertTrue(to(PHONE_PAUL).stream().noneMatch(s -> s.message().kind().equals("monthly_offer")), "not before the founder has accepted");
        jdbc.update("UPDATE promotion SET state='active' WHERE gate_hash=? AND id=?", gate, month);
        PushSender.Message told = next(activity, PHONE_PAUL).message();
        assertEquals("monthly_offer", told.kind());
        assertEquals("Ta remise du mois est prête", told.title());
        assertEquals("\u2212100\u00a0F sur tes 2 prochaines courses, jusqu'au 31 janvier. Elle s'applique toute seule.", told.body());
        assertEquals(Set.of("id"), told.data().keySet());
        for (int day = 5; day < 8; day++) {
            clock.atDouala(LocalDate.of(2027, 1, day), 9, 0);
            next(activity, PHONE_PAUL);
        }
        assertEquals(1, to(PHONE_PAUL).stream().filter(s -> s.message().kind().equals("monthly_offer")).count(), "once");
        assertFalse(to(PHONE_AMINA).isEmpty());
        assertTrue(to(PHONE_AMINA).stream().noneMatch(s -> s.message().kind().equals("monthly_offer")), "she stopped « Mes offres sur mesure »");
    }

    /**
     * Real data only: free seats on a route the person looked for (once per voyage, real price), drivers near the last
     * departure at rush hour (three at least, those within 3 km only), rain announced in the person's town, Friday evening
     * and the end of the month; a city's week is never told without the rides.
     */
    @Test void freeSeatsDriversNearbyRainFridayAndMonthEndOnlyFromRealData() {
        char[] paul = open(PAUL);
        char[] bruno = open(BRUNO);
        UUID paulId = account(PAUL), voyage = UUID.randomUUID();
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.change(paul, client, true, null);
        jdbc.update("INSERT INTO connection_city (gate_hash,account_id,city_code,source,seen_at) VALUES (?,?,'DOUALA','gps',?)", gate,
                paulId.toString(), sql(clock.instant()));
        jdbc.update("INSERT INTO activity_notification_setting (gate_hash,per_day,start_hour,end_hour,weekly_rides_min,updated_at,updated_by) "
                + "VALUES (?,10,7,21,100,?,?)", gate, sql(clock.instant()), paulId.toString());
        var activity = activity(sources());
        assertEquals(new ActivityNotifications.Settings(10, 7, 21, 100), activity.settings());

        // The routes looked for: town codes of Ouimoon's list only, five at most, the newest kept.
        for (String[] bad : new String[][] { { "DOUALA", "DOUALA" }, { "DOUALA", "AUTRE" }, { "Rue de la Joie", "YAOUNDE" } }) {
            assertThrows(NotificationException.class, () -> activity.rememberRoute(paul, client, bad[0], bad[1]));
        }
        for (String town : List.of("BAFOUSSAM", "BAMENDA", "GAROUA", "MAROUA", "KRIBI")) {
            activity.rememberRoute(paul, client, "DOUALA", town);
            clock.advance(1);
        }
        activity.rememberRoute(paul, client, "DOUALA", "YAOUNDE");
        assertEquals(5, rows("SELECT COUNT(*) FROM voyage_route_interest WHERE gate_hash=?"), "five routes at most");
        assertEquals(0, rows("SELECT COUNT(*) FROM voyage_route_interest WHERE gate_hash=? AND to_city='BAFOUSSAM'"), "the oldest forgotten");
        assertThrows(RuntimeException.class, () -> activity.rememberRoute("x".repeat(43).toCharArray(), client, "DOUALA", "YAOUNDE"));

        LocalDate monday = LocalDate.of(2026, 12, 7);
        Instant wednesday = LocalDateTime.of(2026, 12, 9, 7, 30).atZone(ActivityNotifications.DOUALA).toInstant();
        seats = List.of(new PersistentVoyageService.OpenSection(UUID.randomUUID(), account(BRUNO), "KRIBI", "EDEA", wednesday, 3000, 2),
                new PersistentVoyageService.OpenSection(voyage, account(BRUNO), "DOUALA", "YAOUNDE", wednesday, 6500, 3));
        departure = new int[] { 405, 976 };
        drivers = List.of(new PersistentRideService.DriverCell(405, 976, 2), new PersistentRideService.DriverCell(384, 1150, 9));

        clock.atDouala(monday, 7, 0);
        Sent seatsTold = next(activity, PHONE_PAUL);
        assertEquals("voyage_seats", seatsTold.message().kind());
        assertEquals("Places libres Douala → Yaoundé", seatsTold.message().title());
        assertEquals("Mercredi 9 décembre à 7 h 30 : 3 places à 6 500 F. Réserve la tienne sur Ouimoon.", seatsTold.message().body());
        assertEquals(voyage.toString(), jdbc.queryForObject("SELECT ref_key FROM activity_notification_sent WHERE gate_hash=? AND kind='voyage_seats'",
                String.class, gate), "what it was about, so that it is never told twice");
        Sent second = next(activity, PHONE_PAUL);
        assertEquals("ride_wish", second.message().kind(), "two drivers near him are not enough, nine in Yaoundé do not count");

        drivers = List.of(new PersistentRideService.DriverCell(405, 976, 2), new PersistentRideService.DriverCell(406, 976, 1),
                new PersistentRideService.DriverCell(384, 1150, 9));
        clock.atDouala(monday, 16, 0);
        Sent nearby = next(activity, PHONE_PAUL);
        assertEquals("drivers_nearby", nearby.message().kind());
        assertEquals("3 chauffeurs sont en ligne près de ton dernier départ. C'est le bon moment pour commander.", nearby.message().body(),
                "a count around the area, never a driver or a position");

        rain = true;
        Sent wet = next(activity, PHONE_PAUL);
        assertEquals("city_moment", wet.message().kind());
        assertEquals("Pluie annoncée à Douala", wet.message().title());
        assertTrue(rainAsked.contains("DOUALA"));
        rain = false;

        // The next day: the same voyage is not told again, a city's week is never told without the rides.
        clock.atDouala(monday.plusDays(1), 7, 0);
        for (int i = 0; i < 6; i++) next(activity, PHONE_PAUL);
        assertEquals(1, to(PHONE_PAUL).stream().filter(s -> s.message().kind().equals("voyage_seats")).count(), "once per voyage");
        assertEquals(0, to(PHONE_PAUL).stream().filter(s -> s.message().kind().equals("weekly_rides")).count());

        drivers = List.of();
        clock.atDouala(LocalDate.of(2026, 12, 11), 16, 5);
        Sent friday = next(activity, PHONE_PAUL);
        assertEquals("C'est vendredi soir", friday.message().title());

        clock.atDouala(LocalDate.of(2026, 12, 29), 10, 0);
        Sent month = next(activity, PHONE_PAUL);
        assertEquals("C'est la fin du mois", month.message().title());
        Sent after = next(activity, PHONE_PAUL);
        assertNotEquals("month_end", jdbc.queryForObject("SELECT variant FROM activity_notification_sent WHERE gate_hash=? AND id=?", String.class,
                gate, after.message().data().get("id")), "once a month");
        assertNotNull(bruno);
    }

    /**
     * Founder, 15 December 2026: « une course dans ta ville a été effectuée et toi tu attends quoi ». Only a ride really finished in
     * the person's town, someone else's, ten minutes to two hours ago, twice a day at most; five a day even without one.
     */
    @Test void aRideJustFinishedInTheTownIsToldTwiceADayAtMostAndTheDayStillHasFive() {
        char[] paul = open(PAUL);
        open(AMINA);
        open(BRUNO);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.change(paul, client, true, null);
        jdbc.update("INSERT INTO connection_city (gate_hash,account_id,city_code,source,seen_at) VALUES (?,?,'DOUALA','gps',?)", gate,
                account(PAUL).toString(), sql(clock.instant()));
        var activity = activity(sources());
        LocalDate monday = LocalDate.of(2026, 12, 7);

        // Nothing happened near him: five all the same, all different, none about a ride in town.
        clock.atDouala(monday, 7, 0);
        for (int i = 0; i < 5; i++) next(activity, PHONE_PAUL);
        assertEquals(5, to(PHONE_PAUL).stream().map(s -> s.message().title()).distinct().count());
        assertTrue(to(PHONE_PAUL).stream().allMatch(s -> s.message().kind().equals("ride_wish")));

        // Another town's ride, his own, one finished a minute ago and one of this morning are not told.
        clock.atDouala(monday.plusDays(1), 12, 0);
        Instant noon = clock.instant();
        ride(AMINA, BRUNO, "YAOUNDE", noon.minusSeconds(1200));
        ride(PAUL, BRUNO, "DOUALA", noon.minusSeconds(5400));
        ride(AMINA, BRUNO, "DOUALA", noon.minusSeconds(60));
        ride(AMINA, BRUNO, "DOUALA", noon.minusSeconds(4 * 3600));
        activity.run(noon, 2000);
        assertEquals("ride_wish", to(PHONE_PAUL).get(5).message().kind());

        // Then Amina's, when it is ten minutes old: the town, never a name, a place or a time.
        ride(AMINA, BRUNO, "DOUALA", noon.plusSeconds(3000));
        Sent told = next(activity, PHONE_PAUL);
        assertEquals("city_moment", told.message().kind());
        assertEquals("4 courses à Douala aujourd'hui", told.message().title(), "the town's real number of the day");
        assertTrue(told.message().body().startsWith("Et toi, tu attends quoi"), told.message().body());
        assertEquals("ride-" + monday.plusDays(1) + "-1", jdbc.queryForObject("SELECT ref_key FROM activity_notification_sent WHERE gate_hash=? "
                + "AND variant='ride_done'", String.class, gate), "no ride's id is kept");
        // The same ride is not told twice, a later one is, and that is all for the day.
        ride(AMINA, BRUNO, "DOUALA", told.at().plusSeconds(900));
        Sent second = next(activity, PHONE_PAUL);
        assertEquals("5 courses à Douala aujourd'hui", second.message().title());
        ride(AMINA, BRUNO, "DOUALA", second.at().plusSeconds(900));
        for (int i = 0; i < 5; i++) next(activity, PHONE_PAUL); // the end of that day, then the next one
        assertEquals(2, to(PHONE_PAUL).stream().filter(s -> s.at().atZone(ActivityNotifications.DOUALA).toLocalDate().equals(monday.plusDays(1))
                && s.message().kind().equals("city_moment")).count());

        // Another day, the first ride of the town.
        clock.atDouala(monday.plusDays(3), 12, 0);
        ride(AMINA, BRUNO, "DOUALA", clock.instant().minusSeconds(900));
        Sent one = next(activity, PHONE_PAUL);
        assertEquals("Une course a été effectuée à Douala", one.message().title());
        for (Sent s : to(PHONE_PAUL)) assertEquals(PushSender.SILENT_CHANNEL, s.message().channel(), "only the rides ring");
    }

    /** A ride finished in a town, written as the services would (only the columns read here matter). */
    private void ride(String rider, String driver, String city, Instant ended) {
        String quote = UUID.randomUUID().toString(), search = UUID.randomUUID().toString(), id = UUID.randomUUID().toString();
        LocalDateTime at = sql(ended.minus(Duration.ofMinutes(40)));
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,"
                + "band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at,city_code) VALUES (?,?,?,?,?,'shared',1,500,'launch-v1','B01',150,150,'cle-locale',?,?,?,?)",
                gate, quote, account(rider).toString(), mac(), mac(), new byte[32], at, at.plusMinutes(5), city);
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,reservation_id,request_mac,created_at,expires_at) "
                + "VALUES (?,?,?,?,'matched',?,?,?,?)", gate, search, quote, account(rider).toString(), id, mac(), at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,ended_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                + "VALUES (?,?,?,?,?,'shared',1,150,15,135,'launch-v1','finished',NULL,?,?,'cle-locale',?,?,?)", gate, id, search,
                account(rider).toString(), account(driver).toString(), at.plusMinutes(3), sql(ended), mac(), new byte[16], at);
    }
    private static String mac() { byte[] value = new byte[32]; new SecureRandom().nextBytes(value); return java.util.HexFormat.of().formatHex(value); }

    /**
     * The switch « Activité et bons plans » stops them, and the person is counted under the kind of the last one received;
     * a phone that no longer takes them too. An opening is counted once and only for one's own notification.
     */
    @Test void openingsTheSwitchAndPhonesThatNoLongerTakeThemAreCountedByKind() {
        char[] paul = open(PAUL), amina = open(AMINA);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(amina, client, PHONE_AMINA, "android");
        notifications.change(paul, client, true, null);
        notifications.change(amina, client, true, null);
        var activity = activity(sources());
        clock.atDouala(LocalDate.of(2026, 12, 7), 8, 0);
        Sent first = next(activity, PHONE_PAUL);
        UUID id = UUID.fromString(first.message().data().get("id"));

        activity.opened(amina, client, id);
        assertEquals(0, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND opened_at IS NOT NULL"),
                "another person's notification: nothing changes, nothing is said");
        activity.opened(paul, client, UUID.randomUUID());
        activity.opened(paul, client, id);
        Instant openedAt = clock.instant();
        clock.advance(60);
        activity.opened(paul, client, id);
        assertEquals(sql(openedAt.truncatedTo(java.time.temporal.ChronoUnit.MICROS)), jdbc.queryForObject(
                "SELECT opened_at FROM activity_notification_sent WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, id.toString()), "counted once");
        assertThrows(RuntimeException.class, () -> activity.opened("y".repeat(43).toCharArray(), client, id));

        notifications.changeLanguage(paul, client, "en");
        Sent english = next(activity, PHONE_PAUL);
        assertTrue(Arrays.stream(ActivityNotifications.WISHES_EN).anyMatch(t -> t[0].equals(english.message().title())), english.message().title());

        notifications.change(paul, client, false, null);
        assertEquals(List.of("ride_wish|switch"), jdbc.queryForList("SELECT CONCAT(kind,'|',cause) FROM activity_notification_optout WHERE gate_hash=?",
                String.class, gate), "counted under the last one received, without a name");
        for (int i = 0; i < 5; i++) {
            notifications.change(paul, client, true, null);
            notifications.change(paul, client, false, null);
        }
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=?"),
                "switching again and again counts once a day (security review, 13 December 2026)");
        // Founder, 14 December 2026 (« Oui, corrige-les »): the count keeps a kind, a cause and the day, nothing of the person.
        assertEquals(List.of("cause", "created_at", "gate_hash", "id", "kind"), jdbc.queryForList("SELECT COLUMN_NAME FROM information_schema.COLUMNS "
                + "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='activity_notification_optout' ORDER BY COLUMN_NAME", String.class));
        LocalDate today = LocalDate.ofInstant(clock.instant(), ActivityNotifications.DOUALA);
        assertEquals(sql(today.atStartOfDay(ActivityNotifications.DOUALA).toInstant()), jdbc.queryForObject(
                "SELECT created_at FROM activity_notification_optout WHERE gate_hash=?", LocalDateTime.class, gate), "the day, never the moment");
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_optout_day WHERE gate_hash=? AND account_id='" + account(PAUL) + "'"),
                "the once-a-day mark, kept two days at most");
        int before = to(PHONE_PAUL).size();
        gone.add(PHONE_AMINA); // Amina blocked the notifications in her phone's settings.
        clock.atDouala(LocalDate.of(2026, 12, 7), 19, 55);
        activity.run(clock.instant(), 2000);
        clock.atDouala(LocalDate.of(2026, 12, 8), 12, 0);
        activity.run(clock.instant(), 2000);
        assertEquals(before, to(PHONE_PAUL).size(), "the switch off: nothing more");
        assertEquals(0, rows("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id='" + account(AMINA) + "'"), "the phone is forgotten");
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=? AND cause='device'"));
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND state='none'"), "nothing could reach her");
        activity.run(clock.instant().plusSeconds(3600), 2000);
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND state='none'"), "without a phone she is left alone");

        // The counts of turn-offs are kept 90 days, then go (a little at each round).
        jdbc.update("INSERT INTO activity_notification_optout (gate_hash,id,kind,cause,created_at) VALUES (?,?,'ride_wish','switch',?)",
                gate, UUID.randomUUID().toString(), sql(clock.instant().minus(Duration.ofDays(91))));
        assertEquals(3, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=?"));
        // The once-a-day marks: yesterday's and today's stay, older ones go.
        jdbc.update("INSERT INTO activity_optout_day (gate_hash,account_id,slot_day,cause) VALUES (?,?,?,'switch')", gate, account(PAUL).toString(),
                LocalDate.ofInstant(clock.instant(), ActivityNotifications.DOUALA).minusDays(3));
        assertEquals(3, rows("SELECT COUNT(*) FROM activity_optout_day WHERE gate_hash=?"));
        activity.run(clock.instant().plusSeconds(3 * 3600), 2000);
        assertEquals(2, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=?"), "the old one is gone, the recent ones stay");
        assertEquals(2, rows("SELECT COUNT(*) FROM activity_optout_day WHERE gate_hash=?"), "the mark of three days ago is gone");
    }

    /**
     * Never to approved drivers, never to someone in the app or in a ride right now, nothing without a push service or
     * when the founder sets zero; the weekly reminder of K45 no longer goes by push (e-mails stay): the two never stack.
     */
    @Test void notToDriversNorToSomeoneBusyNorWithoutAPushServiceNorAtZero() {
        char[] paul = open(PAUL), bruno = open(BRUNO);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(bruno, client, PHONE_BRUNO, "android");
        notifications.change(paul, client, true, null);
        notifications.change(bruno, client, true, null);
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','approved',1,3,'cle-1',?,?,?,?)", gate, UUID.randomUUID().toString(), account(BRUNO).toString(), new byte[32], now, now, now);
        var activity = activity(sources());

        clock.atDouala(LocalDate.of(2026, 12, 7), 12, 0);
        notifications.preferences(paul, client); // Paul is in the app right now.
        var round = activity.run(clock.instant(), 2000);
        assertEquals(1, round.skipped(), "in the app: the slot waits");
        assertEquals(0, round.sent());
        clock.advance(21 * 60);
        assertEquals(1, activity.run(clock.instant(), 2000).sent());
        clock.atDouala(LocalDate.of(2026, 12, 7), 19, 54);
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), activity.run(clock.instant(), 2000),
                "too close to 20:00: nothing that a phone back online could show at night (security review, 13 December 2026)");
        clock.atDouala(LocalDate.of(2026, 12, 7), 19, 59);
        activity.run(clock.instant(), 2000);
        assertTrue(to(PHONE_BRUNO).isEmpty(), "never to an approved driver");

        var withoutPush = new ActivityNotifications(sessions, jdbc, new NotificationService(sessions, jdbc, vault, macKey, null, emails,
                NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com")), sources());
        long rowsBefore = rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=?");
        clock.atDouala(LocalDate.of(2026, 12, 8), 15, 0);
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), withoutPush.run(clock.instant(), 2000));
        assertEquals(rowsBefore, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=?"), "no row without a push service");

        jdbc.update("INSERT INTO activity_notification_setting (gate_hash,per_day,start_hour,end_hour,weekly_rides_min,updated_at,updated_by) "
                + "VALUES (?,0,8,20,100,?,?)", gate, sql(clock.instant()), account(PAUL).toString());
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), activity.run(clock.instant(), 2000), "zero: none at all");

        // K45's weekly reminder: by e-mail only now.
        int pushes = sent.size();
        jdbc.update("UPDATE identity_account SET email_verified_at=? WHERE gate_hash=?", sql(clock.instant()), gate);
        var weekly = new NotificationService(sessions, jdbc, vault, macKey, push(), emails,
                NotificationService.Settings.withoutWeeklyPush(true, 50, "https://ouimoon.com"));
        clock.advance(20 * 86_400);
        clock.atDouala(clock.instant().atZone(ActivityNotifications.DOUALA).toLocalDate(), 10, 0);
        var reminded = weekly.remind(clock.instant(), 100);
        assertEquals(0, reminded.pushed(), "no weekly push any more");
        assertTrue(reminded.emailed() >= 1, "the e-mail reminder stays");
        assertEquals(pushes, sent.size());
    }

    /**
     * Security review of 13 December 2026: a push service that refuses one subscription neither stops the round for the
     * others nor makes Ouimoon forget it; without Firebase, an Android phone is left aside and the ride alerts wait; a web
     * key that can no longer be read is replaced instead of stopping the server.
     */
    @Test void aRefusedSubscriptionNeverHoldsBackTheOthersAndAnUnreadableKeyIsReplaced() {
        char[] paul = open(PAUL), amina = open(AMINA);
        String browser = browser();
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(amina, client, browser, "web");
        notifications.change(paul, client, true, null);
        notifications.change(amina, client, true, null);
        refused.add(PHONE_PAUL);
        var activity = activity(sources());
        clock.atDouala(LocalDate.of(2026, 12, 7), 8, 0);
        int failed = 0;
        String paulTried = "SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND state='none' AND account_id='" + account(PAUL) + "'";
        for (int i = 0; i < 12 * 13 && (to(browser).isEmpty() || rows(paulTried) == 0); i++) {
            failed += activity.run(clock.instant(), 2000).failed();
            clock.advance(300);
        }
        assertEquals(1, to(browser).size(), "Amina receives hers");
        assertEquals(0, failed, "a refusal for one phone is not an outage");
        assertEquals(1, rows("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id='" + account(PAUL) + "'"), "nor forgotten");
        assertTrue(rows(paulTried) >= 1, "his turn came, and nothing reached him");

        // Without Firebase: the website only; the Android phone is neither tried nor counted, and the ride alerts wait.
        PushSender webOnly = new PushRouter(null, push());
        assertFalse(webOnly.serves(PHONE_PAUL));
        assertTrue(webOnly.serves(browser));
        var noFirebase = new NotificationService(sessions, jdbc, vault, macKey, webOnly, emails,
                NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
        assertTrue(noFirebase.pushConfigured());
        assertTrue(noFirebase.alertsConfigured(), "the website's notifications carry the ride alerts too");
        assertTrue(notifications.alertsConfigured());
        refused.clear();
        int before = sent.size();
        assertEquals(NotificationService.Delivery.NONE, noFirebase.deliver(account(PAUL), new PushSender.Message("Ouimoon", "Bonjour",
                "ride_wish", Map.of(), ActivityNotifications.CHANNEL, 600, false), clock.instant()));
        assertEquals(before, sent.size(), "nothing tried for the phone");
        // Neither Firebase nor the website's key: no sender at all; nothing is sent, nothing breaks.
        var nothing = new NotificationService(sessions, jdbc, vault, macKey, null, emails,
                NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
        assertFalse(nothing.pushConfigured());
        assertFalse(nothing.alertsConfigured());
        assertEquals(NotificationService.Delivery.NONE, nothing.deliver(account(PAUL), new PushSender.Message("Ouimoon", "Bonjour",
                "ride_wish", Map.of(), ActivityNotifications.CHANNEL, 600, false), clock.instant()));
        assertFalse(nothing.alert(account(PAUL), new PushSender.Alert("Ouimoon", "Une course près de toi", "ride_offer", 60)));
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false),
                new ActivityNotifications(sessions, jdbc, nothing, sources()).run(clock.instant(), 2000));

        // The server's web key: made once, kept, replaced when it can no longer be read.
        var random = new SecureRandom();
        var made = WebPushKeys.loadOrCreate(jdbc, gate, vault, random, clock.instant());
        assertArrayEquals(made.getPublic().getEncoded(), WebPushKeys.loadOrCreate(jdbc, gate, vault, random, clock.instant()).getPublic().getEncoded());
        jdbc.update("UPDATE web_push_key SET private_cipher=? WHERE gate_hash=?", new byte[48], gate);
        var replaced = WebPushKeys.loadOrCreate(jdbc, gate, vault, random, clock.instant());
        assertFalse(Arrays.equals(made.getPublic().getEncoded(), replaced.getPublic().getEncoded()), "a new pair instead of a server that cannot start");
        assertArrayEquals(replaced.getPublic().getEncoded(), WebPushKeys.loadOrCreate(jdbc, gate, vault, random, clock.instant()).getPublic().getEncoded());
        assertEquals(1, rows("SELECT COUNT(*) FROM web_push_key WHERE gate_hash=?"));
    }

    /**
     * Founder, 13 December 2026 (« l'app ne crash pas »): a round holds with nobody and with thousands of people (timed,
     * well within the five minutes between rounds), keeps to its limit, and a push service that fails or breaks stops the
     * round cleanly after twenty failures in a row instead of throwing or going on for everyone; the next round resumes.
     */
    /**
     * Founder, 14 December 2026 (« Oui, corrige-les »): gone or expired is forgotten at the first answer; a passing error
     * (an outage, a quota, too slow) never forgets anything, however long it lasts; a subscription its push service keeps
     * refusing is forgotten after three refusals over a day, and only if that service delivered to someone else meanwhile
     * (otherwise the fault may be ours and nobody is forgotten). Each phone forgotten counts once among the turn-offs.
     */
    @Test void goneIsForgottenAtOnceAPassingErrorNeverAndARefusalOnlyWhenOthersReceiveTheirs() {
        char[] paul = open(PAUL), amina = open(AMINA), bruno = open(BRUNO);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(amina, client, PHONE_AMINA, "android");
        notifications.registerDevice(bruno, client, PHONE_BRUNO, "android");
        var message = new PushSender.Message("Ouimoon", "Une course ?", "ride_wish", Map.of(), ActivityNotifications.CHANNEL, 600, false);
        String devicesOf = "SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id='%s'";
        String refusalsOf = "SELECT refusals FROM push_device WHERE gate_hash=? AND account_id='%s'";
        String optouts = "SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=? AND cause='device'";
        clock.atDouala(LocalDate.of(2026, 12, 7), 8, 0);

        failing.add(PHONE_BRUNO);
        for (int i = 0; i < 10; i++) {
            assertEquals(NotificationService.Delivery.FAILED, notifications.deliver(account(BRUNO), message, clock.instant()));
            clock.advance(8 * 3600);
        }
        assertEquals(1, rows(devicesOf.formatted(account(BRUNO))), "a passing error for three days: nothing forgotten");
        assertEquals(0, rows(refusalsOf.formatted(account(BRUNO))), "nor counted as a refusal");
        assertEquals(0, rows(optouts));

        refused.add(PHONE_PAUL);
        for (int i = 0; i < 6; i++) {
            assertEquals(NotificationService.Delivery.NONE, notifications.deliver(account(PAUL), message, clock.instant()));
            clock.advance(12 * 3600);
        }
        assertEquals(1, rows(devicesOf.formatted(account(PAUL))), "refused for three days while nobody received anything: the fault may be ours");
        assertEquals(6, rows(refusalsOf.formatted(account(PAUL))));
        assertEquals(0, rows(optouts));

        assertEquals(NotificationService.Delivery.SENT, notifications.deliver(account(AMINA), message, clock.instant()));
        clock.advance(60);
        assertEquals(NotificationService.Delivery.NONE, notifications.deliver(account(PAUL), message, clock.instant()));
        assertEquals(0, rows(devicesOf.formatted(account(PAUL))), "Amina received hers: the refusal is about Paul's subscription alone");
        assertEquals(1, rows(optouts), "counted once, without a name");

        refused.clear();
        refused.add(PHONE_AMINA);
        for (int i = 0; i < 3; i++) {
            notifications.deliver(account(AMINA), message, clock.instant());
            clock.advance(60);
        }
        assertEquals(1, rows(refusalsOf.formatted(account(AMINA))), "three refusals within the hour are one moment");
        clock.advance(3600);
        notifications.deliver(account(AMINA), message, clock.instant());
        assertEquals(2, rows(refusalsOf.formatted(account(AMINA))));
        refused.clear();
        assertEquals(NotificationService.Delivery.SENT, notifications.deliver(account(AMINA), message, clock.instant()));
        assertEquals(0, rows(refusalsOf.formatted(account(AMINA))), "received again: the count starts over");
        assertEquals(0, rows("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND refused_since IS NOT NULL AND account_id='" + account(AMINA) + "'"));
        refused.add(PHONE_AMINA);
        clock.advance(2 * 24 * 3600);
        notifications.deliver(account(AMINA), message, clock.instant());
        assertEquals(1, rows(devicesOf.formatted(account(AMINA))), "the first refusal of a new series: kept");

        failing.clear();
        gone.add(PHONE_BRUNO);
        assertEquals(NotificationService.Delivery.NONE, notifications.deliver(account(BRUNO), message, clock.instant()));
        assertEquals(0, rows(devicesOf.formatted(account(BRUNO))), "gone: forgotten at the first answer");
        assertEquals(2, rows(optouts));

        // The counts are about people: Bruno's tablet lost the same day does not count twice; Amina turning the switch off
        // and losing her phone the same day counts once for each cause.
        String tablet = "hM5nS2aT_UwB:APA91bH-tablette-de-bruno-0004";
        notifications.registerDevice(bruno, client, tablet, "android");
        gone.add(tablet);
        notifications.deliver(account(BRUNO), message, clock.instant());
        assertEquals(0, rows(devicesOf.formatted(account(BRUNO))));
        assertEquals(2, rows(optouts), "the same person, the same day, the same cause: once");
        notifications.change(amina, client, true, null);
        notifications.change(amina, client, false, null);
        refused.clear();
        gone.add(PHONE_AMINA);
        notifications.deliver(account(AMINA), message, clock.instant());
        assertEquals(3, rows(optouts));
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=? AND cause='switch'"));

        // An account being closed is never counted nor marked (second review of 14 December 2026).
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                sql(clock.instant().plus(Duration.ofDays(30))), gate, account(PAUL).toString());
        clock.advance(24 * 3600);
        ActivityLog.optedOut(jdbc, gate, account(PAUL).toString(), "switch", clock.instant());
        assertEquals(0, rows("SELECT COUNT(*) FROM activity_optout_day WHERE gate_hash=? AND account_id='" + account(PAUL) + "' AND cause='switch'"));
        assertEquals(1, rows("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=? AND cause='switch'"));
    }

    @Test void nobodyThenThousandsAndAPushServiceThatFailsOrBreaks() {
        var activity = activity(sources());
        clock.atDouala(LocalDate.of(2026, 12, 7), 10, 30);
        long started = System.nanoTime();
        assertEquals(new ActivityNotifications.Round(0, 0, 0, 0, false), activity.run(clock.instant(), 2000), "nobody: nothing, no error");
        long emptyMillis = (System.nanoTime() - started) / 1_000_000;

        int people = 2500;
        clock.atDouala(LocalDate.of(2026, 12, 4), 9, 0);
        long creating = System.nanoTime();
        for (int n = 0; n < people; n++) {
            String clientOf = UUID.randomUUID().toString();
            char[] token;
            try (SessionGrant grant = emails.register(String.format("ngono.fouda.%04d@gmail.com", n), PASSWORD, clientOf)) {
                token = grant.token().clone();
            }
            notifications.registerDevice(token, clientOf, String.format("cX%04dpQ_RtY:APA91bH-telephone-de-cliente-%04d", n, n), "android");
            notifications.change(token, clientOf, true, null);
            Arrays.fill(token, '\0');
        }
        long creatingSeconds = (System.nanoTime() - creating) / 1_000_000_000L;

        clock.atDouala(LocalDate.of(2026, 12, 7), 10, 30); // every first slot of the day is due
        started = System.nanoTime();
        var round = activity.run(clock.instant(), 2000);
        long roundMillis = (System.nanoTime() - started) / 1_000_000;
        assertEquals(2000, round.sent(), "the round keeps to its limit");
        assertFalse(round.stopped());
        started = System.nanoTime();
        var rest = activity.run(clock.instant(), 2000);
        long restMillis = (System.nanoTime() - started) / 1_000_000;
        assertEquals(people - 2000, rest.sent(), "the others at the next round, nobody twice");
        assertEquals(people, sent.stream().map(Sent::token).distinct().count());
        assertTrue(roundMillis < ActivityNotifications.ROUND_BUDGET.toMillis(), "2000 sends within a round's budget: " + roundMillis + " ms");
        System.out.printf("ACTIVITY_LOAD empty=%d ms; %d people created in %d s; round of 2000=%d ms; round of %d=%d ms%n",
                emptyMillis, people, creatingSeconds, roundMillis, people - 2000, restMillis);

        // The push service fails for everyone, then throws: twenty in a row, and the round stops without an error.
        PushSender dead = new PushSender() {
            @Override public Result send(String deviceToken, String title, String body) { return Result.FAILED; }
            @Override public Result deliver(String deviceToken, Message message) { return Result.FAILED; }
        };
        PushSender broken = new PushSender() {
            @Override public Result send(String deviceToken, String title, String body) { throw new IllegalStateException("BROKEN"); }
            @Override public Result deliver(String deviceToken, Message message) { throw new IllegalStateException("BROKEN"); }
        };
        clock.atDouala(LocalDate.of(2026, 12, 7), 13, 30); // the second slots
        for (PushSender failing : List.of(dead, broken)) {
            var down = new ActivityNotifications(sessions, jdbc, new NotificationService(sessions, jdbc, vault, macKey, failing, emails,
                    NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com")), sources());
            var stopped = assertDoesNotThrow(() -> down.run(clock.instant(), 2000));
            assertTrue(stopped.stopped(), "stopped early");
            assertEquals(ActivityNotifications.STOP_AFTER_FAILURES, stopped.failed(), "after twenty failures in a row");
            assertEquals(0, stopped.sent());
        }
        assertEquals(2 * ActivityNotifications.STOP_AFTER_FAILURES, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=? AND state='failed'"));
        int before = sent.size();
        var back = activity.run(clock.instant(), 2000);
        assertEquals(2000, back.sent(), "the service is back: the round goes on");
        assertEquals(before + 2000, sent.size());
    }

    /**
     * Founder, 14 December 2026 (« fais un test réel pour que je puisse vérifier »): « M'envoyer une notification
     * maintenant ». Right away and at any hour since the person asks, to the caller's own phone only once « Activité et
     * bons plans » is on; three an hour; never one of the day's five and without an id; a passing error forgets nothing,
     * a phone that no longer takes them is forgotten.
     */
    @Test void aTrialGoesRightAwayToTheCallersOwnPhoneOnlyThreeAnHourAndIsNotOneOfTheDay() {
        char[] paul = open(PAUL), amina = open(AMINA);
        notifications.registerDevice(paul, client, PHONE_PAUL, "android");
        notifications.registerDevice(amina, client, PHONE_AMINA, "android");
        var activity = activity(sources());
        clock.atDouala(LocalDate.of(2026, 12, 8), 22, 45); // at night: the person asks for it now
        assertEquals(ActivityNotifications.Trial.NOT_REGISTERED, activity.trial(paul, client, PHONE_PAUL), "nothing before the person's yes");
        assertTrue(sent.isEmpty());

        notifications.change(paul, client, true, null);
        assertEquals(ActivityNotifications.Trial.SENT, activity.trial(paul, client, PHONE_PAUL));
        assertEquals(1, to(PHONE_PAUL).size());
        PushSender.Message first = to(PHONE_PAUL).getFirst().message();
        assertEquals("ride_wish", first.kind(), "the message the rounds would choose now");
        assertTrue(java.util.Arrays.stream(ActivityNotifications.WISHES_FR).anyMatch(w -> w[0].equals(first.title()) && w[1].equals(first.body())));
        assertEquals(ActivityNotifications.CHANNEL, first.channel());
        assertTrue(first.data().isEmpty(), "no id: its opening is not counted");
        assertEquals(600, first.ttlSeconds(), "kept ten minutes at most by the push service");
        assertEquals(0, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=?"), "not one of the day's five");

        // Point 2: Amina, her own switch on, cannot send to Paul's phone; an unknown phone gets nothing.
        notifications.change(amina, client, true, null);
        assertEquals(ActivityNotifications.Trial.NOT_REGISTERED, activity.trial(amina, client, PHONE_PAUL));
        assertEquals(ActivityNotifications.Trial.NOT_REGISTERED, activity.trial(amina, client, PHONE_BRUNO));
        assertEquals(1, sent.size(), "only Paul's own trial left");
        // Point 5: a token that is not one, no session.
        assertThrows(NotificationService.NotificationException.class, () -> activity.trial(paul, client, "' OR 1=1 --"));
        assertThrows(NotificationService.NotificationException.class, () -> activity.trial(paul, client, null));
        assertThrows(RuntimeException.class, () -> activity.trial("a".repeat(43).toCharArray(), client, PHONE_PAUL));

        // Point 7: three tries an hour per account (Amina's two took none of Paul's).
        clock.advance(60);
        assertEquals(ActivityNotifications.Trial.SENT, activity.trial(paul, client, PHONE_PAUL));
        clock.advance(60);
        assertEquals(ActivityNotifications.Trial.SENT, activity.trial(paul, client, PHONE_PAUL));
        clock.advance(60);
        assertEquals(ActivityNotifications.Trial.TOO_MANY, activity.trial(paul, client, PHONE_PAUL));
        assertEquals(3, to(PHONE_PAUL).size());
        clock.advance(3600);
        assertEquals(ActivityNotifications.Trial.NOT_REGISTERED, activity.trial(paul, client, PHONE_AMINA), "nor Paul to Amina's phone");
        assertEquals(ActivityNotifications.Trial.SENT, activity.trial(paul, client, PHONE_PAUL), "an hour later, again");
        assertEquals(0, to(PHONE_AMINA).size());

        // A passing error forgets nothing; a phone that no longer takes them is forgotten at once.
        String paulsPhones = "SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id='" + account(PAUL) + "'";
        failing.add(PHONE_PAUL);
        clock.advance(3600);
        assertEquals(ActivityNotifications.Trial.FAILED, activity.trial(paul, client, PHONE_PAUL));
        assertEquals(1, rows(paulsPhones));
        failing.clear();
        // A refusal of this one phone is a failure, never « no longer signed up »: the phone is kept (security review).
        refused.add(PHONE_PAUL);
        assertEquals(ActivityNotifications.Trial.FAILED, activity.trial(paul, client, PHONE_PAUL));
        assertEquals(1, rows(paulsPhones));
        refused.clear();
        gone.add(PHONE_PAUL);
        assertEquals(ActivityNotifications.Trial.NOT_REGISTERED, activity.trial(paul, client, PHONE_PAUL));
        assertEquals(0, rows(paulsPhones));
        assertEquals(4, to(PHONE_PAUL).size());
        assertEquals(0, rows("SELECT COUNT(*) FROM activity_notification_sent WHERE gate_hash=?"));
    }

    // ---- Helpers ----

    private PushSender push() {
        return new PushSender() {
            @Override public Result send(String deviceToken, String title, String body) {
                return deliver(deviceToken, new Message(title, body, "reminder", Map.of(), null, 0, false));
            }
            @Override public Result deliver(String deviceToken, Message message) {
                if (gone.contains(deviceToken)) return Result.GONE;
                if (refused.contains(deviceToken)) return Result.REFUSED;
                if (failing.contains(deviceToken)) return Result.FAILED; // an outage, a quota, too slow
                sent.add(new Sent(deviceToken, message, clock.instant()));
                lastDelivered.put(message.kind(), clock.instant());
                return Result.SENT;
            }
            @Override public boolean deliveredSince(String deviceToken, String kind, Instant since) {
                Instant last = lastDelivered.get(kind);
                return last != null && !last.isBefore(since);
            }
        };
    }

    private ActivityNotifications.Sources sources() {
        return new ActivityNotifications.Sources(now -> drivers, (account, since) -> departure, (now, from, to) -> seats.stream()
                .filter(s -> !s.departureAt().isBefore(from) && s.departureAt().isBefore(to)).toList(), (city, now) -> {
                    rainAsked.add(city);
                    return rain;
                });
    }

    private ActivityNotifications activity(ActivityNotifications.Sources sources) {
        return new ActivityNotifications(sessions, jdbc, notifications, sources);
    }

    /** Rounds every five minutes from now until this phone receives one (within the day). */
    private Sent next(ActivityNotifications activity, String phone) {
        int before = to(phone).size();
        for (int i = 0; i < 12 * 24; i++) {
            activity.run(clock.instant(), 2000);
            if (to(phone).size() > before) return to(phone).get(before);
            clock.advance(300);
        }
        throw new AssertionError("NOTHING_RECEIVED");
    }

    private List<Sent> to(String phone) { return sent.stream().filter(s -> s.token().equals(phone)).toList(); }

    /** A browser's subscription as the website sends it: a push service's address, the browser's key, its secret. */
    private static String browser() {
        try {
            var generator = java.security.KeyPairGenerator.getInstance("EC");
            generator.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"));
            var key = (java.security.interfaces.ECPublicKey) generator.generateKeyPair().getPublic();
            byte[] point = new byte[65], auth = new byte[16];
            point[0] = 4;
            byte[] x = key.getW().getAffineX().toByteArray(), y = key.getW().getAffineY().toByteArray();
            System.arraycopy(x, Math.max(0, x.length - 32), point, 1 + Math.max(0, 32 - x.length), Math.min(32, x.length));
            System.arraycopy(y, Math.max(0, y.length - 32), point, 33 + Math.max(0, 32 - y.length), Math.min(32, y.length));
            new SecureRandom().nextBytes(auth);
            return WebPushSender.token("https://fcm.googleapis.com/fcm/send/dXk2ZmJhc2U6QVBBOTFiSHFM", point, auth);
        } catch (java.security.GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    private char[] open(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) {
            accounts.put(email, grant.accountId());
            return grant.token().clone();
        }
    }

    private UUID account(String email) { return accounts.get(email); }

    private long rows(String query) {
        Long value = jdbc.queryForObject(query, Long.class, gate);
        return value == null ? 0 : value;
    }

    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }

    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
        void atDouala(LocalDate day, int hour, int minute) { time.set(day.atTime(hour, minute).atZone(ActivityNotifications.DOUALA).toInstant()); }
    }
}
