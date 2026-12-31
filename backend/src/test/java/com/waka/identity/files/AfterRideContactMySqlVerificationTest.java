package com.waka.identity.files;

import com.waka.geo.GeoPoint;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.otp.*;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.*;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.*;
import java.util.*;
import java.util.concurrent.*;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.*;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.*;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 30 December 2026 (« si un client se rend compte qu'il a oublié un truc, il peut contacter le chauffeur depuis le
 * chat ou bien faire sonner le téléphone du chauffeur »; « 30 minutes »), on the real MySQL: who may still write and ring
 * after a ride, until when, and how often.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AfterRideContactMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MovingClock clock;
    private Codes codes;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentQuoteService quotes;
    private PersistentRideService rides;
    private RideChatService chat;
    private String gate, otpGate;
    /** What reached a phone: « ring:<account> » or « message:<account>:<driver or client> ». */
    private final List<String> told = Collections.synchronizedList(new ArrayList<>());
    private Login aminata, paul, brice;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[13][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MovingClock(); codes = new Codes();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), codes, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(120), Duration.ofDays(110)), clock);
        gate = sessions.identityGateHash();
        var applications = new PersistentDriverApplicationService(sessions, jdbc, manager, new AdmissionCrypto(keys[3], keys[4], "cle-1", random),
                Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[5], keys[6], "cle-1", random), fares, "launch-v1",
                (a, b) -> new BigDecimal("3000"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[7], keys[8], "cle-1", random), clock);
        chat = new RideChatService(sessions, jdbc, new PrivateFileStore(storage, keys[9], keys[10], "cle-1", random),
                new ProfileCrypto(keys[11], keys[12], "cle-1", random));
        chat.useAlerts(new RideChatService.AfterRideAlerts() {
            @Override public void clientRings(UUID driver) { told.add("ring:" + driver); }
            @Override public void messageAfterRide(UUID to, boolean toDriver) { told.add("message:" + to + ":" + (toDriver ? "driver" : "client")); }
        });
        chat.useNames(new RideChatService.Names() {
            @Override public String ofDriver(UUID driver) { return "Paul"; }
            @Override public String ofClient(UUID client) { return "Aminata"; }
        });
        aminata = login(1); paul = login(2); brice = login(3);
    }

    @AfterEach void clean() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("incident", "ride_ring", "ride_message", "push_device", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence",
                        "admin_session", "admin_totp", "admin_grant", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
            if (jdbc != null && otpGate != null) {
                jdbc.update("DELETE FROM otp_verification WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_rate_event WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_challenge WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_gate WHERE gate_hash=?", otpGate);
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void bothStillWriteForThirtyMinutesAfterTheRideThenNobody() throws Exception {
        UUID ride = ride("finished");
        clock.advance(Duration.ofMinutes(30).minusSeconds(1));
        assertEquals("client", send(aminata, ride, "J'ai oublié mon sac").by());
        assertEquals("driver", send(paul, ride, "Je l'ai trouvé").by());
        var photo = chat.sendPhoto(paul.token, paul.client, ride, UUID.randomUUID(), "image/jpeg", jpeg());
        assertEquals("photo", photo.kind());
        for (Login one : List.of(aminata, paul)) {
            assertEquals(3, chat.messages(one.token, one.client, ride).size());
            assertTrue(chat.photo(one.token, one.client, ride, photo.messageId()).jpeg().length > 0);
        }
        refused(FileException.Code.CONTACT_BLOCKED, () -> send(aminata, ride, "Appelle-moi au 677 12 34 56"));
        refused(FileException.Code.NOT_FOUND, () -> send(brice, ride, "Bonjour"));
        clock.advance(Duration.ofSeconds(1));
        for (Login one : List.of(aminata, paul)) {
            refused(FileException.Code.NOT_EDITABLE, () -> send(one, ride, "Tu es là ?"));
            refused(FileException.Code.NOT_EDITABLE, () -> chat.sendPhoto(one.token, one.client, ride, UUID.randomUUID(), "image/jpeg", jpeg()));
            assertEquals(List.of(), chat.messages(one.token, one.client, ride), "nothing of the other person is kept on the screens (founder, 31 December 2026)");
            refused(FileException.Code.NOT_FOUND, () -> chat.photo(one.token, one.client, ride, photo.messageId()));
        }
        refused(FileException.Code.NOT_FOUND, () -> chat.messages(brice.token, brice.client, ride));
        assertEquals(3, chat.reviewMessages(ride.toString()).size(), "the assistance still reads them, for a dispute");
        assertNotNull(chat.reviewPhotoFile(ride.toString(), photo.messageId().toString()));
        refused(FileException.Code.NOT_EDITABLE, () -> ring(aminata, ride));
    }

    /** Nobody travelled: nothing can have been left in the car. */
    @Test void aRideThatNeverTookPlaceClosesAtOnce() {
        for (String state : List.of("cancelled_by_client", "cancelled_by_driver", "client_absent", "expired")) {
            UUID ride = ride(state);
            refused(FileException.Code.NOT_EDITABLE, () -> send(aminata, ride, "Bonjour"));
            refused(FileException.Code.NOT_EDITABLE, () -> ring(aminata, ride));
        }
        assertEquals(List.of(), chat.afterRides(aminata.token, aminata.client));
        assertEquals(List.of(), told);
    }

    @Test void theClientRingsThreeTimesTwoMinutesApartAndNobodyElseDoes() {
        UUID ride = ride("finished");
        Instant at = clock.instant();
        UUID key = UUID.randomUUID();
        var first = chat.ring(aminata.token, aminata.client, ride, key);
        assertEquals(new RideChatService.RingView(at, 2, at.plusSeconds(120), false, false), first);
        assertTrue(chat.ring(aminata.token, aminata.client, ride, key).idempotentReplay(), "the answer was lost: it rang once");
        clock.advance(Duration.ofSeconds(119));
        refused(FileException.Code.TOO_MANY_ATTEMPTS, () -> ring(aminata, ride));
        clock.advance(Duration.ofSeconds(1));
        assertEquals(1, ring(aminata, ride).left());
        clock.advance(Duration.ofMinutes(2));
        var last = ring(aminata, ride);
        assertEquals(0, last.left());
        assertNull(last.next());
        clock.advance(Duration.ofMinutes(5));
        refused(FileException.Code.TOO_MANY_ATTEMPTS, () -> ring(aminata, ride));
        refused(FileException.Code.NOT_AUTHORIZED, () -> ring(paul, ride));
        refused(FileException.Code.NOT_FOUND, () -> ring(brice, ride));
        refused(FileException.Code.NOT_FOUND, () -> ring(aminata, UUID.randomUUID()));
        assertEquals(Collections.nCopies(3, "ring:" + paul.account), told);
    }

    /** On the road the driver is not disturbed: the ring is for what was left behind. */
    @Test void nobodyRingsDuringTheRide() {
        for (String state : List.of("confirmed", "driver_arrived", "boarded")) {
            UUID ride = ride(state);
            refused(FileException.Code.NOT_EDITABLE, () -> ring(aminata, ride));
        }
        assertEquals(List.of(), told);
    }

    @Test void tenTouchesAtOnceRingOnce() throws Exception {
        UUID ride = ride("finished");
        try (var threads = Executors.newFixedThreadPool(10)) {
            var start = new CountDownLatch(1);
            List<Future<Boolean>> all = new ArrayList<>();
            for (int i = 0; i < 10; i++) all.add(threads.submit(() -> {
                start.await();
                try { ring(aminata, ride); return true; } catch (FileException e) { return false; }
            }));
            start.countDown();
            int rang = 0;
            for (var one : all) if (one.get(30, TimeUnit.SECONDS)) rang++;
            assertEquals(1, rang);
        }
        assertEquals(1, told.size());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM ride_ring WHERE gate_hash=?", Integer.class, gate));
    }

    /** The client is told when no phone of the driver can ring: silence would pass for a driver who does not answer. */
    @Test void theClientKnowsWhetherAPhoneCanRing() {
        UUID ride = ride("finished");
        jdbc.update("INSERT INTO push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,platform,created_at,last_seen_at) VALUES (?,?,?,?,?,'cle-1','android',?,?)",
                gate, UUID.randomUUID().toString(), paul.account.toString(), "b".repeat(64), new byte[60], sql(clock.instant()), sql(clock.instant()));
        assertTrue(ring(aminata, ride).phoneReady());
    }

    @Test void eachOneSeesTheRidesStillOpenAndTheirsOnly() {
        UUID old = ride("finished");
        clock.advance(Duration.ofMinutes(20));
        UUID recent = ride("finished");
        Instant ended = clock.instant();
        ride("boarded");
        send(aminata, recent, "J'ai oublié mon sac");
        ring(aminata, recent);
        assertEquals(new RideChatService.AfterRide(recent, "client", "Paul", ended, ended.plus(Duration.ofMinutes(30)), 0, 2, ended.plusSeconds(120), ended),
                chat.afterRides(aminata.token, aminata.client).getFirst());
        var driver = chat.afterRides(paul.token, paul.client);
        assertEquals(List.of(recent, old), driver.stream().map(RideChatService.AfterRide::reservationId).toList(), "the latest first");
        assertEquals(new RideChatService.AfterRide(recent, "driver", "Aminata", ended, ended.plus(Duration.ofMinutes(30)), 1, 0, null, ended), driver.getFirst());
        assertNull(driver.getLast().lastRingAt());
        assertEquals(List.of(), chat.afterRides(brice.token, brice.client));
        clock.advance(Duration.ofMinutes(10));
        assertEquals(List.of(recent), chat.afterRides(paul.token, paul.client).stream().map(RideChatService.AfterRide::reservationId).toList());
        clock.advance(Duration.ofMinutes(20));
        assertEquals(List.of(), chat.afterRides(aminata.token, aminata.client));
    }

    /** What was written during the ride is not a call about something left behind. */
    @Test void onlyTheMessagesSentSinceTheEndCount() {
        UUID ride = ride("boarded");
        send(aminata, ride, "Je suis devant");
        clock.advance(Duration.ofMinutes(10));
        end(ride);
        assertEquals(0, chat.afterRides(paul.token, paul.client).getFirst().waitingMessages());
        assertEquals(List.of(), told, "during the ride the screens are open");
    }

    /** Whoever wrote back is not called again at each opening of the app; something new calls again. */
    @Test void onceAnsweredNothingWaitsAnyMore() {
        UUID ride = ride("finished");
        send(aminata, ride, "J'ai oublié mon sac");
        ring(aminata, ride);
        clock.advance(Duration.ofMinutes(1));
        send(paul, ride, "Je l'ai trouvé");
        var driver = chat.afterRides(paul.token, paul.client).getFirst();
        assertEquals(0, driver.waitingMessages());
        assertNull(driver.lastRingAt());
        var passenger = chat.afterRides(aminata.token, aminata.client).getFirst();
        assertEquals(1, passenger.waitingMessages());
        assertNotNull(passenger.lastRingAt(), "the client still sees when the phone rang");
        clock.advance(Duration.ofMinutes(2));
        ring(aminata, ride);
        assertEquals(clock.instant(), chat.afterRides(paul.token, paul.client).getFirst().lastRingAt());
    }

    /** The driver's app is often closed by then: a message reaches his phone, one notification a minute at most. */
    @Test void aMessageAfterTheRideReachesTheOtherPhoneWithoutFloodingIt() {
        UUID ride = ride("finished");
        UUID key = UUID.randomUUID();
        chat.send(aminata.token, aminata.client, ride, key, "J'ai oublié mon sac");
        chat.send(aminata.token, aminata.client, ride, key, "J'ai oublié mon sac");
        send(aminata, ride, "Un sac noir");
        send(paul, ride, "Je regarde");
        assertEquals(List.of("message:" + paul.account + ":driver", "message:" + aminata.account + ":client"), told);
        clock.advance(Duration.ofSeconds(61));
        send(aminata, ride, "Merci");
        assertEquals(3, told.size());
    }

    /** Somebody who writes without stopping is still heard once a minute, not once for all. */
    @Test void aMessageEveryFiftySecondsStillReachesThePhone() {
        UUID ride = ride("finished");
        for (int i = 0; i < 5; i++) {
            send(aminata, ride, "Tu as trouvé mon sac ?");
            clock.advance(Duration.ofSeconds(50));
        }
        assertEquals(Collections.nCopies(3, "message:" + paul.account + ":driver"), told, "at 0, 100 and 200 seconds");
    }

    /**
     * A danger was reported on this ride. Whoever reported it is closed at once. The other one keeps the same thirty minutes
     * as after any ride, or they would guess it: what they send is kept for the assistance alone, and reaches nobody.
     */
    @Test void aDangerReportedClosesTheContactWithoutTellingTheOther() throws Exception {
        for (String[] kind : new String[][] {{"safety", "0"}, {"safety", "1"}}) for (boolean byClient : new boolean[] {true, false}) {
            Login reporter = byClient ? aminata : paul, other = byClient ? paul : aminata;
            UUID ride = ride("finished");
            report(other, ride, "behaviour", 0);
            assertEquals(byClient ? "client" : "driver", send(reporter, ride, "C'est toi qui as mon sac ?").by(), "an ordinary report changes nothing");
            var before = chat.afterRides(other.token, other.client).getFirst();
            told.clear();
            report(reporter, ride, kind[0], Integer.parseInt(kind[1]));

            refused(FileException.Code.NOT_EDITABLE, () -> send(reporter, ride, "Réponds-moi"));
            assertEquals(List.of(), chat.afterRides(reporter.token, reporter.client));
            assertEquals(List.of(before), chat.afterRides(other.token, other.client), "the same card, until the same hour");
            assertEquals(1, chat.messages(other.token, other.client, ride).size());

            send(other, ride, "Tu es là ?");
            var photo = chat.sendPhoto(other.token, other.client, ride, UUID.randomUUID(), "image/jpeg", jpeg());
            assertEquals(3, chat.messages(other.token, other.client, ride).size(), "sent, as any message");
            if (byClient) refused(FileException.Code.NOT_EDITABLE, () -> ring(aminata, ride));
            else assertEquals(2, ring(aminata, ride).left(), "her ring leaves, and nobody hears it");
            assertEquals(List.of(), told, "no notification");
            assertEquals(List.of(), chat.messages(reporter.token, reporter.client, ride), "nothing reaches the one who asked for help");
            refused(FileException.Code.NOT_FOUND, () -> chat.photo(reporter.token, reporter.client, ride, photo.messageId()));
            assertEquals(3, chat.reviewMessages(ride.toString()).size(), "the assistance reads it");

            clock.advance(Duration.ofMinutes(30));
            refused(FileException.Code.NOT_EDITABLE, () -> send(other, ride, "Tu es là ?"));
            assertEquals(List.of(), chat.afterRides(other.token, other.client));
            assertEquals(List.of(), chat.messages(other.token, other.client, ride));
        }
        UUID both = ride("finished");
        for (Login one : List.of(aminata, paul)) report(one, both, "safety", 0);
        for (Login one : List.of(aminata, paul)) {
            refused(FileException.Code.NOT_EDITABLE, () -> send(one, both, "Réponds-moi"));
            assertEquals(List.of(), chat.afterRides(one.token, one.client));
        }
        UUID going = ride("boarded");
        report(aminata, going, "safety", 0);
        assertEquals("driver", send(paul, going, "Je suis là").by(), "during the ride both still find each other");
        assertEquals(1, chat.messages(aminata.token, aminata.client, going).size());
    }

    /** Second review of 31 December 2026: not even their number, nor a screen that wakes up for them. */
    @Test void noCountOfMessagesReachesTheOneWhoReportedADangerNorAnybodyOnceItIsOver() {
        var signals = new com.waka.notifications.ScreenSignals();
        chat.useSignals(signals);
        UUID ride = ride("boarded");
        assertEquals(Set.of("aminata", "paul"), woken(signals, () -> send(aminata, ride, "Je suis là")));
        report(paul, ride, "safety", 0);
        assertEquals(Set.of("aminata", "paul"), woken(signals, () -> send(aminata, ride, "Où es-tu ?")));
        assertEquals(2, rides.ride(paul.token, paul.client, ride).messagesFromOther(), "during the ride both still find each other");
        end(ride);
        assertEquals(Set.of("aminata"), woken(signals, () -> send(aminata, ride, "Tu es là ?")), "her own phones only");
        assertEquals(Set.of("aminata"), woken(signals, () -> ring(aminata, ride)));
        assertEquals(0, rides.ride(paul.token, paul.client, ride).messagesFromOther());
        UUID quiet = ride("finished");
        send(aminata, quiet, "J'ai oublié mon sac");
        assertEquals(1, rides.ride(paul.token, paul.client, quiet).messagesFromOther());
        clock.advance(Duration.ofMinutes(30));
        assertEquals(0, rides.ride(paul.token, paul.client, quiet).messagesFromOther());
    }
    /** Whose screens this makes read again. */
    private Set<String> woken(com.waka.notifications.ScreenSignals signals, Runnable action) {
        var marks = new HashMap<String, String>();
        var people = Map.of("aminata", aminata, "paul", paul);
        people.forEach((name, who) -> signals.listen(who.account, null, news -> marks.put(name, news.next()), news -> { }));
        action.run();
        var woken = new HashSet<String>();
        people.forEach((name, who) -> {
            var line = signals.listen(who.account, marks.get(name), news -> { if (!news.parts().isEmpty()) woken.add(name); }, news -> { });
            if (line != null) line.leave();
        });
        return woken;
    }

    /** A phone that refuses a notification never undoes a message or a ring. */
    @Test void aNotificationThatFailsUndoesNothing() {
        UUID ride = ride("finished");
        chat.useAlerts(new RideChatService.AfterRideAlerts() {
            @Override public void clientRings(UUID driver) { throw new IllegalStateException("panne"); }
            @Override public void messageAfterRide(UUID to, boolean toDriver) { throw new IllegalStateException("panne"); }
        });
        assertEquals(2, ring(aminata, ride).left());
        assertEquals("client", send(aminata, ride, "J'ai oublié mon sac").by());
    }

    @Test void theRingsAreErasedWithTheMessages() {
        UUID ride = ride("finished");
        ring(aminata, ride);
        chat.sweep(clock.instant().plus(RideChatService.KEPT).minusSeconds(1), 500);
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM ride_ring WHERE gate_hash=?", Integer.class, gate));
        chat.sweep(clock.instant().plus(RideChatService.KEPT), 500);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM ride_ring WHERE gate_hash=?", Integer.class, gate));
    }

    // ---- Helpers ----

    private RideChatService.MessageView send(Login who, UUID ride, String text) { return chat.send(who.token, who.client, ride, UUID.randomUUID(), text); }
    private RideChatService.RingView ring(Login who, UUID ride) { return chat.ring(who.token, who.client, ride, UUID.randomUUID()); }
    private static void refused(FileException.Code code, org.junit.jupiter.api.function.Executable call) {
        assertEquals(code, assertThrows(FileException.class, call).code());
    }

    /** A ride of Aminata with Paul, written in this state; over at this very moment unless it goes on. */
    private UUID ride(String state) {
        boolean active = Set.of("confirmed", "driver_arrived", "boarded").contains(state);
        jdbc.update("UPDATE ride_reservation SET active_marker=NULL WHERE gate_hash=?", gate);
        var quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        UUID search = rides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId()).searchId(), id = UUID.randomUUID();
        jdbc.update("UPDATE ride_search SET state='matched' WHERE gate_hash=? AND id=?", gate, search.toString());
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,key_id,boarding_code_mac,boarding_code_cipher,created_at,ended_at) "
                + "VALUES (?,?,?,?,?,'shared',1,500,50,450,'launch-v1',?,?,?,'cle-1',?,?,?,?)",
                gate, id.toString(), search.toString(), aminata.account.toString(), paul.account.toString(), state, active ? 1 : null,
                sql(clock.instant()), "a".repeat(64), new byte[40], sql(clock.instant()), active ? null : sql(clock.instant()));
        return id;
    }
    private void report(Login by, UUID ride, String category, int emergency) {
        jdbc.update("DELETE FROM incident WHERE gate_hash=? AND ride_reservation_id=? AND reporter_account_id=?", gate, ride.toString(), by.account.toString());
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,category,emergency,"
                + "state,open_marker,version,request_mac,payload_mac,created_at,updated_at) VALUES (?,?,'ride',?,?,?,?,?,?,?,'open',1,1,?,?,?,?)", gate, UUID.randomUUID().toString(), ride.toString(), by.account.toString(), by == paul ? "driver" : "client",
                aminata.account.toString(), paul.account.toString(), category, emergency, mac(), mac(), sql(clock.instant()), sql(clock.instant()));
    }
    private static String mac() {
        return UUID.randomUUID().toString().replace("-", "").repeat(2);
    }
    private void end(UUID ride) {
        jdbc.update("UPDATE ride_reservation SET state='finished',active_marker=NULL,ended_at=? WHERE gate_hash=? AND id=?", sql(clock.instant()), gate, ride.toString());
    }
    private Login login(int n) {
        String phone = "+23767" + String.format("%07d", 1_000_000 + n), client = UUID.randomUUID().toString();
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        var proof = otp.verify(challenge.id(), client, UUID.randomUUID(), codes.code.clone());
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId(), client); }
    }
    private static byte[] jpeg() throws Exception {
        var out = new ByteArrayOutputStream();
        ImageIO.write(new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB), "jpeg", out);
        return out.toByteArray();
    }
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Codes implements SmsGateway {
        private char[] code;
        @Override public Submission send(SmsMessage message) { code = message.code(); return Submission.ACCEPTED; }
    }
    private static final class MovingClock extends Clock {
        private volatile Instant time = Instant.parse("2026-10-29T10:00:00Z");
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return time; }
        void advance(Duration by) { time = time.plus(by); }
    }
}
