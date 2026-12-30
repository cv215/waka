package com.waka.notifications;

import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import java.nio.charset.StandardCharsets;
import java.sql.Timestamp;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.regex.Pattern;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K45 (founder, 4 December 2026): « des fonctionnalités de notification pour faire revenir et ne pas faire oublier
 * l'app ». A client who has not opened Ouimoon for a week receives a short reminder on the phones that accepted
 * notifications and, when the server's switch allows it, by e-mail to a verified address with a one-click unsubscribe.
 * <ul>
 *   <li>Each channel has its own switch in the account; an e-mail link turns e-mail reminders off without signing in.</li>
 *   <li>Never before 9:00 or after 19:00 in Douala; at most one reminder every ten days; after three reminders in a row
 *   with no visit, nothing more until the client comes back; a daily ceiling for the whole service per channel.</li>
 *   <li>A phone's token is encrypted, found again by a keyed hash, moved to the account now using that phone, and
 *   forgotten when the push service says it is gone; five phones at most per account.</li>
 * </ul>
 * Founder, 13 December 2026: the weekly push reminder gives way to the activity notifications ({@link ActivityNotifications},
 * « 5 notifications minimum par jour »), so that the two never stack: in production {@code weeklyPush} is off and this
 * round only sends the e-mail reminders (still behind the founder's switch). The phone switch of the account is now
 * « Activité et bons plans »: off, neither kind reaches the phones. The ride alerts have nothing to do with it.
 */
public final class NotificationService {
    public static final Pattern DEVICE_TOKEN = Pattern.compile("[A-Za-z0-9_:.-]{20,4096}");
    public static final Pattern UNSUBSCRIBE = Pattern.compile("[A-Za-z0-9_-]{43}");
    public static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    public static final int MAX_DEVICES = 5, MAX_IN_ROW = 3;
    public static final int QUIET_DAYS = 7, SPACING_DAYS = 10, NEW_ACCOUNT_DAYS = 3;
    /** An account that could not be reached is tried again after a day (never every hour, never ten days lost). */
    public static final int RETRY_HOURS = 24;
    /**
     * Founder, 14 December 2026 (« Oui, corrige-les »): a subscription its push service refuses (neither gone nor an
     * outage) is forgotten once refused this many times over at least {@link #REFUSED_FOR}, and only when that push
     * service delivered to someone else meanwhile.
     */
    public static final int REFUSALS_TO_FORGET = 3;
    public static final java.time.Duration REFUSED_FOR = java.time.Duration.ofHours(24);
    /** Refusals closer than this count once (second review of 14 December 2026): three refusals are three moments. */
    public static final java.time.Duration REFUSAL_SPACING = java.time.Duration.ofHours(1);
    public static final String PUSH_TITLE = "Ouimoon";
    public static final String PUSH_BODY = "Besoin de te déplacer aujourd’hui ? Ta course est à un toucher, au même prix en taxi ou avec un particulier.";
    public static final String EMAIL_SUBJECT = "Ta prochaine course avec Ouimoon";

    /**
     * @param emailReminders the server's switch for e-mail reminders (off until the founder decides)
     * @param site the public address, for example https://ouimoon.com (links in e-mails)
     */
    public record Settings(boolean emailReminders, int emailsPerDay, int pushesPerDay, String site,
                           int stopAfterFailures, Duration roundBudget, boolean weeklyPush) {
        public Settings {
            if (emailsPerDay < 0 || emailsPerDay > 5000 || pushesPerDay < 0 || pushesPerDay > 100_000
                    || site == null || !site.matches("https://[a-z0-9.-]{3,60}")
                    || stopAfterFailures < 1 || roundBudget == null || roundBudget.isNegative()) throw new IllegalArgumentException("NOTIFICATION_SETTINGS");
        }

        /** The weekly push reminder of K45 as it was (kept for its own checks). */
        public Settings(boolean emailReminders, int emailsPerDay, int pushesPerDay, String site, int stopAfterFailures, Duration roundBudget) {
            this(emailReminders, emailsPerDay, pushesPerDay, site, stopAfterFailures, roundBudget, true);
        }

        /** A round stops after 20 failures in a row (the push or e-mail service is down) or after 15 minutes. */
        public Settings(boolean emailReminders, int emailsPerDay, int pushesPerDay, String site) {
            this(emailReminders, emailsPerDay, pushesPerDay, site, 20, Duration.ofMinutes(15), true);
        }

        /** Production since 13 December 2026: e-mail reminders only, the phones get the activity notifications. */
        public static Settings withoutWeeklyPush(boolean emailReminders, int emailsPerDay, String site) {
            return new Settings(emailReminders, emailsPerDay, 0, site, 20, Duration.ofMinutes(15), false);
        }
    }

    public record Preferences(boolean pushReminders, boolean emailReminders, boolean emailVerified) { }
    /** @param failed accounts the round could not reach because of a failure; @param stopped cut short (failures, time) */
    public record Round(int accounts, int pushed, int emailed, int failed, boolean stopped) {
        public Round(int accounts, int pushed, int emailed) { this(accounts, pushed, emailed, 0, false); }
    }

    public static final class NotificationException extends RuntimeException {
        public enum Code { INVALID_REQUEST }
        private final Code code;
        public NotificationException(Code code) { super(code.name(), null, false, false); this.code = code; }
        public Code code() { return code; }
    }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto vault;
    private final byte[] macKey;
    private final PushSender push;
    private final EmailAccounts emails;
    private final Settings settings;
    private final String gate;
    private LocalDate countedDay;
    private int pushedToday, emailedToday;

    /** @param push null when Firebase is not configured; @param emails null when no e-mail service is configured */
    public NotificationService(PersistentSessionService sessions, JdbcTemplate jdbc, ProfileCrypto vault, byte[] macKey, PushSender push,
            EmailAccounts emails, Settings settings) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("NOTIFICATION_MISMATCH");
        this.vault = Objects.requireNonNull(vault);
        if (macKey == null || macKey.length < 32) throw new IllegalArgumentException("NOTIFICATION_KEY");
        this.macKey = macKey.clone();
        this.push = push;
        this.emails = emails;
        this.settings = Objects.requireNonNull(settings);
        this.gate = sessions.identityGateHash();
    }

    public boolean pushConfigured() { return push != null; }

    /**
     * The ride alerts (drivers around an order, a driver's proposal, the client's driver arriving) leave through Firebase or
     * through the website's own notifications (founder, 15 December 2026: « Sonnerie + notification »; until then they waited
     * for Firebase). Without any of them they are not counted nor spent at all.
     */
    public boolean alertsConfigured() { return push != null; }

    /** The ways a notification can end for one account. */
    public enum Delivery { SENT, FAILED, NONE }

    /**
     * Founder, 13 December 2026: an activity notification to the account's phones and browsers (three at most, the most
     * recent first). Never call it inside a transaction: it waits for the push services.
     */
    public Delivery deliver(UUID account, PushSender.Message message, Instant now) {
        if (push == null || account == null || message == null || now == null) return Delivery.NONE;
        return pushTo(account.toString(), null, message, micros(now), null);
    }

    /**
     * Founder, 14 December 2026 (« M'envoyer une notification maintenant »): one notification to one phone or browser of
     * the account, as {@link #deliver} does for all of them; NONE when it is not one of this account's (or no longer is).
     */
    public Delivery deliverTo(UUID account, String deviceToken, PushSender.Message message, Instant now) {
        if (push == null || account == null || deviceToken == null || !DEVICE_TOKEN.matcher(deviceToken).matches() || message == null || now == null) {
            return Delivery.NONE;
        }
        return pushTo(account.toString(), null, message, micros(now), mac("waka-push-token-v1", deviceToken));
    }

    /** The language of the texts on the account's phones, as the app says it: « fr » or « en ». */
    public void changeLanguage(char[] token, String client, String language) {
        if (!"fr".equals(language) && !"en".equals(language)) throw invalid();
        sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            ensure(actor, now);
            jdbc.update("UPDATE notification_preference SET language=?,updated_at=? WHERE gate_hash=? AND account_id=?", language, sql(now), gate, actor);
            return null;
        });
    }

    // ---- The account ----

    public Preferences preferences(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            ensure(actor, session.serverTime());
            return read(actor);
        });
    }

    /** null leaves a switch as it is. */
    public Preferences change(char[] token, String client, Boolean pushReminders, Boolean emailReminders) {
        if (pushReminders == null && emailReminders == null) throw invalid();
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            ensure(actor, now);
            // Turned off just now (not off already): counted for the founder, under the last activity notification received.
            if (Boolean.FALSE.equals(pushReminders) && jdbc.update("UPDATE notification_preference SET push_reminders=0,updated_at=? WHERE gate_hash=? "
                    + "AND account_id=? AND push_reminders=1", sql(now), gate, actor) == 1) {
                ActivityLog.optedOut(jdbc, gate, actor, "switch", now);
            }
            if (Boolean.TRUE.equals(pushReminders)) jdbc.update("UPDATE notification_preference SET push_reminders=1,updated_at=? WHERE gate_hash=? AND account_id=?",
                    sql(now), gate, actor);
            if (emailReminders != null) jdbc.update("UPDATE notification_preference SET email_reminders=?,updated_at=? WHERE gate_hash=? AND account_id=?",
                    emailReminders ? 1 : 0, sql(now), gate, actor);
            return read(actor);
        });
    }

    /** This phone accepted notifications. A token already known moves to this account (the phone changed hands). */
    public void registerDevice(char[] token, String client, String deviceToken, String platform) {
        if (deviceToken == null || !DEVICE_TOKEN.matcher(deviceToken).matches() || !("android".equals(platform) || "web".equals(platform))) throw invalid();
        // A website gives a standard Web Push subscription (a known push service, a real key); a phone never does.
        boolean subscription = deviceToken.startsWith(WebPushSender.PREFIX);
        if ("web".equals(platform) != subscription || (subscription && WebPushSender.parse(deviceToken) == null)) throw invalid();
        String mac = mac("waka-push-token-v1", deviceToken);
        byte[] plain = deviceToken.getBytes(StandardCharsets.US_ASCII);
        byte[] cipher;
        try { cipher = vault.encrypt(plain, ProfileCrypto.aad("waka-push-v1", gate, mac)); }
        finally { Arrays.fill(plain, (byte) 0); }
        sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            ensure(actor, now);
            // A phone or browser passed to another account starts with no refusal (second review of 14 December 2026); the
            // same account signing it up again keeps its refusals, so that a refused subscription cannot be kept for ever.
            int moved = jdbc.update("UPDATE push_device SET refused_since=IF(account_id=?,refused_since,NULL),refusals=IF(account_id=?,refusals,0),"
                    + "last_refused_at=IF(account_id=?,last_refused_at,NULL),account_id=?,token_cipher=?,key_id=?,platform=?,last_seen_at=? "
                    + "WHERE gate_hash=? AND token_mac=?", actor, actor, actor, actor, cipher, vault.keyId(), platform, sql(now), gate, mac);
            if (moved == 0) {
                jdbc.update("INSERT INTO push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,platform,created_at,last_seen_at) VALUES (?,?,?,?,?,?,?,?,?)",
                        gate, UUID.randomUUID().toString(), actor, mac, cipher, vault.keyId(), platform, sql(now), sql(now));
            }
            List<String> extra = jdbc.query("SELECT id FROM push_device WHERE gate_hash=? AND account_id=? ORDER BY last_seen_at DESC, id LIMIT 100 OFFSET " + MAX_DEVICES,
                    (rs, n) -> rs.getString(1), gate, actor);
            for (String id : extra) jdbc.update("DELETE FROM push_device WHERE gate_hash=? AND id=?", gate, id);
            return null;
        });
    }

    /** Signing out on this phone: it receives nothing more for this account. */
    public void forgetDevice(char[] token, String client, String deviceToken) {
        if (deviceToken == null || !DEVICE_TOKEN.matcher(deviceToken).matches()) throw invalid();
        String mac = mac("waka-push-token-v1", deviceToken);
        sessions.withAuthenticatedSession(token, client, session -> jdbc.update(
                "DELETE FROM push_device WHERE gate_hash=? AND token_mac=? AND account_id=?", gate, mac, session.accountId().toString()));
    }

    /** The e-mail link, without signing in: e-mail reminders stop. Same silence whether the link is known or not. */
    public void unsubscribe(String secret, Instant now) {
        if (secret == null || !UNSUBSCRIBE.matcher(secret).matches()) throw invalid();
        jdbc.update("UPDATE notification_preference SET email_reminders=0,updated_at=? WHERE gate_hash=? AND unsubscribe_mac=?",
                sql(micros(now)), gate, mac("waka-unsubscribe-mac-v1", secret));
    }

    // ---- Reminders ----

    private record Candidate(String account, boolean push, boolean email, int inRow) { }

    /** One round (the server runs it every hour). Sends nothing outside 9:00 to 19:00 in Douala. */
    public synchronized Round remind(Instant now, int limit) {
        int hour = now.atZone(DOUALA).getHour();
        if (hour < 9 || hour >= 19 || limit < 1) return new Round(0, 0, 0);
        LocalDate today = now.atZone(DOUALA).toLocalDate();
        if (!today.equals(countedDay)) { countedDay = today; pushedToday = 0; emailedToday = 0; }
        boolean emailOn = settings.emailReminders() && emails != null && emails.sending();
        PushSender push = settings.weeklyPush() ? this.push : null; // since 13 December 2026: the activity notifications instead
        if (push == null && !emailOn) return new Round(0, 0, 0);
        Instant moment = micros(now);
        List<Candidate> candidates = new ArrayList<>();
        // Three reminders in a row with no visit since: left out until the client comes back, so that they never fill
        // the round. Both switches off: left out too.
        jdbc.query("SELECT a.id, p.push_reminders, p.email_reminders, p.reminders_in_row AS in_row, p.last_reminder_at AS last_at,"
                + " (SELECT MAX(s.last_seen_at) FROM identity_session s WHERE s.gate_hash=a.gate_hash AND s.account_id=a.id) AS seen"
                + " FROM identity_account a LEFT JOIN notification_preference p ON p.gate_hash=a.gate_hash AND p.account_id=a.id"
                + " WHERE a.gate_hash=? AND a.status='ACTIVE' AND a.created_at<? AND (p.last_reminder_at IS NULL OR p.last_reminder_at<?)"
                + " AND (p.next_try_at IS NULL OR p.next_try_at<=?) AND (p.account_id IS NULL OR p.push_reminders=1 OR p.email_reminders=1)"
                + " HAVING (seen IS NULL OR seen<?) AND (in_row IS NULL OR in_row<" + MAX_IN_ROW + " OR (seen IS NOT NULL AND seen>last_at))"
                + " ORDER BY a.created_at, a.id LIMIT " + Math.min(limit, 1000),
                rs -> {
                    Timestamp last = rs.getTimestamp("last_at"), seen = rs.getTimestamp("seen");
                    boolean known = rs.getObject("push_reminders") != null;
                    int inRow = known ? rs.getInt("in_row") : 0;
                    // A visit after the last reminder starts the count again.
                    if (last != null && seen != null && seen.after(last)) inRow = 0;
                    candidates.add(new Candidate(rs.getString("id"), !known || rs.getInt("push_reminders") == 1,
                            !known || rs.getInt("email_reminders") == 1, inRow));
                },
                gate, sql(moment.minus(NEW_ACCOUNT_DAYS, ChronoUnit.DAYS)), sql(moment.minus(SPACING_DAYS, ChronoUnit.DAYS)),
                sql(moment), sql(moment.minus(QUIET_DAYS, ChronoUnit.DAYS)));
        int pushed = 0, emailed = 0, accounts = 0, failed = 0, failuresInRow = 0;
        boolean stopped = false;
        long started = System.nanoTime(), budget = settings.roundBudget().toNanos();
        for (int i = 0; i < candidates.size(); i++) {
            boolean pushRoom = push != null && pushedToday < settings.pushesPerDay();
            boolean emailRoom = emailOn && emailedToday < settings.emailsPerDay();
            if (!pushRoom && !emailRoom) break; // both daily ceilings reached: the others wait, unmarked, for tomorrow
            if (i > 0 && System.nanoTime() - started > budget) { stopped = true; break; } // slow services: never past the evening
            Candidate c = candidates.get(i);
            boolean wantsPush = c.push && push != null, wantsEmail = c.email && emailOn;
            // A channel it wants is full today and no other one can take it: it waits, unmarked, for tomorrow.
            if ((wantsPush || wantsEmail) && !(wantsPush && pushRoom) && !(wantsEmail && emailRoom)) continue;
            try {
                ensure(c.account, moment);
                Delivery phone = Delivery.NONE;
                boolean mailed = false;
                if (c.inRow < MAX_IN_ROW) {
                    if (wantsPush && pushRoom) {
                        phone = pushTo(c.account, moment);
                        if (phone == Delivery.SENT) { pushedToday++; pushed++; }
                    }
                    if (wantsEmail && emailRoom
                            && emails.sendReminder(UUID.fromString(c.account), EMAIL_SUBJECT, emailText(c.account), unsubscribeHeaders(c.account))) {
                        emailedToday++; emailed++; mailed = true;
                    }
                }
                if (phone == Delivery.SENT || mailed) {
                    accounts++;
                    failuresInRow = 0;
                    jdbc.update("UPDATE notification_preference SET last_reminder_at=?,next_try_at=NULL,reminders_in_row=?,updated_at=? WHERE gate_hash=? AND account_id=?",
                            sql(moment), Math.min(10, c.inRow + 1), sql(moment), gate, c.account);
                } else {
                    // Nothing reached it (a failure, no phone, no verified address): again in a day, the ten days are kept.
                    retryLater(c.account, moment);
                    if (phone == Delivery.FAILED) {
                        failed++;
                        if (++failuresInRow >= settings.stopAfterFailures()) { stopped = true; break; }
                    }
                }
            } catch (RuntimeException broken) {
                // One account in error never blocks the others: it goes to the back for a day.
                failed++;
                try { retryLater(c.account, moment); } catch (RuntimeException ignored) { /* counted above */ }
                if (++failuresInRow >= settings.stopAfterFailures()) { stopped = true; break; }
            }
        }
        return new Round(accounts, pushed, emailed, failed, stopped);
    }

    private void retryLater(String account, Instant moment) {
        jdbc.update("UPDATE notification_preference SET next_try_at=?,updated_at=? WHERE gate_hash=? AND account_id=?",
                sql(moment.plus(RETRY_HOURS, ChronoUnit.HOURS)), sql(moment), gate, account);
    }

    /**
     * An urgent alert to the account's phones (founder, 4 December 2026: drivers around a client who orders, clients
     * waiting for a voyage). True when one phone received it. Never call it inside a transaction: it waits for Firebase.
     */
    public boolean alert(UUID account, PushSender.Alert alert) {
        if (push == null || account == null || alert == null) return false;
        return pushTo(account.toString(), alert) == Delivery.SENT;
    }

    private Delivery pushTo(String account, Instant now) { return pushTo(account, null, null, now, null); }

    private Delivery pushTo(String account, PushSender.Alert alert) { return pushTo(account, alert, null, micros(Instant.now()), null); }

    /**
     * SENT when one phone received it; FAILED when the push service failed on a phone; NONE (no phone, all gone).
     * {@code onlyMac}: that one phone of the account only (its token's keyed hash), or null for the three most recent.
     */
    private Delivery pushTo(String account, PushSender.Alert alert, PushSender.Message message, Instant now, String onlyMac) {
        record Device(String id, String mac, byte[] cipher, Instant refusedSince, int refusals, Instant lastRefusedAt) { }
        Object[] keys = onlyMac == null ? new Object[] { gate, account } : new Object[] { gate, account, onlyMac };
        List<Device> devices = jdbc.query("SELECT id,token_mac,token_cipher,refused_since,refusals,last_refused_at FROM push_device WHERE gate_hash=? "
                + "AND account_id=?" + (onlyMac == null ? "" : " AND token_mac=?") + " ORDER BY last_seen_at DESC LIMIT 3", (rs, n) -> {
                    // Written by sql(now) as Timestamps too: the same zone both ways.
                    Timestamp refused = rs.getTimestamp(4), lastRefused = rs.getTimestamp(6);
                    return new Device(rs.getString(1), rs.getString(2), rs.getBytes(3), refused == null ? null : refused.toInstant(), rs.getInt(5),
                            lastRefused == null ? null : lastRefused.toInstant());
                }, keys);
        String kind = message != null ? message.kind() : alert != null ? alert.kind() : "reminder";
        boolean sent = false, failure = false, refusal = false;
        for (Device d : devices) {
            byte[] plain;
            try { plain = vault.decrypt(d.cipher, ProfileCrypto.aad("waka-push-v1", gate, d.mac)); }
            catch (RuntimeException unreadable) { continue; }
            String deviceToken = new String(plain, StandardCharsets.US_ASCII);
            Arrays.fill(plain, (byte) 0);
            if (!push.serves(deviceToken)) continue; // its kind of device cannot be reached here (no Firebase): left aside
            var result = message != null ? push.deliver(deviceToken, message)
                    : alert == null ? push.send(deviceToken, PUSH_TITLE, PUSH_BODY) : push.alert(deviceToken, alert);
            switch (result) {
                case SENT -> {
                    sent = true;
                    if (d.refusals > 0 || d.refusedSince != null) {
                        jdbc.update("UPDATE push_device SET refused_since=NULL,refusals=0,last_refused_at=NULL WHERE gate_hash=? AND id=?", gate, d.id);
                    }
                }
                // The phone or browser no longer takes them (removed, permission withdrawn, expired): forgotten at once.
                case GONE -> forget(d.id, account, now);
                // An outage, a quota, too slow (5xx, 429, a deadline): tried again at the next notification, nothing forgotten.
                case FAILED -> failure = true;
                case REFUSED -> {
                    refusal = true;
                    // This one subscription only: neither sent nor an outage. Forgotten once refused at three moments over a
                    // day while the same push service took the same kind of notification for others in between (founder,
                    // 14 December 2026); a fault of ours, which would have every subscription refused, never wipes them.
                    Instant spaced = now.minus(REFUSAL_SPACING);
                    int refusals = d.refusals + (d.lastRefusedAt == null || !d.lastRefusedAt.isAfter(spaced) ? 1 : 0);
                    if (d.refusedSince != null && refusals >= REFUSALS_TO_FORGET && !d.refusedSince.isAfter(now.minus(REFUSED_FOR))
                            && push.deliveredSince(deviceToken, kind, d.refusedSince)) {
                        forget(d.id, account, now);
                    } else {
                        // Assigned from left to right: the count reads last_refused_at before it changes.
                        jdbc.update("UPDATE push_device SET refused_since=COALESCE(refused_since,?),"
                                + "refusals=IF(last_refused_at IS NULL OR last_refused_at<=?,LEAST(refusals+1,1000),refusals),"
                                + "last_refused_at=IF(last_refused_at IS NULL OR last_refused_at<=?,?,last_refused_at) WHERE gate_hash=? AND id=?",
                                sql(now), sql(spaced), sql(spaced), sql(now), gate, d.id);
                    }
                }
            }
        }
        // One phone asked for by name (the trial, security review of 14 December 2026): a refusal is a failure there, never
        // « no longer signed up », since that phone is kept. The rounds keep NONE for it, as before.
        return sent ? Delivery.SENT : failure || (refusal && onlyMac != null) ? Delivery.FAILED : Delivery.NONE;
    }

    /** A device that can no longer be reached is forgotten and counted, without a name, among the turn-offs of the founder's counts. */
    private void forget(String device, String account, Instant now) {
        if (jdbc.update("DELETE FROM push_device WHERE gate_hash=? AND id=?", gate, device) == 1) ActivityLog.optedOut(jdbc, gate, account, "device", now);
    }

    /** K90: the daily reminder of a driver file, with the link that turns the e-mail reminders off. False when nothing left. */
    boolean fileReminderEmail(String account, String subject, String text, boolean english, Instant now) {
        if (emails == null) return false;
        ensure(account, now); // the link works only once the account's row is there
        return emails.sendCountedReminder(UUID.fromString(account), subject, text + (english
                ? "\n\nTo stop receiving reminders by e-mail, one click:\n\n" : "\n\nPour ne plus recevoir de rappels par e-mail, un seul clic :\n\n")
                + unsubscribeLink(account), unsubscribeHeaders(account));
    }

    String emailText(String account) {
        return "Bonjour,\n\nBesoin de te déplacer ? Ouvre Ouimoon : tes adresses enregistrées et tes trajets récents sont à un toucher,"
                + " et tu connais le prix avant de commander, le même avec un taxi ou un particulier.\n\n" + settings.site()
                + "\n\nTu reçois ce rappel parce que tu as un compte Ouimoon. Pour ne plus recevoir de rappels par e-mail, un seul clic :\n\n"
                + unsubscribeLink(account);
    }

    Map<String, String> unsubscribeHeaders(String account) {
        return Map.of("List-Unsubscribe", "<" + unsubscribeLink(account) + ">", "List-Unsubscribe-Post", "List-Unsubscribe=One-Click");
    }

    String unsubscribeLink(String account) { return settings.site() + "/api/v1/public/unsubscribe/" + unsubscribeSecret(account); }

    /** Derived again for each e-mail: never stored, only its keyed hash is. */
    String unsubscribeSecret(String account) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString(hmac("waka-unsubscribe-v1|" + gate + "|" + account));
    }

    // ---- Helpers ----

    /** « Activité et bons plans » starts off (founder, 13 December 2026: only after the person's yes); e-mails start on. */
    private void ensure(String account, Instant now) {
        jdbc.update("INSERT IGNORE INTO notification_preference (gate_hash,account_id,push_reminders,email_reminders,unsubscribe_mac,reminders_in_row,last_reminder_at,updated_at)"
                + " VALUES (?,?,0,1,?,0,NULL,?)", gate, account, mac("waka-unsubscribe-mac-v1", unsubscribeSecret(account)), sql(micros(now)));
    }

    private Preferences read(String account) {
        var row = jdbc.queryForMap("SELECT p.push_reminders,p.email_reminders,a.email_verified_at FROM notification_preference p"
                + " JOIN identity_account a ON a.gate_hash=p.gate_hash AND a.id=p.account_id WHERE p.gate_hash=? AND p.account_id=?", gate, account);
        return new Preferences(((Number) row.get("push_reminders")).intValue() == 1, ((Number) row.get("email_reminders")).intValue() == 1,
                row.get("email_verified_at") != null);
    }

    private String mac(String purpose, String value) { return HexFormat.of().formatHex(hmac(purpose + "|" + gate + "|" + value)); }

    private byte[] hmac(String text) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
            return mac.doFinal(text.getBytes(StandardCharsets.UTF_8));
        } catch (java.security.GeneralSecurityException impossible) {
            throw new IllegalStateException("NOTIFICATION_KEY");
        }
    }

    private static NotificationException invalid() { return new NotificationException(NotificationException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static Timestamp sql(Instant value) { return Timestamp.from(value); }

    @Override public String toString() { return "NotificationService[REDACTED]"; }
}
