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
 * K90 on real MySQL (opt-in): the daily reminder of a driver file begun or sent back. Random keys give each run its own
 * namespace; pushes and e-mails are captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DriverFileRemindersMySqlVerificationTest {
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String PHONE_A = "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001";
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private final List<EmailSender.Message> mails = new ArrayList<>();
    private final List<PushSender.Message> pushes = new ArrayList<>();
    private final java.util.Map<String, UUID> accounts = new java.util.HashMap<>();
    private PersistentSessionService sessions;
    private EmailAccounts emails;
    private com.waka.identity.session.EmailBudget budget;
    private boolean mailDown;
    /** The important pieces each person has still to send ({@code KeyFilePieces} has its own checks). */
    private java.util.function.Function<UUID, List<String>> keyPieces = person -> List.of();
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
                    new PasswordHasher(1_000, random), message -> {
                if (mailDown) throw new IllegalStateException("DOWN");
                mails.add(message);
            }, EmailAccounts.Policy.standard(), random, budget);
            vault = new ProfileCrypto(pushEnc, pushMac, "push-local", random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, emailEnc, emailMac, pushEnc, pushMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc != null && gate != null) {
            // A phone that stops taking notifications is counted (anonymously) in activity_notification_optout since 13 December 2026.
            for (String table : List.of("driver_file_reminder", "admission_decision", "driver_application", "activity_notification_optout", "activity_optout_day", "activity_notification_sent", "push_device", "notification_preference",
                    "identity_email_code", "identity_password_failure",
                    "identity_session_recovery", "identity_session", "identity_account", "identity_session_gate")) {
                jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
            }
        }
        if (macKey != null) Arrays.fill(macKey, (byte) 0);
    }

    @Test void aFileBegunIsRemindedEveryEveningOnBothWaysFromTheNextDayUntilItIsSent() {
        char[] paul = open(PAUL);
        verified(PAUL);
        var service = service();
        service.registerDevice(paul, client, PHONE_A, "android");
        var reminders = reminders(service);
        clock.at(10);
        UUID file = file(PAUL, "draft", clock.instant());

        clock.at(18);
        assertEquals(NOTHING, reminders.run(clock.instant()), "not the very day it was begun");
        clock.advance(86_400);
        for (int hour : new int[] { 1, 9, 17, 21, 23 }) {
            clock.at(hour);
            assertEquals(NOTHING, reminders.run(clock.instant()), "never outside 18:00 to 21:00 in Douala: " + hour);
        }
        clock.at(18);
        assertEquals(new DriverFileReminders.Round(1, 1, 0, false), reminders.run(clock.instant()),
                "phone and e-mail, although « Activité et bons plans » was never accepted: it is about his own file");
        assertEquals("Termine ton dossier chauffeur", pushes.getFirst().title());
        assertEquals("driver_file", pushes.getFirst().kind());
        assertFalse(PushSender.RINGING.contains(pushes.getFirst().kind()), "it never rings");
        assertTrue(pushes.getFirst().ttlSeconds() <= 3 * 3600, "never shown in the night");
        var mail = mails.getLast();
        assertEquals(PAUL, mail.to());
        assertTrue(mail.text().contains("Devenir chauffeur"));
        assertTrue(mail.text().endsWith(service.unsubscribeLink(account(PAUL).toString())));
        assertEquals("List-Unsubscribe=One-Click", mail.headers().get("List-Unsubscribe-Post"));

        clock.advance(600);
        assertEquals(NOTHING, reminders.run(clock.instant()), "once a day");
        assertEquals(NOTHING, reminders(service()).run(clock.instant()), "nor after a restart, nor from a second server");
        for (int day = 0; day < 45; day++) {
            clock.advance(86_400);
            assertEquals(new DriverFileReminders.Round(1, 1, 0, false), reminders.run(clock.instant()), "every day without end, day " + day);
        }
        clock.advance(86_400);
        jdbc.update("UPDATE driver_application SET state='submitted',submitted_at=? WHERE gate_hash=? AND id=?", utc(clock.instant()), gate, file.toString());
        assertEquals(NOTHING, reminders.run(clock.instant()), "sent: nothing more");
    }

    @Test void aFileSentBackIsRemindedFromTheDayAfterTheDecisionWithItsOwnWords() {
        open(PAUL);
        verified(PAUL);
        var reminders = reminders(service());
        UUID file = file(PAUL, "correction_requested", clock.instant());
        clock.advance(5 * 86_400);
        clock.at(12);
        decision(file, clock.instant());
        clock.at(18);
        assertEquals(NOTHING, reminders.run(clock.instant()), "he was told of the decision today already");
        clock.advance(86_400);
        assertEquals(new DriverFileReminders.Round(0, 1, 0, false), reminders.run(clock.instant()));
        assertEquals("Ton dossier chauffeur Ouimoon est à corriger", mails.getLast().subject());
        clock.advance(86_400);
        assertEquals(1, reminders.run(clock.instant()).emailed());
    }

    @Test void nobodyElseIsEverReminded() {
        var reminders = reminders(service());
        String joel = "joel.mbarga@gmail.com", rose = "rose.ngo@gmail.com", luc = "luc.fotso@gmail.com", eva = "eva.biya@gmail.com";
        for (String person : List.of(PAUL, AMINA, joel, rose, luc, eva)) open(person);
        for (String person : List.of(PAUL, AMINA, joel, rose, luc)) verified(person);
        file(PAUL, "submitted", clock.instant());
        file(AMINA, "refused", clock.instant());
        file(joel, "withdrawn", clock.instant());
        file(rose, "draft", clock.instant());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, account(rose).toString());
        file(eva, "draft", clock.instant()); // her address was never verified: it may be someone else's
        clock.advance(86_400);
        clock.at(18);
        assertEquals(NOTHING, reminders.run(clock.instant()), "sent, refused, given up, suspended, unverified, or no file at all (Luc)");
        assertTrue(mails.isEmpty());
        verified(eva);
        clock.advance(600);
        assertEquals(1, reminders.run(clock.instant()).emailed(), "Eva's address is verified: this evening's reminder leaves");
    }

    @Test void theReminderNamesTheImportantPiecesFirstAndLeavesEvenWithoutThem() {
        char[] paul = open(PAUL);
        verified(PAUL);
        var service = service();
        service.registerDevice(paul, client, PHONE_A, "android");
        var reminders = reminders(service);
        file(PAUL, "draft", clock.instant());
        clock.at(18);
        keyPieces = person -> person.equals(account(PAUL)) ? List.of("DRIVING_LICENCE", "IDENTITY_VIDEO", "IDENTITY", "INSURANCE") : List.of();
        clock.advance(86_400);
        assertEquals(1, reminders.run(clock.instant()).pushed());
        assertEquals("À envoyer en premier : permis de conduire, vidéo d’identité, pièce d’identité. Ouvre Ouimoon, Compte, « Devenir chauffeur ».",
                pushes.getLast().body(), "three at most on the phone");
        assertTrue(mails.getLast().text().contains("À envoyer en premier :\n- permis de conduire\n- vidéo d’identité\n- pièce d’identité\n- attestation d’assurance\n\nOuvre "),
                mails.getLast().text());
        service.changeLanguage(paul, client, "en");
        clock.advance(86_400);
        reminders.run(clock.instant());
        assertEquals("To send first: driving licence, identity video, ID card or passport. Open Ouimoon, Account, “Become a driver”.", pushes.getLast().body());
        assertTrue(mails.getLast().text().contains("To send first:\n- driving licence\n"));
        keyPieces = person -> { throw new IllegalStateException("UNREADABLE"); };
        clock.advance(86_400);
        assertEquals(new DriverFileReminders.Round(1, 1, 0, false), reminders.run(clock.instant()), "unreadable: the general words leave");
        assertEquals("It is not sent yet. Open Ouimoon, Account, “Become a driver”, to finish and send it.", pushes.getLast().body());
        assertFalse(mails.getLast().text().contains("To send first"));

        // Each piece that can be chosen has a name in both languages, and no combination is too long for a phone.
        assertEquals(java.util.Set.copyOf(com.waka.identity.admission.KeyFilePieces.KNOWN), DriverFileReminders.FRENCH.keySet());
        assertEquals(DriverFileReminders.FRENCH.keySet(), DriverFileReminders.ENGLISH.keySet());
        for (boolean english : new boolean[] { false, true }) {
            var longest = (english ? DriverFileReminders.ENGLISH : DriverFileReminders.FRENCH).entrySet().stream()
                    .sorted((x, y) -> y.getValue().length() - x.getValue().length()).map(java.util.Map.Entry::getKey).toList();
            for (boolean correction : new boolean[] { false, true }) {
                var text = reminders.text(new DriverFileReminders.Person(account(PAUL).toString(), correction, true, english), longest);
                assertTrue(text.push().length() <= 240, text.push());
                assertTrue(text.title().length() <= 80);
            }
        }
    }

    @Test void theLinkOfTheEMailStopsTheEMailsAndTheTextsFollowTheLanguage() {
        char[] paul = open(PAUL);
        verified(PAUL);
        var service = service();
        service.registerDevice(paul, client, PHONE_A, "android");
        service.changeLanguage(paul, client, "en");
        var reminders = reminders(service);
        file(PAUL, "draft", clock.instant());
        clock.advance(86_400);
        clock.at(18);
        assertEquals(new DriverFileReminders.Round(1, 1, 0, false), reminders.run(clock.instant()));
        assertEquals("Finish your driver file", pushes.getLast().title());
        assertTrue(mails.getLast().text().contains("Become a driver"));
        String link = mails.getLast().headers().get("List-Unsubscribe");
        service.unsubscribe(link.substring(link.lastIndexOf('/') + 1, link.length() - 1), clock.instant());
        clock.advance(86_400);
        assertEquals(new DriverFileReminders.Round(1, 0, 0, false), reminders.run(clock.instant()), "no more e-mail; the phone goes on");
    }

    @Test void theEMailsStopAtTheirCeilingAndLeaveRoomForTheCodes() {
        for (int i = 0; i < 12; i++) {
            open("chauffeur" + i + "@gmail.com");
            verified("chauffeur" + i + "@gmail.com");
            file("chauffeur" + i + "@gmail.com", "draft", clock.instant());
        }
        var reminders = reminders(service());
        clock.advance(86_400);
        clock.at(18);
        assertEquals(DriverFileReminders.EMAILS_PER_ROUND, reminders.run(clock.instant()).emailed(), "few at a time");
        clock.advance(600);
        assertEquals(2, reminders.run(clock.instant()).emailed(), "then the others");
        assertEquals(12, mails.stream().map(EmailSender.Message::to).distinct().count());

        // The ceiling of the day: 97 already left, three more at most, the longest waiting first.
        clock.advance(86_400);
        jdbc.update("UPDATE driver_file_reminder SET emailed_on=DATE_SUB(emailed_on,INTERVAL 3 DAY) WHERE gate_hash=? AND account_id=?", gate,
                account("chauffeur11@gmail.com").toString());
        fillDay(97);
        mails.clear();
        assertEquals(3, reminders.run(clock.instant()).emailed());
        assertEquals("chauffeur11@gmail.com", mails.getFirst().to());
        clock.advance(600);
        assertEquals(NOTHING, reminders.run(clock.instant()), "the day's ceiling");

        // The service-wide budget is used up by the ordinary e-mails: nothing leaves and nobody loses their turn.
        clock.advance(86_400);
        while (budget.acquire(null, com.waka.identity.session.EmailBudget.Use.ORDINARY) == 0) { }
        assertEquals(new DriverFileReminders.Round(0, 0, 0, true), reminders.run(clock.instant()));
        clock.advance(3_601);
        assertTrue(reminders.run(clock.instant()).emailed() > 0, "an hour later they leave");
    }

    @Test void aServiceThatIsDownStopsTheRoundAndTheOthersAreReachedLater() {
        for (int i = 0; i < 5; i++) {
            open("chauffeur" + i + "@gmail.com");
            verified("chauffeur" + i + "@gmail.com");
            file("chauffeur" + i + "@gmail.com", "draft", clock.instant());
        }
        var reminders = reminders(service());
        clock.advance(86_400);
        clock.at(18);
        mailDown = true;
        assertEquals(new DriverFileReminders.Round(0, 0, 3, true), reminders.run(clock.instant()), "three failures in a row, then it waits");
        mailDown = false;
        clock.advance(600);
        assertEquals(2, reminders.run(clock.instant()).emailed(), "the others are reached once it is back");
    }

    // ---- Helpers ----

    private static final DriverFileReminders.Round NOTHING = new DriverFileReminders.Round(0, 0, 0, false);

    private NotificationService service() {
        PushSender push = new PushSender() {
            @Override public Result send(String token, String title, String body) { throw new AssertionError("a message with its kind only"); }
            @Override public Result deliver(String token, Message message) { pushes.add(message); return Result.SENT; }
        };
        // The founder's switch of the general e-mail reminders stays off: this one does not depend on it.
        return new NotificationService(sessions, jdbc, vault, macKey, push, emails, NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
    }
    private DriverFileReminders reminders(NotificationService service) { return new DriverFileReminders(sessions, jdbc, service, emails, "https://ouimoon.com",
            (person, at) -> keyPieces.apply(person)); }

    private void verified(String email) {
        jdbc.update("UPDATE identity_account SET email_verified_at=? WHERE gate_hash=? AND id=?", utc(clock.instant()), gate, account(email).toString());
    }
    private UUID file(String email, String state, Instant at) {
        UUID id = UUID.randomUUID();
        boolean open = !List.of("refused", "withdrawn").contains(state);
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi',?,?,1,'local',?,?,?,?)", gate, id.toString(), account(email).toString(), state, open ? 1 : null, new byte[64], utc(at), utc(at),
                "draft".equals(state) ? null : utc(at));
        return id;
    }
    private void decision(UUID file, Instant at) {
        String key = (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", "");
        jdbc.update("INSERT INTO admission_decision (gate_hash,id,application_id,examined_version,agent_account_id,admin_function,action,reason_code,key_id,request_mac,payload_mac,decided_at) "
                + "VALUES (?,?,?,1,?,'ADMISSION','request_correction','DOCUMENT_UNREADABLE','local',?,?,?)", gate, UUID.randomUUID().toString(), file.toString(),
                account(PAUL).toString(), key, key, utc(at));
    }
    /** Reminders already sent today to people who have no file waiting any more. */
    private void fillDay(int count) {
        var today = clock.instant().atZone(NotificationService.DOUALA).toLocalDate();
        for (int i = 0; i < count; i++) {
            open("parti" + i + "@gmail.com");
            String id = account("parti" + i + "@gmail.com").toString();
            jdbc.update("INSERT INTO driver_file_reminder (gate_hash,account_id,emailed_on) VALUES (?,?,?)", gate, id, today);
        }
    }
    private static java.time.LocalDateTime utc(Instant at) { return java.time.LocalDateTime.ofInstant(at, ZoneOffset.UTC); }

    private char[] open(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) {
            accounts.put(email, grant.accountId());
            return grant.token().clone();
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
        /** The same day, at this hour in Douala (UTC+1). */
        void at(int doualaHour) { time.updateAndGet(value -> value.atZone(ZoneOffset.UTC).withHour(doualaHour - 1).withMinute(0).toInstant()); }
    }
}
