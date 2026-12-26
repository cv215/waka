package com.waka.notifications;

import com.waka.identity.admission.CarPapers;
import com.waka.identity.admission.CarPapers.Paper;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.function.BiFunction;
import java.util.stream.Collectors;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K99 (founder, 26 December 2026: « Prévenir sans bloquer »): an approved driver whose car paper is about to expire, or
 * expired, is reminded; nothing is ever blocked for it.
 * <ul>
 *   <li>When: {@value #NOTICE_DAYS} days before the end, the day after it, then every {@value #EVERY_DAYS} days until a new
 *   one is sent; in the evening, from 18:00 to 21:00 in Douala. One message names all the papers due that day.</li>
 *   <li>How: a silent notification on the phones signed up, and an e-mail to a verified address that follows the
 *   account's own e-mail switch and carries the one-click link.</li>
 *   <li>The e-mails count in the service-wide budget, {@value #EMAILS_PER_DAY} people a day at most, few at a time.</li>
 * </ul>
 * The day is written down before anything leaves: neither a restart nor a second server sends it twice. The message never
 * says that he may go on driving: an expired insurance is the law's business.
 */
public final class CarPaperReminders {
    static final int NOTICE_DAYS = 15, EVERY_DAYS = 7, PAPERS_ON_PHONE = 3, EMAILS_PER_DAY = 50, EMAILS_PER_ROUND = 10, PEOPLE = 2000;
    private static final String KIND = "driver_file";
    private static final DateTimeFormatter FRENCH_DAY = DateTimeFormatter.ofPattern("dd/MM/yyyy", Locale.FRENCH),
            ENGLISH_DAY = DateTimeFormatter.ofPattern("d MMMM yyyy", Locale.ENGLISH);

    /** {@code stopped}: cut short (failures, time, or no room left for e-mails); the next round goes on. */
    public record Round(int pushed, int emailed, int failed, boolean stopped) { }
    record Person(String id, boolean english, boolean phone, boolean email) { }
    record Text(String title, String push, String subject, String email) { }

    private final JdbcTemplate jdbc;
    private final NotificationService notifications;
    private final EmailAccounts emails;
    private final String gate, site;
    private final BiFunction<UUID, Instant, List<Paper>> papersOf;

    /** @param site the public address, for example https://ouimoon.com; @param papersOf the accepted papers of the car a driver works with */
    public CarPaperReminders(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications, EmailAccounts emails, String site,
            BiFunction<UUID, Instant, List<Paper>> papersOf) {
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("PAPER_REMINDER_MISMATCH");
        this.gate = sessions.identityGateHash();
        this.notifications = Objects.requireNonNull(notifications);
        this.emails = Objects.requireNonNull(emails);
        this.site = Objects.requireNonNull(site);
        this.papersOf = Objects.requireNonNull(papersOf);
    }

    /** The latest day a reminder of this paper was due, or null while its end is far. */
    static LocalDate dueSince(LocalDate validUntil, LocalDate today) {
        LocalDate expired = validUntil.plusDays(1), notice = validUntil.minusDays(NOTICE_DAYS);
        if (!today.isBefore(expired)) return expired.plusDays(ChronoUnit.DAYS.between(expired, today) / EVERY_DAYS * EVERY_DAYS);
        return today.isBefore(notice) ? null : notice;
    }

    /** One round (every ten minutes). Never call it inside a transaction: it waits for the push and e-mail services. */
    public synchronized Round run(Instant now) {
        var local = now.atZone(NotificationService.DOUALA);
        if (local.getHour() < DriverFileReminders.START_HOUR || local.getHour() >= DriverFileReminders.END_HOUR) return new Round(0, 0, 0, false);
        LocalDate today = local.toLocalDate();
        Map<Person, List<Paper>> waiting = waiting(today, now);
        long until = System.nanoTime() + DriverFileReminders.ROUND_BUDGET.toNanos();
        int pushed = 0, emailed = 0, failed = 0, inRow = 0;
        boolean stopped = false;

        if (notifications.pushConfigured()) {
            // Kept by the push service until 21:00 at most: never shown in the night.
            int ttl = (int) Math.max(60, Duration.between(now,
                    today.atTime(LocalTime.of(DriverFileReminders.END_HOUR, 0)).atZone(NotificationService.DOUALA)).getSeconds());
            for (var entry : waiting.entrySet()) {
                Person person = entry.getKey();
                if (!person.phone || due("pushed_on", entry.getValue(), today).isEmpty()) continue;
                if (inRow >= DriverFileReminders.STOP_AFTER_FAILURES || System.nanoTime() > until) { stopped = true; break; }
                List<Paper> claimed = claim("pushed_on", entry.getValue(), today);
                if (claimed.isEmpty()) continue;
                NotificationService.Delivery delivery;
                try {
                    Text text = text(person.english, claimed, today);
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
            until = System.nanoTime() + DriverFileReminders.ROUND_BUDGET.toNanos(); // slow phones never cost the e-mails their turn
            inRow = 0;
            Integer gone = jdbc.queryForObject("SELECT COUNT(DISTINCT account_id) FROM car_paper_reminder WHERE gate_hash=? AND emailed_on=?",
                    Integer.class, gate, today);
            int room = Math.min(EMAILS_PER_ROUND, EMAILS_PER_DAY - (gone == null ? 0 : gone));
            for (var entry : waiting.entrySet()) {
                Person person = entry.getKey();
                if (room < 1) break;
                if (!person.email || due("emailed_on", entry.getValue(), today).isEmpty()) continue;
                // No room for ordinary e-mails: nobody is written down, they keep their turn.
                if (inRow >= DriverFileReminders.STOP_AFTER_FAILURES || System.nanoTime() > until || !emails.reminderRoom()) { stopped = true; break; }
                List<Paper> claimed = claim("emailed_on", entry.getValue(), today);
                if (claimed.isEmpty()) continue;
                room--;
                boolean sent;
                try {
                    Text text = text(person.english, claimed, today);
                    sent = notifications.fileReminderEmail(person.id, text.subject, text.email, person.english, now);
                } catch (RuntimeException oneFailed) { sent = false; }
                if (sent) { emailed++; inRow = 0; } else { failed++; inRow++; }
            }
        }
        return new Round(pushed, emailed, failed, stopped);
    }

    /** Who has a paper to renew now, with these papers; each is written down for the team, and what no longer counts goes. */
    private Map<Person, List<Paper>> waiting(LocalDate today, Instant now) {
        jdbc.update("DELETE r FROM car_paper_reminder r LEFT JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id AND " + CarPapers.TO_RENEW
                + " WHERE r.gate_hash=? AND d.id IS NULL", gate);
        Map<Person, List<Paper>> waiting = new LinkedHashMap<>();
        for (Person person : jdbc.query("SELECT i.id,COALESCE(n.language,'fr'),EXISTS (SELECT 1 FROM push_device v WHERE v.gate_hash=i.gate_hash AND v.account_id=i.id),"
                + "i.email_verified_at IS NOT NULL AND COALESCE(n.email_reminders,1)=1 FROM identity_account i "
                + "LEFT JOIN notification_preference n ON n.gate_hash=i.gate_hash AND n.account_id=i.id WHERE i.gate_hash=? AND i.status='ACTIVE' "
                + "AND EXISTS (SELECT 1 FROM driver_application a WHERE a.gate_hash=i.gate_hash AND a.account_id=i.id AND a.state='approved' "
                + "AND (a.serving_marker=1 OR a.open_marker=1)) AND EXISTS (SELECT 1 FROM driver_document d WHERE d.gate_hash=i.gate_hash AND d.account_id=i.id "
                + "AND d.valid_until<=? AND " + CarPapers.TO_RENEW + ") ORDER BY i.id LIMIT " + PEOPLE,
                (rs, n) -> new Person(rs.getString(1), "en".equals(rs.getString(2)), rs.getBoolean(3), rs.getBoolean(4)), gate, today.plusDays(NOTICE_DAYS))) {
            List<Paper> papers;
            try { papers = papersOf.apply(UUID.fromString(person.id), now).stream().filter(paper -> dueSince(paper.validUntil(), today) != null).toList(); }
            catch (RuntimeException unreadable) { continue; } // one file that cannot be read never stops the others
            for (Paper paper : papers) {
                jdbc.update("INSERT IGNORE INTO car_paper_reminder (gate_hash,document_id,account_id) VALUES (?,?,?)", gate, paper.documentId().toString(), person.id);
            }
            // The papers of a car he no longer works with.
            for (String kept : jdbc.queryForList("SELECT document_id FROM car_paper_reminder WHERE gate_hash=? AND account_id=?", String.class, gate, person.id)) {
                if (papers.stream().noneMatch(paper -> paper.documentId().toString().equals(kept))) {
                    jdbc.update("DELETE FROM car_paper_reminder WHERE gate_hash=? AND document_id=?", gate, kept);
                }
            }
            if (!papers.isEmpty()) waiting.put(person, papers);
        }
        return waiting;
    }

    private List<Paper> due(String day, List<Paper> papers, LocalDate today) {
        List<Paper> due = new ArrayList<>();
        for (Paper paper : papers) {
            Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM car_paper_reminder WHERE gate_hash=? AND document_id=? AND (" + day + " IS NULL OR " + day + "<?)",
                    Integer.class, gate, paper.documentId().toString(), dueSince(paper.validUntil(), today));
            if (found != null && found > 0) due.add(paper);
        }
        return due;
    }

    /** The papers due, taken by this server alone, each only if it is still to renew at this moment. */
    private List<Paper> claim(String day, List<Paper> papers, LocalDate today) {
        List<Paper> claimed = new ArrayList<>();
        for (Paper paper : papers) {
            if (jdbc.update("UPDATE car_paper_reminder r JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id AND " + CarPapers.TO_RENEW + " SET r." + day + "=? WHERE r.gate_hash=? AND r.document_id=? AND (r." + day + " IS NULL OR r." + day + "<?)",
                    today, gate, paper.documentId().toString(), dueSince(paper.validUntil(), today)) == 1) claimed.add(paper);
        }
        return claimed;
    }

    Text text(boolean english, List<Paper> papers, LocalDate today) {
        var expired = papers.stream().filter(paper -> paper.validUntil().isBefore(today)).toList();
        var soon = papers.stream().filter(paper -> !paper.validUntil().isBefore(today)).toList();
        boolean late = !expired.isEmpty();
        var named = late ? expired : soon;
        boolean many = named.size() > 1;
        String first = named.stream().limit(PAPERS_ON_PHONE).map(paper -> name(english, paper) + (late ? "" : " (" + day(english, paper) + ")"))
                .collect(Collectors.joining(", "));
        if (english) {
            String title = late ? many ? "Papers of your car have expired" : "A paper of your car has expired"
                    : many ? "Papers of your car expire soon" : "A paper of your car expires soon";
            return new Text(title, "To renew: " + first + (late ? ". Send the new one in Ouimoon, Account, “My driver profile”."
                    : ". You can send the new one the day after that date."),
                    "Ouimoon: " + title.substring(0, 1).toLowerCase(Locale.ENGLISH) + title.substring(1),
                    "Hello,\n\n" + lines("To renew now:", true, expired) + lines("Expiring soon:", true, soon)
                    + "Once you have the new paper, open " + site + ", go to Account, “My driver profile”, then “My documents”, and send it with its end date."
                    + (soon.isEmpty() ? "" : " A paper that is still valid can be replaced the day after its end date."));
        }
        String title = late ? many ? "Des papiers de ta voiture ont expiré" : "Un papier de ta voiture a expiré"
                : many ? "Des papiers de ta voiture expirent bientôt" : "Un papier de ta voiture expire bientôt";
        return new Text(title, "À renouveler : " + first + (late ? ". Envoie le nouveau dans Ouimoon, Compte, « Mon profil chauffeur »."
                : ". Tu pourras envoyer le nouveau le lendemain de cette date."),
                "Ouimoon : " + title.substring(0, 1).toLowerCase(Locale.FRENCH) + title.substring(1),
                "Bonjour,\n\n" + lines("À renouveler dès maintenant :", false, expired) + lines("Bientôt expiré :", false, soon)
                + "Quand tu as le nouveau papier, ouvre " + site + ", va dans Compte, « Mon profil chauffeur », puis « Mes pièces », et envoie-le avec sa date de fin."
                + (soon.isEmpty() ? "" : " Un papier encore valable se remplace le lendemain de sa date de fin."));
    }
    private static String lines(String title, boolean english, List<Paper> papers) {
        return papers.isEmpty() ? "" : title + "\n" + papers.stream().map(paper -> "- " + name(english, paper)
                + (english ? " (valid until " : " (valable jusqu’au ") + day(english, paper) + ")\n").collect(Collectors.joining()) + "\n";
    }
    private static String name(boolean english, Paper paper) {
        return (english ? DriverFileReminders.ENGLISH : DriverFileReminders.FRENCH).getOrDefault(paper.code(), english ? "car paper" : "papier de la voiture");
    }
    private static String day(boolean english, Paper paper) { return paper.validUntil().format(english ? ENGLISH_DAY : FRENCH_DAY); }

    @Override public String toString() { return "CarPaperReminders[REDACTED]"; }
}
