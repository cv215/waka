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
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * K102 on real MySQL (founder, 26 December 2026): « met une notification qui signale à tout les chauffeur qu'une course +
 * lieu(ville) a été commandé ». Random keys give each run its own namespace; pushes are captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class OrderedRideNoticesMySqlVerificationTest {
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr", CLIENT = "serge.ondoa@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private final List<EmailSender.Message> mails = new ArrayList<>();
    private final List<PushSender.Message> pushes = new ArrayList<>();
    private final java.util.Map<String, UUID> accounts = new java.util.HashMap<>();
    private PersistentSessionService sessions;
    private EmailAccounts emails;
    private com.waka.identity.session.EmailBudget budget;
    private boolean pushDown;
    private final java.util.Map<String, char[]> tokens = new java.util.HashMap<>();
    private ProfileCrypto vault;
    private byte[] macKey;
    private String gate;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], emailEnc = new byte[32], emailMac = new byte[32],
                pushEnc = new byte[32], pushMac = new byte[32];
        macKey = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac, macKey }) random.nextBytes(key);
        clock = new MutableClock();
        try {
            var otpCrypto = new OtpCrypto(otpMac, otpEnc, random);
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofDays(90), Duration.ofDays(60)), clock);
            gate = sessions.identityGateHash();
            budget = com.waka.identity.session.EmailBudget.standard(() -> clock.instant().toEpochMilli());
            emails = new EmailAccounts(sessions, new ProfileCrypto(emailEnc, emailMac, "email-local", random),
                    new PasswordHasher(1_000, random), mails::add, EmailAccounts.Policy.standard(), random, budget);
            vault = new ProfileCrypto(pushEnc, pushMac, "push-local", random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc != null && gate != null) {
            // A phone that stops taking notifications is counted (anonymously) in activity_notification_optout since 13 December 2026.
            for (String table : List.of("driver_order_notice", "driver_alert_setting", "ride_search", "quote", "driver_application", "activity_notification_optout", "activity_optout_day", "activity_notification_sent", "push_device", "notification_preference",
                    "identity_email_code", "identity_password_failure",
                    "identity_session_recovery", "identity_session", "identity_account", "identity_session_gate")) {
                jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
            }
        }
        if (macKey != null) Arrays.fill(macKey, (byte) 0);
    }

    @Test void everyApprovedDriverIsToldOfTheTownInSilenceAndNeverTwiceWithinTenMinutes() {
        var notices = notices(account -> false);
        for (String driver : List.of(PAUL, AMINA)) { open(driver); phone(driver); file(driver, "approved", clock.instant()); }
        open(CLIENT);
        assertEquals(NOTHING, notices.run(clock.instant()), "no ride ordered, nobody told");
        UUID ride = order(CLIENT, "DOUALA");
        clock.advance(40);
        assertEquals(new OrderedRideNotices.Round(2, 0, false), notices.run(clock.instant()));
        var told = pushes.getLast();
        assertEquals("Une course vient d’être commandée à Douala", told.title());
        assertEquals("Mets-toi en ligne sur Ouimoon pour recevoir les courses près de toi.", told.body());
        assertFalse(PushSender.RINGING.contains(told.kind()), "it never rings");
        assertEquals(PushSender.SILENT_CHANNEL, told.channel());
        assertFalse(told.urgent());
        assertTrue(told.data().isEmpty(), "nothing on the ride nor on who ordered it");
        assertTrue(told.ttlSeconds() <= 600, "never shown long after");
        assertFalse((told.title() + told.body()).contains(ride.toString()));
        // The same ride is told once, even by a second server or after a restart.
        for (int minute = 0; minute < 15; minute++) {
            clock.advance(60);
            assertEquals(NOTHING, notices(account -> false).run(clock.instant()));
        }

        // Three rides in two towns within the ten minutes: one message for all of them.
        for (int i = 0; i < 4; i++) open("client" + i + "@gmail.com");
        order("client0@gmail.com", "YAOUNDE");
        assertEquals(2, notices.run(clock.instant()).sent());
        assertEquals("Une course vient d’être commandée à Yaoundé", pushes.getLast().title());
        clock.advance(120);
        order("client1@gmail.com", "DOUALA");
        order("client3@gmail.com", "DOUALA");
        order(CLIENT, "DOUALA"); // his second in half an hour: not counted
        clock.advance(60);
        order("client2@gmail.com", "BAFOUSSAM");
        for (int minute = 0; minute < 6; minute++) {
            clock.advance(60);
            assertEquals(NOTHING, notices.run(clock.instant()), "ten minutes at least between two messages");
        }
        clock.advance(60);
        assertEquals(2, notices.run(clock.instant()).sent());
        assertEquals("3 courses viennent d’être commandées", pushes.getLast().title());
        assertEquals("2 à Douala, 1 à Bafoussam. Mets-toi en ligne sur Ouimoon pour recevoir les courses près de toi.", pushes.getLast().body());
        assertEquals(6, pushes.size());
    }

    @Test void onlyTheApprovedDriversWithAPhoneAndTheSwitchOnAreTold() {
        var notices = notices(account -> account.equals(accounts.get("examen@gmail.com")));
        String joel = "joel.mbarga@gmail.com", rose = "rose.ngo@gmail.com", luc = "luc.fotso@gmail.com", examiner = "examen@gmail.com", lea = "lea.manga@gmail.com";
        char[] paul = open(PAUL);
        for (String person : List.of(AMINA, joel, rose, luc, examiner, lea, CLIENT)) open(person);
        for (String person : List.of(PAUL, AMINA, joel, rose, examiner, lea, CLIENT)) phone(person); // Luc has no phone signed up
        file(PAUL, "approved", clock.instant());
        file(AMINA, "submitted", clock.instant());
        file(joel, "withdrawn", clock.instant());
        for (String person : List.of(rose, luc, examiner, lea)) file(person, "approved", clock.instant());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, account(rose).toString());
        jdbc.update("INSERT INTO driver_alert_setting (gate_hash,account_id,order_alerts,updated_at) VALUES (?,?,0,?)", gate, account(lea).toString(), utc(clock.instant()));
        order(CLIENT, "DOUALA");
        assertEquals(1, notices.run(clock.instant()).sent(), "not approved, withdrawn, suspended, no phone, switched off, a store's examiner: nobody but Paul");

        // His own switch, on by default; the other alert keeps its own.
        assertTrue(notices.on(paul, client));
        assertFalse(notices.change(paul, client, false));
        assertFalse(notices.on(paul, client));
        assertEquals(1, jdbc.queryForObject("SELECT nearby_alerts FROM driver_alert_setting WHERE gate_hash=? AND account_id=?", Integer.class, gate, account(PAUL).toString()));
        clock.advance(3_600);
        order(CLIENT, "DOUALA");
        assertEquals(NOTHING, notices.run(clock.instant()));
        assertTrue(notices.change(paul, client, true));
        assertEquals(1, notices.run(clock.instant()).sent());
        // The order of the examiner is no news to anybody, nor his own to a driver.
        clock.advance(3_600);
        order(examiner, "DOUALA");
        order(PAUL, "DOUALA");
        assertEquals(NOTHING, notices.run(clock.instant()));
        assertEquals(2, pushes.size());
    }

    @Test void aClientWhoOrdersAgainAndAgainLightsUpNoPhoneAndAnOldOrderIsNoNews() {
        var notices = notices(account -> false);
        open(PAUL); phone(PAUL); file(PAUL, "approved", clock.instant());
        open(CLIENT);
        int told = 0;
        for (int minute = 0; minute < 60; minute++) {
            if (minute % 2 == 0) order(CLIENT, "DOUALA");
            told += notices.run(clock.instant()).sent();
            clock.advance(60);
        }
        assertEquals(2, told, "an hour of orders two minutes apart: the first one of each half hour");
        clock.advance(3_600);
        order(CLIENT, "DOUALA");
        clock.advance(13 * 60);
        assertEquals(NOTHING, notices.run(clock.instant()), "a server back after an outage does not tell what is over");
        // Ordered then given up: no news. The next one of the same client still counts.
        clock.advance(3_600);
        UUID givenUp = order(CLIENT, "DOUALA");
        giveUp(givenUp);
        clock.advance(40);
        assertEquals(NOTHING, notices.run(clock.instant()));
        order(CLIENT, "DOUALA");
        assertEquals(1, notices.run(clock.instant()).sent());
    }

    @Test void givingUpAndOrderingAgainForAnHourTellsNoMoreThanStaying() {
        var notices = notices(account -> false);
        open(PAUL); phone(PAUL); file(PAUL, "approved", clock.instant());
        open(CLIENT);
        int told = 0;
        UUID last = null;
        for (int minute = 0; minute < 60; minute++) {
            if (minute % 2 == 0) {
                if (last != null) giveUp(last);
                last = order(CLIENT, "DOUALA");
            }
            told += notices.run(clock.instant()).sent();
            clock.advance(60);
        }
        assertEquals(2, told, "once in each half hour");
    }
    private void giveUp(UUID search) {
        jdbc.update("UPDATE ride_search SET state='cancelled' WHERE gate_hash=? AND id=?", gate, search.toString());
    }

    @Test void anOutageOfThePushServiceStopsTheRoundAndTheOthersGetTheirTurn() {
        for (int i = 0; i < 25; i++) { open("chauffeur" + i + "@gmail.com"); phone("chauffeur" + i + "@gmail.com"); file("chauffeur" + i + "@gmail.com", "approved", clock.instant()); }
        open(CLIENT);
        order(CLIENT, "DOUALA");
        var notices = notices(account -> false);
        pushDown = true;
        assertEquals(new OrderedRideNotices.Round(0, OrderedRideNotices.STOP_AFTER_FAILURES, true), notices.run(clock.instant()));
        pushDown = false;
        clock.advance(60);
        assertEquals(new OrderedRideNotices.Round(5, 0, false), notices.run(clock.instant()));
    }

    @Test void theMessageStaysShortInBothLanguagesAndNamesNoUnknownTown() {
        var cities = java.util.stream.Stream.of("DOUALA", "YAOUNDE", "BAFOUSSAM", "NGAOUNDERE", "SANGMELIMA", null, "AUTRE", "FRANCE").toList();
        for (boolean english : new boolean[] { false, true }) {
            for (String city : cities) {
                var one = OrderedRideNotices.text(english, List.of(new OrderedRideNotices.Ordered("a", city, clock.instant())));
                assertTrue(one.title().length() <= 80 && one.body().length() <= 240, one.title());
                assertFalse(one.title().contains("AUTRE") || one.title().contains("null"), one.title());
            }
            var all = OrderedRideNotices.text(english, java.util.stream.IntStream.range(0, 900).mapToObj(i -> new OrderedRideNotices.Ordered("c" + i, cities.get(i % 8), clock.instant())).toList());
            assertTrue(all.title().length() <= 80 && all.body().length() <= 240, all.body());
        }
        assertEquals("Une course vient d’être commandée dans une autre ville", OrderedRideNotices.text(false, List.of(new OrderedRideNotices.Ordered("a", null, clock.instant()))).title());
        assertEquals("2 rides were just ordered in Douala", OrderedRideNotices.text(true, List.of(new OrderedRideNotices.Ordered("a", "DOUALA", clock.instant()),
                new OrderedRideNotices.Ordered("b", "DOUALA", clock.instant()))).title());
        assertEquals("Une course vient d’être commandée en France", OrderedRideNotices.text(false, List.of(new OrderedRideNotices.Ordered("a", "FRANCE", clock.instant()))).title());
    }

    // ---- Helpers ----

    private static final OrderedRideNotices.Round NOTHING = new OrderedRideNotices.Round(0, 0, false);

    private OrderedRideNotices notices(java.util.function.Predicate<UUID> examiner) { return new OrderedRideNotices(sessions, jdbc, service(), examiner); }
    private NotificationService service() {
        PushSender push = new PushSender() {
            @Override public Result send(String token, String title, String body) { throw new AssertionError("a message with its kind only"); }
            @Override public Result deliver(String token, Message message) {
                if (pushDown) return Result.FAILED;
                pushes.add(message);
                return Result.SENT;
            }
        };
        return new NotificationService(sessions, jdbc, vault, macKey, push, emails, NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
    }
    private void phone(String email) {
        service().registerDevice(tokens.get(email), client, "eJ2kP9xQ_RtY:APA91bH-telephone-" + UUID.randomUUID(), "android");
    }
    private UUID order(String email, String city) {
        UUID quote = UUID.randomUUID(), search = UUID.randomUUID();
        String account = account(email).toString(), fare = jdbc.queryForObject("SELECT MIN(version) FROM fare_schedule", String.class);
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,band_code,place_price_xaf,total_xaf,"
                + "key_id,points_cipher,created_at,expires_at,city_code) VALUES (?,?,?,?,?,'shared',1,3000,?,'B01',420,420,'local',?,?,?,?)", gate, quote.toString(), account,
                (quote.toString() + UUID.randomUUID()).replace("-", ""), "b".repeat(64), fare, new byte[64], utc(clock.instant()), utc(clock.instant().plusSeconds(300)), city);
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,request_mac,created_at,expires_at) VALUES (?,?,?,?,'searching',?,?,?)", gate,
                search.toString(), quote.toString(), account, (search.toString() + UUID.randomUUID()).replace("-", ""), utc(clock.instant()), utc(clock.instant().plusSeconds(300)));
        return search;
    }
    private UUID file(String email, String state, Instant at) {
        UUID id = UUID.randomUUID();
        boolean open = !List.of("refused", "withdrawn").contains(state);
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi',?,?,1,'local',?,?,?,?)", gate, id.toString(), account(email).toString(), state, open ? 1 : null, new byte[64], utc(at), utc(at),
                "draft".equals(state) ? null : utc(at));
        return id;
    }
    private static java.time.LocalDateTime utc(Instant at) { return java.time.LocalDateTime.ofInstant(at, ZoneOffset.UTC); }

    private char[] open(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) {
            accounts.put(email, grant.accountId());
            tokens.put(email, grant.token().clone());
            return tokens.get(email);
        }
    }

    private UUID account(String email) { return accounts.get(email); }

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
    }
}
