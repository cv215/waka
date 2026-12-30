package com.waka.notifications;

import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.function.BiFunction;
import java.util.stream.Collectors;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K90 (founder, 24 December 2026: « met aussi une relance à ceux qui commence sans finir leur dossier de revenir le
 * finaliser tout les jours dès lors ou ils ont commencé le dossier ou qu'ils ont une relance de finalisation suite au
 * traitement de leur candidature »; then « Tous les jours sans fin » and « Les deux chaque jour »).
 * <ul>
 *   <li>Who: an active account whose driver file is begun and not sent, or sent back to correct. Sending the file, giving
 *   it up, a refusal, a suspension or a closing stops it at once.</li>
 *   <li>When: every evening from 18:00 to 21:00 in Douala, from the day after the file was begun or sent back, no end.</li>
 *   <li>How: a silent notification on the phones signed up, and an e-mail to a verified address, once a day each. The
 *   e-mail carries the one-click unsubscribe link and follows the account's own e-mail switch.</li>
 *   <li>The e-mails count in the service-wide budget and stop at {@value #EMAILS_PER_DAY} a day, few at a time, so that
 *   they never take the place of the sign-in codes; those who waited the longest go first.</li>
 * </ul>
 * The day is written down before anything leaves: neither a restart nor a second server sends it twice. The texts name
 * the pieces to send first, those the team chose ({@code KeyFilePieces}) and this person still has to send; never why
 * one was refused: anybody can read a locked phone.
 */
public final class DriverFileReminders {
    static final int START_HOUR = 18, END_HOUR = 21, EMAILS_PER_DAY = 100, EMAILS_PER_ROUND = 10, STOP_AFTER_FAILURES = 3;
    static final Duration ROUND_BUDGET = Duration.ofMinutes(2);
    private static final String KIND = "driver_file";
    /** The file still waits for the person, since before today. {@code a}: the file, {@code i}: the account. Takes the day's start twice. */
    private static final String WAITING = "i.status='ACTIVE' AND a.open_marker=1 AND ((a.state='draft' AND a.created_at<?) OR (a.state='correction_requested' "
            + "AND NOT EXISTS (SELECT 1 FROM admission_decision d WHERE d.gate_hash=a.gate_hash AND d.application_id=a.id AND d.decided_at>=?)))";
    private static final String WANTS_EMAIL = "i.email_verified_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM notification_preference p "
            + "WHERE p.gate_hash=a.gate_hash AND p.account_id=a.account_id AND p.email_reminders=0)";
    private static final String HAS_PHONE = "EXISTS (SELECT 1 FROM push_device v WHERE v.gate_hash=a.gate_hash AND v.account_id=a.account_id)";

    static final int PIECES_ON_PHONE = 3;
    /** The names the application itself shows, short enough for a phone. */
    static final Map<String, String> FRENCH = Map.of("IDENTITY", "pièce d’identité", "DRIVING_LICENCE", "permis de conduire",
            "REGISTRATION_CERTIFICATE", "carte grise", "INSURANCE", "attestation d’assurance", "TECHNICAL_INSPECTION", "visite technique",
            "USE_AUTHORIZATION", "autorisation du propriétaire", "TRANSPORT_LICENCE", "licence de transport", "PUBLIC_TRANSPORT_CARD", "carte bleue du taxi",
            "IDENTITY_VIDEO", "vidéo d’identité", "VEHICLE_PHOTOS", "photos de la voiture");
    static final Map<String, String> ENGLISH = Map.of("IDENTITY", "ID card or passport", "DRIVING_LICENCE", "driving licence",
            "REGISTRATION_CERTIFICATE", "vehicle registration certificate", "INSURANCE", "insurance certificate", "TECHNICAL_INSPECTION", "vehicle inspection",
            "USE_AUTHORIZATION", "owner’s authorisation", "TRANSPORT_LICENCE", "transport licence", "PUBLIC_TRANSPORT_CARD", "taxi blue card",
            "IDENTITY_VIDEO", "identity video", "VEHICLE_PHOTOS", "photos of the car");

    /** {@code stopped}: cut short (failures, time, or no room left for e-mails); the next round goes on. */
    public record Round(int pushed, int emailed, int failed, boolean stopped) { }
    /** @param correction sent back by an examiner; @param serving already a driver, changing category */
    record Person(String id, boolean correction, boolean serving, boolean english) { }
    record Text(String title, String push, String subject, String email) { }

    private final JdbcTemplate jdbc;
    private final NotificationService notifications;
    private final EmailAccounts emails;
    private final String gate, site;
    private final BiFunction<UUID, Instant, List<String>> keyPieces;

    /** @param site the public address, for example https://ouimoon.com; @param keyPieces the important pieces a person has still to send, in order */
    public DriverFileReminders(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications, EmailAccounts emails, String site,
            BiFunction<UUID, Instant, List<String>> keyPieces) {
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILE_REMINDER_MISMATCH");
        this.gate = sessions.identityGateHash();
        this.notifications = Objects.requireNonNull(notifications);
        this.emails = Objects.requireNonNull(emails);
        this.site = Objects.requireNonNull(site);
        this.keyPieces = Objects.requireNonNull(keyPieces);
    }

    /** One round (every ten minutes). Never call it inside a transaction: it waits for the push and e-mail services. */
    public synchronized Round run(Instant now) {
        var local = now.atZone(NotificationService.DOUALA);
        if (local.getHour() < START_HOUR || local.getHour() >= END_HOUR) return new Round(0, 0, 0, false);
        LocalDate today = local.toLocalDate();
        LocalDateTime dayStart = LocalDateTime.ofInstant(today.atStartOfDay(NotificationService.DOUALA).toInstant(), ZoneOffset.UTC);
        long until = System.nanoTime() + ROUND_BUDGET.toNanos();
        int pushed = 0, emailed = 0, failed = 0;
        boolean stopped = false;

        if (notifications.pushConfigured()) {
            // Kept by the push service until 21:00 at most: never shown in the night.
            int ttl = (int) Math.max(60, Duration.between(now, today.atTime(LocalTime.of(END_HOUR, 0)).atZone(NotificationService.DOUALA)).getSeconds());
            int inRow = 0;
            for (Person person : people("pushed_on", HAS_PHONE, today, dayStart, 2000)) {
                if (inRow >= STOP_AFTER_FAILURES || System.nanoTime() > until) { stopped = true; break; }
                if (!claim("pushed_on", HAS_PHONE, person, today, dayStart)) continue;
                NotificationService.Delivery delivery;
                try {
                    Text text = text(person, now);
                    delivery = notifications.deliver(UUID.fromString(person.id), new PushSender.Message(text.title, text.push, KIND, Map.of(),
                            PushSender.SILENT_CHANNEL, ttl, false), now);
                } catch (RuntimeException oneFailed) { delivery = NotificationService.Delivery.FAILED; }
                switch (delivery) {
                    case SENT -> { pushed++; inRow = 0; }
                    case FAILED -> { failed++; inRow++; }
                    case NONE -> { }
                }
            }
        }

        if (emails.sending()) {
            until = System.nanoTime() + ROUND_BUDGET.toNanos(); // slow phones never cost the e-mails their turn
            Integer gone = jdbc.queryForObject("SELECT COUNT(*) FROM driver_file_reminder WHERE gate_hash=? AND emailed_on=?", Integer.class, gate, today);
            int room = Math.min(EMAILS_PER_ROUND, EMAILS_PER_DAY - (gone == null ? 0 : gone)), inRow = 0;
            for (Person person : room < 1 ? List.<Person>of() : people("emailed_on", WANTS_EMAIL, today, dayStart, room)) {
                if (inRow >= STOP_AFTER_FAILURES || System.nanoTime() > until) { stopped = true; break; }
                // No room for ordinary e-mails: nobody is written down, they keep their turn.
                if (!emails.reminderRoom()) { stopped = true; break; }
                if (!claim("emailed_on", WANTS_EMAIL, person, today, dayStart)) continue;
                boolean sent;
                try {
                    Text text = text(person, now);
                    sent = notifications.fileReminderEmail(person.id, text.subject, text.email, person.english, now);
                } catch (RuntimeException oneFailed) { sent = false; }
                if (sent) { emailed++; inRow = 0; } else { failed++; inRow++; }
            }
        }
        return new Round(pushed, emailed, failed, stopped);
    }

    private List<Person> people(String day, String reachable, LocalDate today, LocalDateTime dayStart, int limit) {
        return jdbc.query("SELECT a.account_id,a.state,COALESCE(n.language,'fr'),EXISTS (SELECT 1 FROM driver_application s WHERE s.gate_hash=a.gate_hash "
                + "AND s.account_id=a.account_id AND s.serving_marker=1) FROM driver_application a JOIN identity_account i ON i.gate_hash=a.gate_hash AND i.id=a.account_id "
                + "LEFT JOIN driver_file_reminder r ON r.gate_hash=a.gate_hash AND r.account_id=a.account_id "
                + "LEFT JOIN notification_preference n ON n.gate_hash=a.gate_hash AND n.account_id=a.account_id "
                + "WHERE a.gate_hash=? AND " + WAITING + " AND " + reachable + " AND (r." + day + " IS NULL OR r." + day + "<?) ORDER BY r." + day + ",a.created_at,a.id LIMIT " + limit,
                (rs, n) -> new Person(rs.getString(1), "correction_requested".equals(rs.getString(2)), rs.getBoolean(4), "en".equals(rs.getString(3))),
                gate, dayStart, dayStart, today);
    }

    /** The person's reminder of the day, taken by this server alone, and only if the file still waits at this moment. */
    private boolean claim(String day, String reachable, Person person, LocalDate today, LocalDateTime dayStart) {
        jdbc.update("INSERT IGNORE INTO driver_file_reminder (gate_hash,account_id) VALUES (?,?)", gate, person.id);
        return jdbc.update("UPDATE driver_file_reminder r JOIN driver_application a ON a.gate_hash=r.gate_hash AND a.account_id=r.account_id "
                + "JOIN identity_account i ON i.gate_hash=a.gate_hash AND i.id=a.account_id SET r." + day + "=? WHERE r.gate_hash=? AND r.account_id=? "
                + "AND a.state=? AND " + WAITING + " AND " + reachable + " AND (r." + day + " IS NULL OR r." + day + "<?)",
                today, gate, person.id, person.correction ? "correction_requested" : "draft", dayStart, dayStart, today) == 1;
    }

    /** The pieces in the order chosen in the administration; without any (none missing, or unreadable), the reminder leaves all the same. */
    private Text text(Person person, Instant now) {
        List<String> pieces;
        try { pieces = keyPieces.apply(UUID.fromString(person.id), now); }
        catch (RuntimeException unreadable) { pieces = List.of(); }
        return text(person, pieces);
    }

    Text text(Person person, List<String> pieces) {
        List<String> names = pieces.stream().map(person.english ? ENGLISH::get : FRENCH::get).filter(Objects::nonNull).toList();
        String first = String.join(", ", names.subList(0, Math.min(PIECES_ON_PHONE, names.size())));
        String lines = names.stream().map(name -> "- " + name + "\n").collect(Collectors.joining());
        if (person.english) {
            String where = person.serving ? "My driver profile" : "Become a driver";
            String key = names.isEmpty() ? "" : "To send first:\n" + lines + "\n";
            return person.correction
                    ? new Text("Your driver file needs a correction", names.isEmpty() ? "Open Ouimoon, Account, “" + where + "”, fix it and send it back."
                            : "To send first: " + first + ". Open Ouimoon, Account, “" + where + "”.",
                            "Your Ouimoon driver file needs a correction", "Hello,\n\nWe looked at your driver file: something needs to be corrected before we can go on.\n\n" + key
                            + "Open " + site + ", go to Account, then “" + where + "”: you will see what to fix. Then send your file again.")
                    : new Text("Finish your driver file", names.isEmpty() ? "It is not sent yet. Open Ouimoon, Account, “" + where + "”, to finish and send it."
                            : "To send first: " + first + ". Open Ouimoon, Account, “" + where + "”.",
                            "Finish your Ouimoon driver file", "Hello,\n\nYou started your driver file on Ouimoon, but it is not sent yet. We can only look at it once you send it.\n\n" + key
                            + "Open " + site + ", go to Account, then “" + where + "”: finish your file and send it.");
        }
        String where = person.serving ? "Mon profil chauffeur" : "Devenir chauffeur";
        String key = names.isEmpty() ? "" : "À envoyer en premier :\n" + lines + "\n";
        return person.correction
                ? new Text("Ton dossier chauffeur est à corriger", names.isEmpty() ? "Ouvre Ouimoon, Compte, « " + where + " », corrige-le et renvoie-le."
                        : "À envoyer en premier : " + first + ". Ouvre Ouimoon, Compte, « " + where + " ».",
                        "Ton dossier chauffeur Ouimoon est à corriger", "Bonjour,\n\nNous avons regardé ton dossier chauffeur : il y a quelque chose à corriger avant de continuer.\n\n" + key
                        + "Ouvre " + site + ", va dans Compte, puis « " + where + " » : tu verras quoi reprendre. Ensuite, renvoie ton dossier.")
                : new Text("Termine ton dossier chauffeur", names.isEmpty() ? "Il n’est pas encore envoyé. Ouvre Ouimoon, Compte, « " + where + " », pour le finir et l’envoyer."
                        : "À envoyer en premier : " + first + ". Ouvre Ouimoon, Compte, « " + where + " ».",
                        "Termine ton dossier chauffeur Ouimoon", "Bonjour,\n\nTu as commencé ton dossier chauffeur sur Ouimoon, mais il n’est pas encore envoyé. Nous pourrons le regarder seulement quand tu l’auras envoyé.\n\n" + key
                        + "Ouvre " + site + ", va dans Compte, puis « " + where + " » : finis ton dossier et envoie-le.");
    }

    @Override public String toString() { return "DriverFileReminders[REDACTED]"; }
}
