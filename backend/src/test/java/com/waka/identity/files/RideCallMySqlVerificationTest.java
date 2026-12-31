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
import java.math.BigDecimal;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.*;
import java.util.*;
import java.util.concurrent.*;
import org.junit.jupiter.api.*;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.*;
import static org.junit.jupiter.api.Assertions.*;

/**
 * K112 (founder, 30 and 31 December 2026: « est-ce qu'on peut mettre l'appel dans le chat », « Oui, construis-le »), on the real
 * MySQL: who may call whom, when and how often, what each phone learns, and how a call always ends.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class RideCallMySqlVerificationTest {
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
    private RideCallService calls;
    private String gate, otpGate;
    /** What reached a phone: « call:<account>:<driver or client> » or « missed:<account> ». */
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
        calls = service(CallRelayTest.relay());
        aminata = login(1); paul = login(2); brice = login(3);
    }

    @AfterEach void clean() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("incident", "ride_call", "ride_message", "push_device", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence",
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

    private RideCallService service(CallRelay relay) {
        var made = new RideCallService(sessions, jdbc, new PrivateFileStore(storage, keys[9], keys[10], "cle-1", new SecureRandom()), relay, clock);
        made.useAlerts(new RideCallService.CallAlerts() {
            @Override public void calls(UUID to, boolean toDriver) { told.add("call:" + to + ":" + (toDriver ? "driver" : "client")); }
            @Override public void again(UUID to, boolean toDriver, Duration left) { told.add("again:" + left.toSeconds()); }
            @Override public void missed(UUID to, boolean toDriver) { told.add("missed:" + to); }
        });
        made.useNames(new RideChatService.Names() {
            @Override public String ofDriver(UUID driver) { return "Paul"; }
            @Override public String ofClient(UUID client) { return "Aminata"; }
        });
        return made;
    }

    /** The whole call, as the two phones make it. */
    @Test void theTwoTalkAndEachLearnsOnlyWhatItNeeds() {
        UUID ride = ride("confirmed");
        var call = place(aminata, ride);
        assertEquals("ringing", call.state());
        assertTrue(call.mine());
        assertEquals("Paul", call.otherFirstName());
        assertEquals("driver", call.otherRole());
        assertEquals(clock.instant().plusSeconds(45), call.until());
        assertNotNull(call.relay());
        assertEquals(List.of("call:" + paul.account + ":driver"), told);
        assertEquals("ringing", calls.describe(aminata.token, aminata.client, call.callId(), voice("offre")).state());

        var rings = calls.now(paul.token, paul.client).call();
        assertEquals(call.callId(), rings.callId());
        assertFalse(rings.mine());
        assertEquals("Aminata", rings.otherFirstName());
        assertNull(rings.description(), "nothing to connect with before the answer");
        assertNull(rings.relay());

        var answered = calls.answer(paul.token, paul.client, call.callId());
        assertEquals("joining", answered.state());
        assertTrue(answered.description().contains("offre"));
        assertNotEquals(call.relay().username(), answered.relay().username());
        assertNull(look(aminata, call).description(), "Paul has said nothing yet");
        assertEquals("talking", calls.describe(paul.token, paul.client, call.callId(), voice("reponse")).state());
        var talking = look(aminata, call);
        assertTrue(talking.description().contains("reponse"));
        assertEquals(clock.instant().plusSeconds(300), talking.until());

        for (int i = 0; i < 9; i++) { clock.advance(Duration.ofSeconds(10)); look(aminata, call); look(paul, call); }
        assertEquals("hung_up", calls.end(aminata.token, aminata.client, call.callId()).reason());
        assertEquals("over", look(paul, call).state());
        assertNull(look(paul, call).description());
        assertNull(calls.now(paul.token, paul.client).call());
        for (Login one : List.of(aminata, paul)) {
            assertEquals(List.of(new RideCallService.PastCall(call.until().minusSeconds(45), "client", "hung_up", 90)), calls.past(one.token, one.client, ride));
        }
        assertEquals(1, told.size(), "nobody missed anything");
    }

    /** Founder, 31 December 2026: thirty minutes after the ride, the calls leave the two phones; the assistance keeps them. */
    @Test void thePastCallsLeaveThePhonesWithTheContact() {
        UUID ride = ride("confirmed");
        var call = place(aminata, ride);
        calls.end(aminata.token, aminata.client, call.callId());
        jdbc.update("UPDATE ride_reservation SET state='finished',ended_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, ride.toString());
        clock.advance(Duration.ofMinutes(30).minusSeconds(1));
        for (Login one : List.of(aminata, paul)) assertEquals(1, calls.past(one.token, one.client, ride).size());
        clock.advance(Duration.ofSeconds(1));
        for (Login one : List.of(aminata, paul)) assertEquals(List.of(), calls.past(one.token, one.client, ride));
        refused(CallException.Code.NOT_FOUND, () -> calls.past(brice.token, brice.client, ride));
        assertEquals(1, calls.reviewCalls(ride.toString()).size());
    }

    /** As the messages: once out of the car, whoever reported a danger finds nothing left of the other one. */
    @Test void afterADangerThePastCallsLeaveThePhoneOfTheOneWhoReported() {
        UUID ride = ride("boarded");
        calls.end(paul.token, paul.client, place(paul, ride).callId());
        report(aminata, ride, "safety", 0);
        clock.advance(Duration.ofSeconds(61));
        var ringing = place(paul, ride);
        assertEquals("ringing", ringing.state());
        // The server stops while it rings for him alone.
        service(CallRelayTest.relay()).restarted();
        assertEquals(1, calls.past(aminata.token, aminata.client, ride).size(), "she never learns of the second one");
        assertEquals(2, calls.past(paul.token, paul.client, ride).size());
        assertEquals("unheard", calls.reviewCalls(ride.toString()).getLast().outcome());
        jdbc.update("UPDATE ride_reservation SET state='finished',active_marker=NULL,ended_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, ride.toString());
        assertEquals(List.of(), calls.past(aminata.token, aminata.client, ride));
        assertEquals(2, calls.past(paul.token, paul.client, ride).size(), "nothing changes for him");
    }

    @Test void onlyTheTwoOfTheRideAndOnlyOncePaid() {
        UUID ride = ride("confirmed");
        refused(CallException.Code.NOT_FOUND, () -> place(brice, ride));
        refused(CallException.Code.NOT_FOUND, () -> calls.past(brice.token, brice.client, ride));
        var call = place(paul, ride);
        assertEquals("client", call.otherRole());
        for (Runnable one : List.<Runnable>of(() -> look(brice, call), () -> calls.answer(brice.token, brice.client, call.callId()),
                () -> calls.end(brice.token, brice.client, call.callId()), () -> calls.describe(brice.token, brice.client, call.callId(), voice("x")),
                () -> look(paul, view(UUID.randomUUID())))) refused(CallException.Code.NOT_FOUND, one::run);
        assertNull(calls.now(brice.token, brice.client).call());
        assertEquals("ringing", look(paul, call).state());
        calls.end(paul.token, paul.client, call.callId());
        UUID unpaid = ride("confirmed");
        jdbc.update("UPDATE ride_reservation SET state='awaiting_payment' WHERE gate_hash=? AND id=?", gate, unpaid.toString());
        refused(CallException.Code.CALL_CLOSED, () -> place(aminata, unpaid));
        for (String state : List.of("driver_arrived", "boarded")) { UUID open = ride(state); calls.end(aminata.token, aminata.client, place(aminata, open).callId()); }
    }

    @Test void thirtyMinutesAfterTheRideNobodyCallsAnyMoreNorOnceADangerIsReported() {
        UUID ride = ride("finished");
        clock.advance(Duration.ofMinutes(30).minusSeconds(1));
        calls.end(aminata.token, aminata.client, place(aminata, ride).callId());
        clock.advance(Duration.ofSeconds(1));
        for (Login one : List.of(aminata, paul)) refused(CallException.Code.CALL_CLOSED, () -> place(one, ride));
        UUID cancelled = ride("finished");
        jdbc.update("UPDATE ride_reservation SET state='cancelled_by_client' WHERE gate_hash=? AND id=?", gate, cancelled.toString());
        refused(CallException.Code.CALL_CLOSED, () -> place(aminata, cancelled));
        UUID dangerous = ride("finished");
        report(aminata, dangerous, "safety", 0);
        refused(CallException.Code.CALL_CLOSED, () -> place(aminata, dangerous));
    }

    /** During the ride, the one who was reported is in the same car: nothing may tell him so. It rings for him, and nobody answers. */
    @Test void afterADangerTheOtherIsNeverReachedNorToldWhy() {
        UUID ride = ride("boarded");
        report(aminata, ride, "safety", 1);
        refused(CallException.Code.CALL_CLOSED, () -> place(aminata, ride));
        var call = place(paul, ride);
        assertEquals("ringing", call.state());
        assertEquals("Aminata", call.otherFirstName());
        assertNotNull(call.relay());
        assertEquals("ringing", calls.describe(paul.token, paul.client, call.callId(), voice("offre")).state());
        assertNull(calls.now(aminata.token, aminata.client).call(), "her phone never rings");
        for (Runnable one : List.<Runnable>of(() -> look(aminata, call), () -> calls.answer(aminata.token, aminata.client, call.callId()),
                () -> calls.end(aminata.token, aminata.client, call.callId()))) refused(CallException.Code.NOT_FOUND, one::run);
        UUID other = ride("confirmed");
        jdbc.update("UPDATE ride_reservation SET driver_account_id=? WHERE gate_hash=? AND id=?", brice.account.toString(), gate, other.toString());
        calls.end(aminata.token, aminata.client, place(aminata, other).callId());
        for (int i = 0; i < 4; i++) { clock.advance(Duration.ofSeconds(11)); calls.watch(); assertEquals("ringing", look(paul, call).state()); }
        clock.advance(Duration.ofSeconds(1));
        assertEquals("missed", look(paul, call).reason(), "as any call that nobody answers");
        refused(CallException.Code.NOT_FOUND, () -> look(aminata, call));
        refused(CallException.Code.CALL_TOO_SOON, () -> place(paul, ride));
        assertEquals(List.of("call:" + brice.account + ":driver", "missed:" + brice.account), told, "no notification for her");
        assertEquals("missed", calls.past(paul.token, paul.client, ride).getFirst().outcome());
    }

    /** The thirty minutes after the ride too: refused at once, he would know that a danger was reported. */
    @Test void afterTheRideADangerIsNotToldEither() {
        UUID ride = ride("finished");
        var ringing = place(paul, ride);
        report(aminata, ride, "safety", 0);
        calls.watch();
        assertEquals("ringing", look(paul, ringing).state());
        assertNull(calls.now(aminata.token, aminata.client).call(), "her phone falls silent at once");
        calls.end(paul.token, paul.client, ringing.callId());
        clock.advance(Duration.ofSeconds(61));
        told.clear();
        var again = place(paul, ride);
        assertEquals("ringing", again.state());
        assertNull(calls.now(aminata.token, aminata.client).call(), "her phone never rings");
        for (int i = 0; i < 4; i++) { clock.advance(Duration.ofSeconds(11)); calls.watch(); assertEquals("ringing", look(paul, again).state()); }
        clock.advance(Duration.ofSeconds(1));
        assertEquals("missed", look(paul, again).reason());
        assertEquals(List.of(), told);
        refused(CallException.Code.CALL_CLOSED, () -> place(aminata, ride));
        clock.advance(Duration.ofMinutes(30));
        refused(CallException.Code.CALL_CLOSED, () -> place(paul, ride));
    }

    /** Third review of 31 December 2026: begun in time, it rings to its end like any call, past the thirty minutes too. */
    @Test void aCallBegunJustBeforeTheEndTellsNothingOfADangerReportedJustAfter() {
        UUID ride = ride("finished");
        clock.advance(Duration.ofMinutes(30).minusSeconds(10));
        var ringing = place(paul, ride);
        clock.advance(Duration.ofSeconds(15));
        report(aminata, ride, "safety", 0);
        told.clear();
        for (int i = 0; i < 2; i++) { calls.watch(); assertEquals("ringing", look(paul, ringing).state()); clock.advance(Duration.ofSeconds(14)); }
        assertNull(calls.now(aminata.token, aminata.client).call(), "her phone falls silent at once");
        clock.advance(Duration.ofSeconds(3));
        assertEquals("missed", look(paul, ringing).reason());
        assertEquals(List.of(), told, "no missed call on her phone");
    }

    /** « Urgence » or a danger reported, or the ride cancelled: the voice stops for both, ringing, connecting or talking. */
    @Test void aDangerOrACancelledRideEndsTheCallUnderWay() {
        UUID rings = ride("confirmed");
        var ringing = place(paul, rings);
        clock.advance(Duration.ofSeconds(5));
        report(aminata, rings, "safety", 0);
        refused(CallException.Code.NOT_FOUND, () -> calls.answer(aminata.token, aminata.client, ringing.callId()));
        assertNull(calls.now(aminata.token, aminata.client).call(), "her phone falls silent at once");
        // His goes on ringing to the end: a call that stops after a few seconds would tell him.
        for (int i = 0; i < 3; i++) { clock.advance(Duration.ofSeconds(13)); calls.watch(); assertEquals("ringing", look(paul, ringing).state()); }
        clock.advance(Duration.ofSeconds(1));
        assertEquals("missed", look(paul, ringing).reason());
        assertEquals(0, told.stream().filter(t -> t.equals("missed:" + aminata.account)).count(), "no trace on her phone");
        assertEquals("missed", calls.past(paul.token, paul.client, rings).getFirst().outcome());
        assertEquals(List.of(), calls.past(aminata.token, aminata.client, rings), "nor in her messages");
        assertEquals("unheard", calls.reviewCalls(rings.toString()).getFirst().outcome(), "the assistance knows");

        // The caller reports: hers stops ringing at once.
        UUID hers = ride("confirmed");
        var stops = place(aminata, hers);
        report(aminata, hers, "safety", 0);
        calls.watch();
        assertEquals("over", look(aminata, stops).state());
        assertNull(calls.now(paul.token, paul.client).call());

        UUID joins = ride("driver_arrived");
        var joining = place(aminata, joins);
        calls.describe(aminata.token, aminata.client, joining.callId(), voice("offre"));
        calls.answer(paul.token, paul.client, joining.callId());
        report(paul, joins, "safety", 1);
        refused(CallException.Code.CALL_CLOSED, () -> calls.describe(paul.token, paul.client, joining.callId(), voice("reponse")));
        assertEquals("hung_up", look(aminata, joining).reason());

        UUID talks = ride("boarded");
        var talking = talk(talks);
        calls.watch();
        assertEquals("talking", look(aminata, talking).state());
        report(aminata, talks, "behaviour", 0);
        calls.watch();
        assertEquals("talking", look(aminata, talking).state(), "an ordinary report changes nothing");
        report(aminata, talks, "safety", 1);
        calls.watch();
        for (Login one : List.of(aminata, paul)) assertEquals("hung_up", look(one, talking).reason(), "the same words as any call that ends");

        UUID dropped = ride("confirmed");
        var cut = talk(dropped);
        jdbc.update("UPDATE ride_reservation SET state='cancelled_by_client' WHERE gate_hash=? AND id=?", gate, dropped.toString());
        calls.watch();
        assertEquals("hung_up", look(paul, cut).reason());
        assertNull(calls.now(paul.token, paul.client).call());

        // Begun in time, a call goes on to its end, the half hour over or the ride just finished.
        UUID late = ride("finished");
        var last = talk(late);
        jdbc.update("UPDATE ride_reservation SET ended_at=ended_at - INTERVAL 1 HOUR WHERE gate_hash=? AND id=?", gate, late.toString());
        calls.watch();
        assertEquals("talking", look(aminata, last).state());
    }

    @Test void nobodyConnectsWithoutAnswering() {
        var call = place(aminata, ride("confirmed"));
        calls.describe(aminata.token, aminata.client, call.callId(), voice("offre"));
        refused(CallException.Code.CALL_CLOSED, () -> calls.describe(paul.token, paul.client, call.callId(), voice("reponse")));
        assertEquals("ringing", look(aminata, call).state());
    }

    /** Android plays a notification's sound once: it is sent again while the call rings, never after. */
    @Test void aClosedPhoneIsRungAgainWhileTheCallRings() {
        var call = place(aminata, ride("confirmed"));
        for (int i = 0; i < 16; i++) { clock.advance(Duration.ofSeconds(3)); calls.settle(); if (i < 14) look(aminata, call); }
        assertEquals(List.of("call:" + paul.account + ":driver", "again:33", "again:21", "again:9", "missed:" + paul.account), told);
    }

    @Test void aRestartClosesTheCallsThisServerHeld() {
        UUID ride = ride("confirmed");
        place(aminata, ride);
        assertEquals(List.of(), calls.past(paul.token, paul.client, ride));
        var again = service(CallRelayTest.relay());
        again.restarted();
        assertEquals("lost 0", again.past(paul.token, paul.client, ride).stream().map(c -> c.outcome() + " " + c.seconds()).findFirst().orElse(""));
        assertEquals("ringing", again.place(aminata.token, aminata.client, ride, UUID.randomUUID()).state());
    }

    /** Nobody is made to ring without end. */
    @Test void aRefusedCallWaitsAMinuteAndSixCallsAreAll() {
        UUID ride = ride("confirmed");
        for (int i = 0; i < 6; i++) {
            var call = place(aminata, ride);
            assertEquals("declined", calls.end(paul.token, paul.client, call.callId()).reason());
            assertEquals("declined", look(aminata, call).reason());
            if (i == 5) break;
            clock.advance(Duration.ofSeconds(59));
            refused(CallException.Code.CALL_TOO_SOON, () -> place(aminata, ride));
            clock.advance(Duration.ofSeconds(1));
        }
        clock.advance(Duration.ofMinutes(5));
        refused(CallException.Code.CALLS_USED_UP, () -> place(aminata, ride));
        assertEquals("ringing", place(paul, ride).state(), "each has their own six");
        assertEquals(6, told.stream().filter(t -> t.startsWith("call:" + paul.account)).count());
        assertEquals(0, told.stream().filter(t -> t.startsWith("missed:")).count(), "a call refused was not missed");
    }

    /** It rang, then the caller's network fell: he is told that he may call again, so he may. The person called still reads that she missed it. */
    @Test void aCallLostWhileItRangMayBeMadeAgainAtOnce() {
        UUID ride = ride("confirmed");
        calls.end(aminata.token, aminata.client, place(aminata, ride).callId());
        var silent = place(aminata, ride);
        calls.describe(aminata.token, aminata.client, silent.callId(), voice("offre"));
        clock.advance(RideCallService.SILENT_FOR.plusSeconds(1));
        calls.settle();
        assertEquals(List.of("cancelled", "cancelled"), calls.past(paul.token, paul.client, ride).stream().map(RideCallService.PastCall::outcome).toList());
        // Once, never twice in a row: hanging up at once and again would make a phone ring without a pause.
        refused(CallException.Code.CALL_TOO_SOON, () -> place(aminata, ride));
        clock.advance(Duration.ofMinutes(1));
        var third = place(aminata, ride);
        calls.describe(aminata.token, aminata.client, third.callId(), voice("offre"));
        calls.end(aminata.token, aminata.client, third.callId());
        refused(CallException.Code.CALL_TOO_SOON, () -> place(aminata, ride));
    }

    /** The page of the caller was loaded again: reading what rings does not hold the call that it no longer has. */
    @Test void aCallThatNoPhoneHoldsStopsRinging() {
        var call = place(aminata, ride("confirmed"));
        for (int i = 0; i < 2; i++) { clock.advance(Duration.ofSeconds(13)); assertNotNull(calls.now(paul.token, paul.client)); calls.now(aminata.token, aminata.client); }
        assertNull(calls.now(paul.token, paul.client).call());
        assertEquals("cancelled", look(paul, call).reason());
    }

    /** The network fell: the two may call again at once. */
    @Test void aCallThatWasAnsweredMayBeMadeAgainAtOnce() {
        UUID ride = ride("confirmed");
        talk(ride);
        clock.advance(RideCallService.SILENT_FOR.plusSeconds(1));
        calls.settle();
        assertEquals("ringing", place(aminata, ride).state());
        assertEquals("lost", calls.past(paul.token, paul.client, ride).getFirst().outcome());
    }

    @Test void theSameKeyRingsOnce() {
        UUID ride = ride("confirmed"), key = UUID.randomUUID();
        var first = calls.place(aminata.token, aminata.client, ride, key);
        assertEquals(first.callId(), calls.place(aminata.token, aminata.client, ride, key).callId());
        assertEquals(1, told.size());
        calls.end(aminata.token, aminata.client, first.callId());
        refused(CallException.Code.CALL_CLOSED, () -> calls.place(aminata.token, aminata.client, ride, key));
        assertEquals(1, rows());
    }

    @Test void nobodyIsInTwoCalls() throws Exception {
        UUID ride = ride("confirmed");
        var call = place(aminata, ride);
        refused(CallException.Code.CALL_BUSY, () -> place(paul, ride));
        refused(CallException.Code.CALL_BUSY, () -> place(aminata, ride));
        calls.end(aminata.token, aminata.client, call.callId());
        clock.advance(Duration.ofMinutes(2));
        try (var pool = Executors.newFixedThreadPool(6)) {
            var start = new CountDownLatch(1);
            List<Future<Boolean>> all = new ArrayList<>();
            for (int i = 0; i < 6; i++) {
                Login one = i % 2 == 0 ? aminata : paul;
                all.add(pool.submit(() -> {
                    start.await();
                    try { place(one, ride); return true; } catch (CallException refused) { return false; }
                }));
            }
            start.countDown();
            int rang = 0;
            for (var one : all) if (one.get(30, TimeUnit.SECONDS)) rang++;
            assertEquals(1, rang);
        }
        assertEquals(2, rows());
    }

    /** Whatever happens to the phones, the ringing stops and nobody stays « busy ». */
    @Test void everyCallEndsByItself() {
        UUID ride = ride("confirmed");
        var missed = place(aminata, ride);
        for (int i = 0; i < 4; i++) { clock.advance(Duration.ofSeconds(11)); look(aminata, missed); }
        assertEquals("ringing", look(aminata, missed).state());
        clock.advance(Duration.ofSeconds(1));
        calls.settle();
        assertEquals("missed", look(aminata, missed).reason());
        assertEquals("missed:" + paul.account, told.getLast());
        clock.advance(Duration.ofMinutes(2));

        place(aminata, ride);
        clock.advance(RideCallService.SILENT_FOR.plusSeconds(1));
        calls.settle();
        assertNull(calls.now(paul.token, paul.client).call(), "the caller's phone is gone: the other stops ringing");
        clock.advance(Duration.ofMinutes(2));

        var unjoined = place(aminata, ride);
        calls.answer(paul.token, paul.client, unjoined.callId());
        for (int i = 0; i < 3; i++) { clock.advance(Duration.ofSeconds(10)); try { look(aminata, unjoined); look(paul, unjoined); } catch (CallException over) { fail(over); } }
        calls.settle();
        assertEquals("lost", look(aminata, unjoined).reason(), "the two phones never found each other");

        var long_ = talk(ride);
        for (int i = 0; i < 30; i++) { clock.advance(Duration.ofSeconds(10)); look(aminata, long_); look(paul, long_); }
        calls.settle();
        assertEquals("time_over", look(paul, long_).reason());
        assertEquals(300, calls.past(aminata.token, aminata.client, ride).getLast().seconds());
        clock.advance(Duration.ofSeconds(61));
        calls.settle();
        refused(CallException.Code.NOT_FOUND, () -> look(aminata, long_));
    }

    /** Two phones of the same driver ring; the first that answers takes the call, the other learns nothing more. */
    @Test void oneOfTheTwoPhonesTakesTheCall() {
        UUID ride = ride("confirmed");
        clock.advance(Duration.ofMinutes(5));
        Login second = login(2);
        assertEquals(paul.account, second.account);
        var call = place(aminata, ride);
        calls.describe(aminata.token, aminata.client, call.callId(), voice("offre"));
        assertNotNull(calls.now(second.token, second.client).call());
        assertNotNull(calls.now(paul.token, paul.client).call());
        calls.answer(second.token, second.client, call.callId());
        assertNull(calls.now(paul.token, paul.client).call());
        refused(CallException.Code.NOT_FOUND, () -> calls.answer(paul.token, paul.client, call.callId()));
        refused(CallException.Code.NOT_FOUND, () -> calls.end(paul.token, paul.client, call.callId()));
        refused(CallException.Code.NOT_FOUND, () -> calls.describe(paul.token, paul.client, call.callId(), voice("autre")));
        assertEquals("talking", calls.describe(second.token, second.client, call.callId(), voice("reponse")).state());
    }

    @Test void whatThePhonesSayComesInItsOrderAndOnce() {
        UUID ride = ride("confirmed");
        var call = place(aminata, ride);
        refused(CallException.Code.CALL_CLOSED, () -> calls.describe(paul.token, paul.client, call.callId(), voice("avant de répondre".replace(" ", "").replace("é", "e"))));
        refused(CallException.Code.INVALID_REQUEST, () -> calls.describe(aminata.token, aminata.client, call.callId(), "v=0\r\n"));
        calls.describe(aminata.token, aminata.client, call.callId(), voice("offre"));
        calls.describe(aminata.token, aminata.client, call.callId(), voice("offre"));
        refused(CallException.Code.CALL_CLOSED, () -> calls.describe(aminata.token, aminata.client, call.callId(), voice("autre")));
        refused(CallException.Code.CALL_CLOSED, () -> calls.answer(aminata.token, aminata.client, call.callId()));
        calls.answer(paul.token, paul.client, call.callId());
        calls.answer(paul.token, paul.client, call.callId());
        calls.end(paul.token, paul.client, call.callId());
        refused(CallException.Code.CALL_CLOSED, () -> calls.answer(paul.token, paul.client, call.callId()));
        refused(CallException.Code.CALL_CLOSED, () -> calls.describe(paul.token, paul.client, call.callId(), voice("tard")));
        assertEquals("hung_up", calls.end(aminata.token, aminata.client, call.callId()).reason(), "asked twice, the same end");
    }

    @Test void withoutARelayNobodyCallsAndTheAppsAreTold() {
        UUID ride = ride("confirmed");
        var off = service(null);
        refused(CallException.Code.CALLS_OFF, () -> off.place(aminata.token, aminata.client, ride, UUID.randomUUID()));
        assertEquals(new RideCallService.CallNow(false, null), off.now(aminata.token, aminata.client));
        assertEquals(List.of(), off.past(aminata.token, aminata.client, ride));
        assertTrue(calls.now(aminata.token, aminata.client).ready());
    }

    /** A notification that fails changes nothing; a call the database refused leaves nobody busy. */
    @Test void aFailureLeavesNobodyBusy() {
        UUID ride = ride("confirmed");
        calls.useAlerts(new RideCallService.CallAlerts() {
            @Override public void calls(UUID to, boolean toDriver) { throw new IllegalStateException("panne"); }
            @Override public void missed(UUID to, boolean toDriver) { throw new IllegalStateException("panne"); }
        });
        calls.end(aminata.token, aminata.client, place(aminata, ride).callId());
        assertEquals("cancelled", calls.past(aminata.token, aminata.client, ride).getFirst().outcome());
        clock.advance(Duration.ofMinutes(2));
        jdbc.execute("ALTER TABLE ride_call ADD CONSTRAINT ck_ride_call_essai CHECK (created_at < '2026-10-29 10:01:00')");
        try { assertThrows(RuntimeException.class, () -> place(aminata, ride)); }
        finally { jdbc.execute("ALTER TABLE ride_call DROP CHECK ck_ride_call_essai"); }
        assertEquals("ringing", place(aminata, ride).state());
    }

    /** What is kept says who, when and how long: no name, no address, nothing the phones said. */
    @Test void onlyTheHourAndTheEndAreKeptForNinetyDays() {
        UUID ride = ride("confirmed");
        var call = talk(ride);
        calls.end(paul.token, paul.client, call.callId());
        assertEquals(List.of("gate_hash", "id", "reservation_id", "caller_role", "request_mac", "created_at", "answered_at", "ended_at", "outcome", "erase_after"),
                jdbc.queryForList("SELECT column_name FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='ride_call' ORDER BY ordinal_position", String.class));
        assertFalse((call + "" + calls).contains("203.0.113.7"));
        clock.advance(Duration.ofMinutes(2));
        jdbc.update("INSERT INTO ride_call (gate_hash,id,reservation_id,caller_role,request_mac,created_at,erase_after) VALUES (?,?,?,'client',?,?,?)", gate,
                UUID.randomUUID().toString(), ride.toString(), "c".repeat(64), sql(clock.instant()), sql(clock.instant().plus(RideCallService.KEPT)));
        calls.sweep(clock.instant().plus(Duration.ofMinutes(16)), 500);
        assertEquals("lost", calls.past(paul.token, paul.client, ride).getLast().outcome(), "cut by a restart of the server");
        calls.sweep(call.until().plus(RideCallService.KEPT).minusSeconds(3600), 500);
        assertEquals(2, rows());
        calls.sweep(clock.instant().plus(RideCallService.KEPT), 500);
        assertEquals(0, rows());
    }

    // ---- Helpers ----

    private RideCallService.CallView place(Login who, UUID ride) { return calls.place(who.token, who.client, ride, UUID.randomUUID()); }
    private RideCallService.CallView look(Login who, RideCallService.CallView call) { return calls.look(who.token, who.client, call.callId()); }
    private static RideCallService.CallView view(UUID id) { return new RideCallService.CallView(id, null, false, null, null, null, null, null, null, null); }
    private RideCallService.CallView talk(UUID ride) {
        var call = place(aminata, ride);
        calls.describe(aminata.token, aminata.client, call.callId(), voice("offre"));
        calls.answer(paul.token, paul.client, call.callId());
        return calls.describe(paul.token, paul.client, call.callId(), voice("reponse"));
    }
    private static String voice(String who) { return CallRelayTest.voice("a=msid:- " + who + "\r\n"); }
    private int rows() { return jdbc.queryForObject("SELECT COUNT(*) FROM ride_call WHERE gate_hash=?", Integer.class, gate); }
    private static void refused(CallException.Code code, org.junit.jupiter.api.function.Executable call) {
        assertEquals(code, assertThrows(CallException.class, call).code());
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
        jdbc.update("DELETE FROM incident WHERE gate_hash=? AND ride_reservation_id=?", gate, ride.toString());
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
