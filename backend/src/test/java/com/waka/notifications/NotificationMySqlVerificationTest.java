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
import com.waka.notifications.NotificationService.NotificationException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.sql.Timestamp;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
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
 * K45 on real MySQL (opt-in): reminder switches, phones that accepted notifications, the one-click unsubscribe link and
 * the reminder rounds. Random keys give each run its own namespace; pushes and e-mails are captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class NotificationMySqlVerificationTest {
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String PHONE_A = "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001", PHONE_GONE = "fK3lQ0yR_SuZ:APA91bH-telephone-perdu-0002";
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private final List<EmailSender.Message> mails = new ArrayList<>();
    private final List<String> pushes = new ArrayList<>();
    private final java.util.Map<String, UUID> accounts = new java.util.HashMap<>();
    private PersistentSessionService sessions;
    private EmailAccounts emails;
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
            emails = new EmailAccounts(sessions, new ProfileCrypto(emailEnc, emailMac, "email-local", random),
                    new PasswordHasher(1_000, random), message -> mails.add(message), EmailAccounts.Policy.standard(), random);
            vault = new ProfileCrypto(pushEnc, pushMac, "push-local", random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc != null && gate != null) {
            // A phone that stops taking notifications is counted (anonymously) in activity_notification_optout since 13 December 2026.
            for (String table : List.of("activity_notification_optout", "activity_optout_day", "activity_notification_sent", "push_device", "notification_preference",
                    "identity_email_code", "identity_password_failure",
                    "identity_session_recovery", "identity_session", "identity_account", "identity_session_gate")) {
                jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
            }
        }
        if (macKey != null) Arrays.fill(macKey, (byte) 0);
    }

    @Test void switchesPhonesAndTheUnsubscribeLink() {
        var service = service(true, 50);
        char[] paul = open(PAUL), amina = open(AMINA);
        UUID paulId = account(PAUL);
        assertEquals(new NotificationService.Preferences(false, true, false), service.preferences(paul, client),
                "« Activité et bons plans » only after a yes (13 December 2026), e-mails on; address not verified yet");
        assertEquals(new NotificationService.Preferences(false, true, false), service.change(paul, client, false, null));
        assertThrows(NotificationException.class, () -> service.change(paul, client, null, null));

        service.registerDevice(paul, client, PHONE_A, "android");
        service.registerDevice(paul, client, PHONE_A, "android");
        assertEquals(1, devices(paulId), "the same phone twice is one phone");
        byte[] cipher = jdbc.queryForObject("SELECT token_cipher FROM push_device WHERE gate_hash=?", byte[].class, gate);
        assertFalse(new String(cipher, StandardCharsets.ISO_8859_1).contains("APA91"), "the phone's token is kept encrypted");

        service.registerDevice(amina, client, PHONE_A, "android");
        assertEquals(0, devices(paulId), "the phone changed hands: Paul's reminders no longer reach it");
        service.forgetDevice(paul, client, PHONE_A);
        assertEquals(1, devices(account(AMINA)), "nobody removes another account's phone");
        service.forgetDevice(amina, client, PHONE_A);
        assertEquals(0, devices(account(AMINA)));

        for (int i = 0; i < 7; i++) {
            clock.advance(60);
            service.registerDevice(paul, client, "gH4mR1zS_TvA:APA91bH-telephone-" + i + "-0123456789", "android");
        }
        assertEquals(NotificationService.MAX_DEVICES, devices(paulId), "five phones at most");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND last_seen_at<?", Integer.class, gate,
                Timestamp.from(clock.instant().minusSeconds(5 * 60))), "the oldest phones are the ones forgotten");
        for (String[] bad : new String[][] { { "court", "android" }, { PHONE_A, "ios" }, { PHONE_A + "<script>", "web" } }) {
            assertThrows(NotificationException.class, () -> service.registerDevice(paul, client, bad[0], bad[1]));
        }

        service.unsubscribe("A".repeat(43), clock.instant());
        assertTrue(service.preferences(paul, client).emailReminders(), "an unknown link changes nothing");
        service.unsubscribe(service.unsubscribeSecret(paulId.toString()), clock.instant());
        assertFalse(service.preferences(paul, client).emailReminders(), "the e-mail link turns e-mail reminders off");
        assertTrue(service.preferences(amina, client).emailReminders(), "and only for its own account");
        assertThrows(NotificationException.class, () -> service.unsubscribe("A".repeat(42) + "=", clock.instant()));
    }

    @Test void remindersKeepTheirHoursTheirSpacingAndStopAfterThreeUntilTheClientComesBack() {
        var service = service(true, 50);
        char[] paul = open(PAUL), amina = open(AMINA);
        UUID paulId = account(PAUL);
        jdbc.update("UPDATE identity_account SET email_verified_at=? WHERE gate_hash=? AND id=?", Timestamp.from(clock.instant()), gate, paulId.toString());
        service.registerDevice(paul, client, PHONE_A, "android");
        service.registerDevice(amina, client, PHONE_GONE, "android");
        // Notifications only after the person's yes since 13 December 2026 (V74), even for this weekly reminder.
        service.change(paul, client, true, null);
        service.change(amina, client, true, null);

        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "new accounts are left alone");
        clock.advance(8 * 86_400);
        clock.at(20); // 20:00 in Douala
        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "never in the evening");
        clock.at(10);
        var first = service.remind(clock.instant(), 100);
        assertEquals(new NotificationService.Round(1, 1, 1), first, "Paul by phone and e-mail; Amina's phone is gone and her address unverified");
        assertEquals(List.of(PHONE_A), pushes);
        assertEquals(0, devices(account(AMINA)), "a phone the push service no longer knows is forgotten");
        var mail = mails.getLast();
        assertEquals(PAUL, mail.to());
        assertEquals(NotificationService.EMAIL_SUBJECT, mail.subject());
        String link = service.unsubscribeLink(paulId.toString());
        assertTrue(mail.text().endsWith(link));
        assertEquals("<" + link + ">", mail.headers().get("List-Unsubscribe"));
        assertEquals("List-Unsubscribe=One-Click", mail.headers().get("List-Unsubscribe-Post"));

        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "once, not every hour");
        clock.advance(5 * 86_400);
        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "ten days between reminders");

        clock.advance(6 * 86_400);
        assertEquals(1, service.remind(clock.instant(), 100).pushed());
        clock.advance(11 * 86_400);
        assertEquals(1, service.remind(clock.instant(), 100).pushed());
        clock.advance(11 * 86_400);
        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "three in a row, then silence");
        assertEquals(3, pushes.size());

        clock.advance(3600);
        service.preferences(paul, client); // Paul opens the app.
        service.unsubscribe(service.unsubscribeSecret(paulId.toString()), clock.instant());
        clock.advance(11 * 86_400);
        assertEquals(new NotificationService.Round(1, 1, 0), service.remind(clock.instant(), 100), "he came back: reminders again, without e-mail now");
        service.change(paul, client, false, null);
        clock.advance(11 * 86_400);
        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "and nothing when he turns them off");
    }

    @Test void eMailsWaitForTheFoundersSwitchAndKeepTheDailyCeiling() {
        var off = service(false, 50);
        char[] paul = open(PAUL), amina = open(AMINA);
        for (String address : Set.of(PAUL, AMINA)) {
            jdbc.update("UPDATE identity_account SET email_verified_at=? WHERE gate_hash=? AND id=?", Timestamp.from(clock.instant()), gate, account(address).toString());
        }
        off.registerDevice(paul, client, PHONE_A, "android");
        off.change(paul, client, true, null);
        clock.advance(8 * 86_400);
        clock.at(10);
        assertEquals(new NotificationService.Round(1, 1, 0), off.remind(clock.instant(), 100), "switch off: no e-mail at all");
        assertTrue(mails.isEmpty());
        assertNotNull(amina);

        var on = service(true, 1);
        clock.advance(11 * 86_400);
        var round = on.remind(clock.instant(), 100);
        assertEquals(1, round.emailed(), "one e-mail a day at most here");
        assertEquals(1, mails.size());
    }

    @Test void aFailureKeepsTheTenDaysOneBrokenAccountNeverStopsTheOthersAndARoundStopsWhenTheServiceIsDown() {
        String joel = "joel.mbarga@gmail.com";
        String phoneAmina = "hM5nS2aT_UwB:APA91bH-telephone-d-amina-0004", phoneJoel = "gL4mR1zS_TvA:APA91bH-telephone-de-joel-0003";
        char[] paul = open(PAUL), amina = open(AMINA), joelToken = open(joel);
        var down = new java.util.concurrent.atomic.AtomicBoolean(true);
        List<String> attempts = new ArrayList<>();
        PushSender push = (token, title, body) -> {
            attempts.add(token);
            if (token.equals(phoneAmina)) throw new IllegalStateException("BROKEN"); // one account in error
            if (token.equals(PHONE_A) && down.get()) return PushSender.Result.FAILED; // the push service fails for Paul
            pushes.add(token);
            return PushSender.Result.SENT;
        };
        var service = new NotificationService(sessions, jdbc, vault, macKey, push, emails,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com"));
        service.registerDevice(paul, client, PHONE_A, "android");
        service.registerDevice(amina, client, phoneAmina, "android");
        service.registerDevice(joelToken, client, phoneJoel, "android");
        for (char[] person : List.of(paul, amina, joelToken)) service.change(person, client, true, null);
        clock.advance(8 * 86_400);
        clock.at(10);

        assertEquals(new NotificationService.Round(1, 1, 0, 2, false), service.remind(clock.instant(), 100),
                "Joel is reminded although Paul's push failed and Amina's account is in error");
        assertEquals(List.of(phoneJoel), pushes);
        assertEquals(1, devices(account(PAUL)), "a failure never forgets a phone");
        assertEquals(new NotificationService.Round(0, 0, 0), service.remind(clock.instant(), 100), "not every hour");

        down.set(false);
        clock.advance(25 * 3600);
        assertEquals(new NotificationService.Round(1, 1, 0, 1, false), service.remind(clock.instant(), 100),
                "Paul again the next day, not ten days later");
        assertEquals(List.of(phoneJoel, PHONE_A), pushes);

        // The push service is down for everyone: the round stops after the set number of failures in a row.
        PushSender failing = (token, title, body) -> { attempts.add(token); return PushSender.Result.FAILED; };
        var fragile = new NotificationService(sessions, jdbc, vault, macKey, failing, emails,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com", 1, Duration.ofMinutes(15)));
        clock.advance(11 * 86_400);
        attempts.clear();
        var cut = fragile.remind(clock.instant(), 100);
        assertTrue(cut.stopped(), "stopped at the first failure");
        assertEquals(1, attempts.size(), "nobody else is tried while the service is down");

        // A slow service: the round keeps to its time budget (here none: one account, then it stops).
        var slow = new NotificationService(sessions, jdbc, vault, macKey, push, emails,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com", 20, Duration.ZERO));
        attempts.clear();
        var short_ = slow.remind(clock.instant(), 100);
        assertTrue(short_.stopped());
        assertEquals(1, attempts.size(), "one account, then the round ends");
    }

    // ---- Helpers ----

    private NotificationService service(boolean emailOn, int emailsPerDay) {
        PushSender push = (token, title, body) -> {
            if (token.equals(PHONE_GONE)) return PushSender.Result.GONE;
            pushes.add(token);
            return PushSender.Result.SENT;
        };
        return new NotificationService(sessions, jdbc, vault, macKey, push, emails,
                new NotificationService.Settings(emailOn, emailsPerDay, 1000, "https://ouimoon.com"));
    }

    private char[] open(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) {
            accounts.put(email, grant.accountId());
            return grant.token().clone();
        }
    }

    private UUID account(String email) { return accounts.get(email); }

    private int devices(UUID account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id=?", Integer.class, gate, account.toString());
    }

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
        /** The same day, at this hour in Douala (UTC+1). */
        void at(int doualaHour) { time.updateAndGet(value -> value.atZone(ZoneOffset.UTC).withHour(doualaHour - 1).withMinute(0).toInstant()); }
    }
}
