package com.waka.notifications;

import com.waka.identity.admission.CarPapers.Paper;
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
import java.time.LocalDate;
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
 * K99 on real MySQL (founder, 26 December 2026: « Prévenir sans bloquer »): the reminder of a car paper that is about to
 * expire or expired. Random keys give each run its own namespace; pushes and e-mails are captured in memory, never sent.
 * Which papers count ({@code CarPapers}) is proven in DriverPiecesMySqlVerificationTest.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class CarPaperRemindersMySqlVerificationTest {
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
    /** The papers of the car each person works with, by document; read back from the base like {@code CarPapers} does. */
    private final java.util.Set<UUID> otherCar = new java.util.HashSet<>();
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
            for (String table : List.of("car_paper_reminder", "driver_document", "driver_application", "activity_notification_optout", "activity_optout_day", "activity_notification_sent", "push_device", "notification_preference",
                    "identity_email_code", "identity_password_failure",
                    "identity_session_recovery", "identity_session", "identity_account", "identity_session_gate")) {
                jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
            }
        }
        if (macKey != null) Arrays.fill(macKey, (byte) 0);
    }

    @Test void aPaperIsRemindedFifteenDaysBeforeThenTheDayAfterItsEndThenEveryWeekUntilANewOneIsSent() {
        LocalDate end = LocalDate.of(2027, 1, 31);
        assertNull(CarPaperReminders.dueSince(end, end.minusDays(16)));
        for (int before = 15; before >= 0; before--) assertEquals(end.minusDays(15), CarPaperReminders.dueSince(end, end.minusDays(before)));
        for (int after = 1; after <= 7; after++) assertEquals(end.plusDays(1), CarPaperReminders.dueSince(end, end.plusDays(after)));
        assertEquals(end.plusDays(8), CarPaperReminders.dueSince(end, end.plusDays(8)));
        assertEquals(end.plusDays(15), CarPaperReminders.dueSince(end, end.plusDays(20)));

        char[] paul = open(PAUL);
        verified(PAUL);
        var service = service();
        service.registerDevice(paul, client, PHONE_A, "android");
        var reminders = reminders(service);
        file(PAUL, "approved", clock.instant());
        UUID insurance = paper(PAUL, "INSURANCE", today().plusDays(17));
        clock.at(18);
        assertEquals(NOTHING, reminders.run(clock.instant()), "seventeen days before");
        List<Integer> told = new ArrayList<>();
        for (int day = 1; day <= 40; day++) {
            clock.advance(86_400);
            for (int hour : new int[] { 9, 17, 21, 23 }) {
                clock.at(hour);
                assertEquals(NOTHING, reminders.run(clock.instant()), "never outside 18:00 to 21:00 in Douala: " + hour);
            }
            clock.at(18);
            var round = reminders.run(clock.instant());
            if (round.equals(new CarPaperReminders.Round(1, 1, 0, false))) told.add(day); else assertEquals(NOTHING, round);
            assertEquals(NOTHING, reminders(service()).run(clock.instant()), "nor after a restart, nor from a second server");
        }
        assertEquals(List.of(2, 18, 25, 32, 39), told, "fifteen days before the end, the day after it, then every week");
        assertEquals("driver_file", pushes.getLast().kind());
        assertFalse(PushSender.RINGING.contains(pushes.getLast().kind()), "it never rings");
        assertTrue(pushes.getLast().ttlSeconds() <= 3 * 3600, "never shown in the night");
        assertTrue(mails.getLast().text().endsWith(service.unsubscribeLink(account(PAUL).toString())));

        jdbc.update("UPDATE driver_document SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND id=?", utc(clock.instant()), gate, insurance.toString());
        clock.advance(7 * 86_400);
        assertEquals(NOTHING, reminders.run(clock.instant()), "the new one is sent: nothing more");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM car_paper_reminder WHERE gate_hash=?", Integer.class, gate));
    }

    @Test void oneMessageNamesEveryPaperDueAndNeverSaysThatHeMayGoOnDriving() {
        char[] paul = open(PAUL);
        verified(PAUL);
        var service = service();
        service.registerDevice(paul, client, PHONE_A, "android");
        var reminders = reminders(service);
        file(PAUL, "approved", clock.instant());
        clock.at(18);
        LocalDate late = today().minusDays(1), later = today().plusDays(10);
        paper(PAUL, "TECHNICAL_INSPECTION", later);
        assertEquals(new CarPaperReminders.Round(1, 1, 0, false), reminders.run(clock.instant()));
        String day = String.format("%02d/%02d/%d", later.getDayOfMonth(), later.getMonthValue(), later.getYear());
        assertEquals("Un papier de ta voiture expire bientôt", pushes.getLast().title());
        assertEquals("À renouveler : visite technique (" + day + "). Tu pourras envoyer le nouveau le lendemain de cette date.", pushes.getLast().body());
        assertEquals("Ouimoon : un papier de ta voiture expire bientôt", mails.getLast().subject());

        paper(PAUL, "INSURANCE", late);
        assertEquals(new CarPaperReminders.Round(1, 1, 0, false), reminders.run(clock.instant()));
        assertEquals("Un papier de ta voiture a expiré", pushes.getLast().title());
        assertEquals("À renouveler : attestation d’assurance. Envoie le nouveau dans Ouimoon, Compte, « Mon profil chauffeur ».", pushes.getLast().body());
        assertFalse(mails.getLast().text().contains("visite technique"), "already said today");

        service.changeLanguage(paul, client, "en");
        clock.advance(11 * 86_400);
        assertEquals(new CarPaperReminders.Round(1, 1, 0, false), reminders.run(clock.instant()), "both together");
        assertEquals("Papers of your car have expired", pushes.getLast().title());
        assertTrue(mails.getLast().text().contains("- insurance certificate (valid until ") && mails.getLast().text().contains("- vehicle inspection (valid until "),
                mails.getLast().text());

        // Every paper of a car has its name in both languages, and no message is too long for a phone.
        var vehicle = com.waka.identity.admission.DocumentCatalog.CURRENT.stream()
                .filter(r -> r.scope() == com.waka.identity.admission.DocumentCatalog.Scope.VEHICLE).map(r -> r.code()).toList();
        assertTrue(DriverFileReminders.FRENCH.keySet().containsAll(vehicle), vehicle.toString());
        for (boolean english : new boolean[] { false, true }) for (int days : new int[] { -1, 5 }) {
            var text = reminders.text(english, vehicle.stream().map(code -> new Paper(UUID.randomUUID(), code, today().plusDays(days))).toList(), today());
            assertTrue(text.push().length() <= 240 && text.title().length() <= 80, text.push());
            for (String word : List.of("continuer", "bloqu", "keep driving", "blocked")) assertFalse(text.email().contains(word), word);
        }
    }

    @Test void nobodyElseIsRemindedAndThePaperOfAnotherCarIsForgotten() {
        var reminders = reminders(service());
        String joel = "joel.mbarga@gmail.com", rose = "rose.ngo@gmail.com", luc = "luc.fotso@gmail.com";
        for (String person : List.of(PAUL, AMINA, joel, rose, luc)) { open(person); verified(person); }
        file(PAUL, "approved", clock.instant());
        file(AMINA, "submitted", clock.instant());
        file(joel, "withdrawn", clock.instant());
        file(rose, "approved", clock.instant());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, account(rose).toString());
        file(luc, "approved", clock.instant());
        var papers = new java.util.HashMap<String, UUID>();
        for (String person : List.of(PAUL, AMINA, joel, rose, luc)) papers.put(person, paper(person, "INSURANCE", today().minusDays(2)));
        jdbc.update("UPDATE driver_document SET review_state='received',reviewed_at=NULL WHERE gate_hash=? AND id=?", gate, papers.get(luc).toString());
        clock.at(18);
        assertEquals(new CarPaperReminders.Round(0, 1, 0, false), reminders.run(clock.instant()), "not approved, withdrawn, suspended, not accepted yet: nobody but Paul");
        assertEquals(PAUL, mails.getLast().to());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM car_paper_reminder WHERE gate_hash=?", Integer.class, gate), "what the team is told about");
        otherCar.add(papers.get(PAUL));
        clock.advance(8 * 86_400);
        assertEquals(NOTHING, reminders.run(clock.instant()), "he declared another car");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM car_paper_reminder WHERE gate_hash=?", Integer.class, gate));
    }

    @Test void aRefusedPaperRenewsNothingAndTheReminderGoesOn() {
        var reminders = reminders(service());
        open(PAUL);
        verified(PAUL);
        file(PAUL, "approved", clock.instant());
        UUID old = paper(PAUL, "INSURANCE", today().minusDays(3));
        clock.at(18);
        assertEquals(1, reminders.run(clock.instant()).emailed());
        clock.advance(8 * 86_400);
        jdbc.update("UPDATE driver_document SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND id=?", utc(clock.instant()), gate, old.toString());
        UUID next = paper(PAUL, "INSURANCE", null);
        jdbc.update("UPDATE driver_document SET review_state='received',reviewed_at=NULL WHERE gate_hash=? AND id=?", gate, next.toString());
        assertEquals(NOTHING, reminders.run(clock.instant()), "being examined");
        jdbc.update("UPDATE driver_document SET review_state='to_correct',reviewed_at=? WHERE gate_hash=? AND id=?", utc(clock.instant()), gate, next.toString());
        assertEquals(1, reminders.run(clock.instant()).emailed(), "refused: the old one is still what he drives with");
        assertEquals(NOTHING, reminders.run(clock.instant()));
        jdbc.update("UPDATE driver_document SET review_state='accepted' WHERE gate_hash=? AND id=?", gate, next.toString());
        clock.advance(8 * 86_400);
        assertEquals(NOTHING, reminders.run(clock.instant()), "accepted, with no end date");
    }

    @Test void theEMailsFollowTheSwitchLeaveRoomForTheCodesAndSurviveAnOutage() {
        for (int i = 0; i < 12; i++) {
            open("chauffeur" + i + "@gmail.com");
            verified("chauffeur" + i + "@gmail.com");
            file("chauffeur" + i + "@gmail.com", "approved", clock.instant());
            paper("chauffeur" + i + "@gmail.com", "INSURANCE", today().minusDays(1));
        }
        var service = service();
        var reminders = reminders(service);
        clock.at(18);
        mailDown = true;
        assertEquals(new CarPaperReminders.Round(0, 0, 3, true), reminders.run(clock.instant()), "three failures in a row, then it waits");
        mailDown = false;
        clock.advance(600);
        assertEquals(9, reminders.run(clock.instant()).emailed(), "the others are reached once it is back");
        clock.advance(8 * 86_400);
        clock.at(18);
        while (budget.acquire(null, com.waka.identity.session.EmailBudget.Use.ORDINARY) == 0) { }
        assertEquals(new CarPaperReminders.Round(0, 0, 0, true), reminders.run(clock.instant()), "no room: nobody loses their turn");
        clock.advance(3_601);
        assertEquals(CarPaperReminders.EMAILS_PER_ROUND, reminders.run(clock.instant()).emailed(), "few at a time");
        clock.advance(600);
        assertEquals(2, reminders.run(clock.instant()).emailed());
        String link = mails.getLast().headers().get("List-Unsubscribe");
        service.unsubscribe(link.substring(link.lastIndexOf('/') + 1, link.length() - 1), clock.instant());
        mails.clear();
        clock.advance(8 * 86_400);
        clock.at(18);
        reminders.run(clock.instant());
        clock.advance(600);
        reminders.run(clock.instant());
        assertEquals(11, mails.stream().map(EmailSender.Message::to).distinct().count(), "one click stops them for that person");
    }

    // ---- Helpers ----

    private static final CarPaperReminders.Round NOTHING = new CarPaperReminders.Round(0, 0, 0, false);

    private NotificationService service() {
        PushSender push = new PushSender() {
            @Override public Result send(String token, String title, String body) { throw new AssertionError("a message with its kind only"); }
            @Override public Result deliver(String token, Message message) { pushes.add(message); return Result.SENT; }
        };
        return new NotificationService(sessions, jdbc, vault, macKey, push, emails, NotificationService.Settings.withoutWeeklyPush(false, 0, "https://ouimoon.com"));
    }
    private CarPaperReminders reminders(NotificationService service) {
        return new CarPaperReminders(sessions, jdbc, service, emails, "https://ouimoon.com", (person, at) -> jdbc.query("SELECT d.id,d.document_type,d.valid_until "
                + "FROM driver_document d WHERE d.gate_hash=? AND d.account_id=? AND " + com.waka.identity.admission.CarPapers.TO_RENEW + " ORDER BY d.valid_until",
                (rs, n) -> new Paper(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getObject(3, LocalDate.class)), gate, person.toString())
                .stream().filter(paper -> !otherCar.contains(paper.documentId())).toList());
    }
    private LocalDate today() { return clock.instant().atZone(NotificationService.DOUALA).toLocalDate(); }
    private UUID paper(String email, String code, LocalDate end) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO driver_document (gate_hash,id,account_id,document_type,vehicle_key,current_marker,review_state,valid_until,byte_size,key_id,request_mac,payload_mac,created_at,reviewed_at) "
                + "VALUES (?,?,?,?,?,1,'accepted',?,5000,'local',?,?,?,?)", gate, id.toString(), account(email).toString(), code, "e".repeat(64), end,
                (id.toString() + UUID.randomUUID()).replace("-", ""), "b".repeat(64), utc(clock.instant()), utc(clock.instant()));
        return id;
    }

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
