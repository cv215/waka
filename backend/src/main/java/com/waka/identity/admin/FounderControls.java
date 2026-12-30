package com.waka.identity.admin;

import com.waka.controls.AppControls;
import com.waka.controls.AppService;
import com.waka.controls.SubscriptionPolicy;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 21 December 2026: « laisse moi la main pour decider depuis cet espace quand l'activer et à combien et met aussi
 * d'autres fonctionnalité du style dans le mode admin pour que je puisse avoir une main mise total sur l'app », then « Les
 * trois blocs ». CONTROLS, his and whoever he gave it to (K106): the services on hold, the private drivers' subscription, the
 * Android builds asked for and the messages to everyone; the prices are {@link FounderPrices}. {@value #CHANGES_PER_DAY}
 * changes in 24 hours at most, all together; each is kept with its author, never erased, and audited; the same
 * Idempotency-Key with the same request is the same change, with another IDEMPOTENCY_KEY_REUSED; asking for what is already
 * so changes nothing and costs nothing. Nothing here touches a ride, a payment, a price already given or money.
 */
public final class FounderControls {
    public static final int CHANGES_PER_DAY = 40;
    /** Messages sent by notification in 24 hours: enough for an incident and its end, never a flood. */
    public static final int PUSHES_PER_DAY = 3;
    public static final int MAX_MESSAGE = 240, MIN_MESSAGE = 3, MAX_MESSAGE_DAYS = 30, MAX_BUILD = 100_000;
    private static final Duration DAY = Duration.ofHours(24);
    private static final ZoneId DOUALA = ZoneId.of("Africa/Douala");

    public record ServiceView(String service, boolean paused, Instant changedAt) { }
    /** {@code privateDrivers}: approved with their own car; {@code paidPeriods}: those with paid days left, begun or not. */
    public record SubscriptionView(boolean active, int priceXaf, int trialDays, Instant startsAt, Instant trialUntil, Instant changedAt,
            int privateDrivers, int paidPeriods) { }
    public record BuildView(String app, int minimum, int latest, Instant changedAt) { }
    /** {@code state}: shown, ended or withdrawn; {@code push}: none, waiting or done, with the people reached. */
    public record MessageView(UUID id, String fr, String en, String audience, String tone, String state, boolean shown, String push,
            int pushPeople, int pushSent, Instant createdAt, Instant endsAt) { }
    public record ChangeView(String control, String detail, Instant changedAt) { }
    public record ControlsView(List<ServiceView> services, SubscriptionView subscription, List<BuildView> android,
            List<MessageView> messages, List<ChangeView> changes, int changesLeftToday, int pushesLeftToday, boolean pushConfigured) { }

    /** What a request would change, decided before anything is written; {@code write} null: nothing to change. */
    record Step(String detail, String event, String objectType, String objectRef, String reason, Runnable write, AdminException.Code refusal,
            long retryAfter) {
        static final Step NOTHING = new Step(null, null, null, null, null, null, null, 0);
        static Step refused(AdminException.Code code) { return refused(code, 0); }
        static Step refused(AdminException.Code code, long retryAfter) { return new Step(null, null, null, null, null, null, code, retryAfter); }
        static Step of(String detail, String event, String objectType, String objectRef, String reason, Runnable write) {
            return new Step(detail, event, objectType, objectRef, reason, write, null, 0);
        }
    }
    interface Work { Step decide(Instant now, String actor); }
    private record Outcome<T>(T value, AdminException.Code refusal, long retryAfter) {
        Outcome(T value, AdminException.Code refusal) { this(value, refusal, 0); }
    }

    private final PersistentAdminService admin;
    private final AppControls controls;
    private final java.util.function.BooleanSupplier pushConfigured;
    private final JdbcTemplate jdbc;
    private final String gate;

    /** {@code controls}: what every request of this server reads, told at once of each change. */
    public FounderControls(PersistentAdminService admin, AppControls controls, java.util.function.BooleanSupplier pushConfigured) {
        this.admin = Objects.requireNonNull(admin);
        this.controls = Objects.requireNonNull(controls);
        this.pushConfigured = Objects.requireNonNull(pushConfigured);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public ControlsView view(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.CONTROLS,
                (session, context) -> new Outcome<>(view(session.serverTime(), context.accountId().toString()), null), code -> new Outcome<ControlsView>(null, code)));
    }

    // ---- The services ----

    public ControlsView service(char[] token, String client, char[] adminToken, UUID key, AppService service, boolean paused) {
        if (service == null) throw invalid();
        change(token, client, adminToken, key, "service", service.wire() + "|" + paused, (now, actor) -> {
            var rows = jdbc.queryForList("SELECT paused FROM service_pause WHERE gate_hash=? AND service=? FOR UPDATE", Boolean.class, gate, service.wire());
            if ((!rows.isEmpty() && rows.getFirst()) == paused) return Step.NOTHING;
            return Step.of(service.wire() + (paused ? ":paused" : ":open"), "SERVICE_PAUSE_CHANGED", "service_pause", service.wire(),
                    paused ? "OPEN_TO_PAUSED" : "PAUSED_TO_OPEN", () -> jdbc.update("INSERT INTO service_pause (gate_hash,service,paused,changed_at,changed_by) "
                            + "VALUES (?,?,?,?,?) ON DUPLICATE KEY UPDATE paused=?,changed_at=?,changed_by=?", gate, service.wire(), paused, sql(now), actor,
                            paused, sql(now), actor));
        });
        return view(token, client, adminToken);
    }

    // ---- The subscription ----

    /**
     * {@code startsAt}: null for now, else within a year. Switching on gives everyone a whole trial from that day. Once
     * started, its day stays; a longer trial lengthens everyone's still running, a shorter one takes nothing from anybody; a
     * period paid keeps its price and its length, and its days left always come after the trial (switched off, they wait).
     * The private drivers are told by notification of the day, of a new price, of a later end of the trial and of the end.
     */
    public ControlsView subscription(char[] token, String client, char[] adminToken, UUID key, boolean active, int priceXaf, int trialDays,
            Instant startsAt) {
        Instant asked = startsAt == null ? null : startsAt.truncatedTo(ChronoUnit.MINUTES);
        change(token, client, adminToken, key, "subscription", active + "|" + priceXaf + "|" + trialDays + "|" + asked, (now, actor) -> {
            if (!SubscriptionPolicy.valid(priceXaf, trialDays)) return Step.refused(AdminException.Code.SETTING_OUT_OF_RANGE);
            jdbc.queryForList("SELECT gate_hash FROM subscription_policy WHERE gate_hash=? FOR UPDATE", String.class, gate);
            SubscriptionPolicy before = SubscriptionPolicy.read(jdbc, gate), after;
            if (!active) {
                after = new SubscriptionPolicy(false, priceXaf, trialDays, null, null, before.active() ? before.paidUsedUntil(now) : before.frozenAt());
            } else if (before.started(now)) {
                if (asked != null && !asked.equals(before.startsAt().truncatedTo(ChronoUnit.MINUTES))) return Step.refused(AdminException.Code.SETTING_OUT_OF_RANGE);
                Instant until = before.startsAt().plus(Duration.ofDays(trialDays));
                after = new SubscriptionPolicy(true, priceXaf, trialDays, before.startsAt(), until.isAfter(before.trialUntil()) ? until : before.trialUntil());
            } else {
                // « Now » is the minute under way: a phone a little late never finds a past day.
                if (asked != null && (asked.isBefore(now.minus(Duration.ofMinutes(5))) || asked.isAfter(now.plus(SubscriptionPolicy.MAX_AHEAD)))) {
                    return Step.refused(AdminException.Code.SETTING_OUT_OF_RANGE);
                }
                Instant start = asked == null || asked.isBefore(now) ? now : asked;
                after = new SubscriptionPolicy(true, priceXaf, trialDays, start, start.plus(Duration.ofDays(trialDays)));
            }
            if (before.active() == after.active() && before.priceXaf() == after.priceXaf() && before.trialDays() == after.trialDays()
                    && Objects.equals(before.startsAt(), after.startsAt())) return Step.NOTHING;
            // Not sent to everyone yet, and about to say something false: the new one tells the whole story again.
            boolean unsent = count("SELECT COUNT(*) FROM announcement WHERE gate_hash=? AND audience='private_drivers' AND withdrawn_at IS NULL "
                    + "AND push_done_at IS NULL AND created_at>?", gate, sql(now.minus(com.waka.notifications.Announcements.SENT_WITHIN))) > 0;
            String[] told = told(before, after, now, unsent);
            Integer longer = before.started(now) && active && trialDays > before.trialDays() ? trialDays : null;
            return Step.of((active ? "on:" : "off:") + priceXaf + "F:" + trialDays + "d" + (active ? ":" + DateTimeFormatter.ISO_INSTANT.format(after.startsAt()
                    .truncatedTo(ChronoUnit.SECONDS)) : ""), "SUBSCRIPTION_CHANGED", "subscription_policy", "private_drivers",
                    (before.active() ? "ON_" : "OFF_") + before.priceXaf() + "_TO_" + (active ? "ON_" : "OFF_") + priceXaf, () -> {
                        com.waka.drivers.SubscriptionService.followPolicy(jdbc, gate, before, after, longer, now);
                        jdbc.update("INSERT INTO subscription_policy (gate_hash,active,price_xaf,trial_days,starts_at,trial_until,frozen_at,changed_at,changed_by) "
                                + "VALUES (?,?,?,?,?,?,?,?,?) ON DUPLICATE KEY UPDATE active=?,price_xaf=?,trial_days=?,starts_at=?,trial_until=?,frozen_at=?,changed_at=?,changed_by=?",
                                gate, active, priceXaf, trialDays, sql(after.startsAt()), sql(after.trialUntil()), sql(after.frozenAt()), sql(now), actor,
                                active, priceXaf, trialDays, sql(after.startsAt()), sql(after.trialUntil()), sql(after.frozenAt()), sql(now), actor);
                        if (told != null) {
                            jdbc.update("UPDATE announcement SET withdrawn_at=? WHERE gate_hash=? AND audience='private_drivers' AND withdrawn_at IS NULL "
                                    + "AND push_done_at IS NULL", sql(now), gate);
                            keep(now, actor, told[0], told[1], "private_drivers", "important", false, true, 1);
                        }
                    });
        });
        return view(token, client, adminToken);
    }

    /** What the private drivers read; null when nothing they pay changes. {@code unsent}: a former notice has not reached everyone. */
    private static String[] told(SubscriptionPolicy before, SubscriptionPolicy after, Instant now, boolean unsent) {
        if (!after.active()) {
            return !before.active() ? null : new String[] { "L’abonnement est arrêté : tu conduis sur Ouimoon sans rien payer. Si tu avais payé, "
                    + "tes jours restants sont gardés.", "The subscription is off: you drive on Ouimoon without paying anything. If you had paid, your "
                    + "remaining days are kept." };
        }
        String price = String.format(Locale.FRANCE, "%,d", after.priceXaf()).replace('\u202f', '\u00a0');
        String priceEn = String.format(Locale.UK, "%,d", after.priceXaf());
        boolean trialAhead = after.trialUntil().isAfter(now);
        String free = trialAhead ? "Essai gratuit pour tous jusqu’au " + day(after.trialUntil(), Locale.FRENCH) + "." : "";
        String freeEn = trialAhead ? "Free trial for everyone until " + day(after.trialUntil(), Locale.UK) + "." : "";
        if (before.active() && Objects.equals(before.startsAt(), after.startsAt()) && !after.startsAt().isAfter(now)) {
            boolean dearer = before.priceXaf() != after.priceXaf(), longer = trialAhead && after.trialUntil().isAfter(before.trialUntil());
            if (!dearer && !longer) return null;
            if (!unsent) {
                String fr = (dearer ? "L’abonnement passe à " + price + " F pour 30 jours. Une période déjà payée ne change pas. " : "")
                        + (longer ? "L’essai gratuit est prolongé jusqu’au " + day(after.trialUntil(), Locale.FRENCH) + "." : "");
                String en = (dearer ? "The subscription is now " + priceEn + " F for 30 days. A period already paid does not change. " : "")
                        + (longer ? "The free trial now lasts until " + day(after.trialUntil(), Locale.UK) + "." : "");
                return new String[] { fr.strip(), en.strip() };
            }
        }
        boolean today = after.startsAt().atZone(DOUALA).toLocalDate().equals(now.atZone(DOUALA).toLocalDate()) && !after.startsAt().isAfter(now);
        String fr = today ? "L’abonnement commence aujourd’hui" : (after.startsAt().isAfter(now) ? "L’abonnement commence le " : "L’abonnement a commencé le ")
                + day(after.startsAt(), Locale.FRENCH);
        String en = today ? "The subscription starts today" : (after.startsAt().isAfter(now) ? "The subscription starts on " : "The subscription started on ")
                + day(after.startsAt(), Locale.UK);
        return new String[] { (fr + " : " + price + " F pour 30 jours. " + free).strip(), (en + ": " + priceEn + " F for 30 days. " + freeEn).strip() };
    }
    private static String day(Instant when, Locale language) {
        return DateTimeFormatter.ofPattern("d MMMM", language).format(when.atZone(DOUALA));
    }

    // ---- The Android apps ----

    /** {@code minimum}: below it, « Mets à jour Ouimoon »; {@code latest}: the build on the Play Store, never below it. */
    public ControlsView android(char[] token, String client, char[] adminToken, UUID key, String app, int minimum, int latest) {
        if (!AppControls.APPS.contains(app)) throw invalid();
        change(token, client, adminToken, key, "android", app + "|" + minimum + "|" + latest, (now, actor) -> {
            if (minimum < 0 || latest < minimum || latest > MAX_BUILD) return Step.refused(AdminException.Code.SETTING_OUT_OF_RANGE);
            var rows = jdbc.query("SELECT minimum_build,latest_build FROM app_build_floor WHERE gate_hash=? AND app=? FOR UPDATE",
                    (rs, n) -> new int[] { rs.getInt(1), rs.getInt(2) }, gate, app);
            int[] before = rows.isEmpty() ? new int[2] : rows.getFirst();
            if (before[0] == minimum && before[1] == latest) return Step.NOTHING;
            return Step.of(app + ":" + minimum + ":" + latest, "APP_BUILD_CHANGED", "app_build_floor", app, before[0] + "_" + before[1] + "_TO_" + minimum + "_" + latest,
                    () -> jdbc.update("INSERT INTO app_build_floor (gate_hash,app,minimum_build,latest_build,changed_at,changed_by) VALUES (?,?,?,?,?,?) "
                            + "ON DUPLICATE KEY UPDATE minimum_build=?,latest_build=?,changed_at=?,changed_by=?", gate, app, minimum, latest, sql(now), actor,
                            minimum, latest, sql(now), actor));
        });
        return view(token, client, adminToken);
    }

    // ---- The messages to everyone ----

    /**
     * {@code shown}: at the top of the app for {@code days} days; {@code push}: one notification, by day only and to those who
     * accept them for « info », to every phone for « important ». {@code english} null: the French text for everyone.
     */
    public ControlsView announce(char[] token, String client, char[] adminToken, UUID key, String french, String english, String audience,
            String tone, boolean shown, boolean push, int days) {
        String fr = text(french), en = english == null ? fr : text(english);
        if (fr == null || en == null || !List.of("everyone", "passengers", "drivers").contains(audience) || !List.of("info", "important").contains(tone)
                || !(shown || push) || days < 1 || days > MAX_MESSAGE_DAYS) throw invalid();
        change(token, client, adminToken, key, "announcement", String.join("|", audience, tone, String.valueOf(shown), String.valueOf(push),
                String.valueOf(days), fr, en), (now, actor) -> {
            if (push) {
                List<Instant> recent = pushes(now);
                if (recent.size() >= PUSHES_PER_DAY) return Step.refused(AdminException.Code.RATE_LIMITED, wait(now, recent.getLast()));
            }
            return Step.of(audience + ":" + tone + (shown ? ":shown" : "") + (push ? ":push" : "") + ":" + days + "d", "ANNOUNCEMENT_SENT", "announcement",
                    audience, tone.toUpperCase(Locale.ROOT), () -> keep(now, actor, fr, en, audience, tone, shown, push, days));
        });
        return view(token, client, adminToken);
    }

    /** Off every screen within a minute; the notifications not sent yet never leave. */
    public ControlsView withdraw(char[] token, String client, char[] adminToken, UUID key, UUID id) {
        if (id == null) throw invalid();
        change(token, client, adminToken, key, "announcement", "withdraw|" + id, (now, actor) -> {
            var rows = jdbc.query("SELECT withdrawn_at IS NOT NULL FROM announcement WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> rs.getBoolean(1), gate, id.toString());
            if (rows.isEmpty()) return Step.refused(AdminException.Code.NOT_FOUND);
            if (rows.getFirst()) return Step.NOTHING;
            return Step.of("withdrawn:" + id, "ANNOUNCEMENT_WITHDRAWN", "announcement", id.toString(), "FOUNDER_CHOICE",
                    () -> jdbc.update("UPDATE announcement SET withdrawn_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id.toString()));
        });
        return view(token, client, adminToken);
    }

    private void keep(Instant now, String actor, String fr, String en, String audience, String tone, boolean shown, boolean push, int days) {
        jdbc.update("INSERT INTO announcement (gate_hash,id,text_fr,text_en,audience,tone,shown,push,created_at,created_by,ends_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), fr, en, audience, tone, shown, push, sql(now), actor, sql(now.plus(Duration.ofDays(days))));
    }

    /** His own messages of the last 24 hours sent by notification, the newest first (the subscription's notices do not count). */
    private List<Instant> pushes(Instant now) {
        return jdbc.query("SELECT created_at FROM announcement WHERE gate_hash=? AND push=1 AND audience<>'private_drivers' AND created_at>? "
                + "ORDER BY created_at DESC LIMIT " + PUSHES_PER_DAY, (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, sql(now.minus(DAY)));
    }

    /** One line of plain text, 3 to 240 characters, without anything invisible that could disguise it; null when refused. */
    static String text(String raw) {
        if (raw == null || raw.length() > 1_000) return null;
        String text = java.text.Normalizer.normalize(raw, java.text.Normalizer.Form.NFC).strip().replaceAll("[ \\t\\u00a0]{2,}", " ");
        if (text.length() < MIN_MESSAGE || text.length() > MAX_MESSAGE) return null;
        boolean safe = text.codePoints().allMatch(c -> c == 0x200D || switch (Character.getType(c)) {
            case Character.CONTROL, Character.FORMAT, Character.SURROGATE, Character.PRIVATE_USE, Character.UNASSIGNED, Character.LINE_SEPARATOR,
                    Character.PARAGRAPH_SEPARATOR -> false;
            default -> true;
        });
        return safe ? text : null;
    }

    // ---- Every change ----

    /** Rights, repeated request, decision, daily limit, then the change with its line of history and its audit, together. */
    void change(char[] token, String client, char[] adminToken, UUID key, String control, String payload, Work work) {
        if (key == null) throw invalid();
        unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.CONTROLS, (session, context) -> {
            String actor = context.accountId().toString();
            String request = admin.crypto().requestHash("waka-founder-control-v1", gate, actor, key.toString());
            String asked = admin.crypto().requestHash("waka-founder-control-payload-v1", gate, actor, control, payload);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            List<String> previous = jdbc.query("SELECT payload_mac FROM founder_control_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                return AdminCrypto.equal(previous.getFirst(), asked) ? new Outcome<>(Boolean.TRUE, null)
                        : new Outcome<Boolean>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
            }
            Step step = work.decide(now, actor);
            if (step.refusal() != null) return new Outcome<Boolean>(null, step.refusal(), step.retryAfter());
            if (step.write() == null) return new Outcome<>(Boolean.TRUE, null);
            List<Instant> recent = jdbc.query("SELECT changed_at FROM founder_control_change WHERE gate_hash=? AND changed_by=? AND changed_at>? ORDER BY changed_at DESC LIMIT "
                    + CHANGES_PER_DAY, (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(DAY)));
            if (recent.size() >= CHANGES_PER_DAY) return new Outcome<Boolean>(null, AdminException.Code.RATE_LIMITED, wait(now, recent.getLast()));
            step.write().run();
            jdbc.update("INSERT INTO founder_control_change (gate_hash,control,detail,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?)",
                    gate, control, step.detail(), sql(now), actor, request, asked);
            admin.auditEvent(now, step.event(), actor, context.scope(AdminFunction.CONTROLS), step.objectType(), step.objectRef(), step.reason(),
                    context.adminSessionId().toString());
            return new Outcome<>(Boolean.TRUE, null);
        }, code -> new Outcome<Boolean>(null, code)));
        // This server reads it at its next request; another one within ten seconds.
        controls.forget();
    }

    private ControlsView view(Instant now, String reader) {
        List<ServiceView> services = new ArrayList<>();
        var pauses = jdbc.query("SELECT service,paused,changed_at FROM service_pause WHERE gate_hash=?",
                (rs, n) -> new ServiceView(rs.getString(1), rs.getBoolean(2), instant(rs.getObject(3, LocalDateTime.class))), gate);
        for (AppService service : AppService.values()) {
            services.add(pauses.stream().filter(p -> p.service().equals(service.wire())).findFirst().orElse(new ServiceView(service.wire(), false, null)));
        }
        SubscriptionPolicy policy = SubscriptionPolicy.read(jdbc, gate);
        var changed = jdbc.query("SELECT changed_at FROM subscription_policy WHERE gate_hash=?", (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate);
        int drivers = count("SELECT COUNT(DISTINCT account_id) FROM driver_application WHERE gate_hash=? AND state='approved' "
                + "AND requested_category='private' AND (open_marker=1 OR serving_marker=1)", gate);
        int paid = count("SELECT COUNT(DISTINCT account_id) FROM subscription_period WHERE gate_hash=? AND state='paid' AND ends_at>?",
                gate, sql(policy.paidUsedUntil(now)));
        var subscription = new SubscriptionView(policy.active(), policy.priceXaf(), policy.trialDays(), policy.startsAt(), policy.trialUntil(),
                changed.isEmpty() ? null : changed.getFirst(), drivers, paid);
        var floors = jdbc.query("SELECT app,minimum_build,latest_build,changed_at FROM app_build_floor WHERE gate_hash=?",
                (rs, n) -> new BuildView(rs.getString(1), rs.getInt(2), rs.getInt(3), instant(rs.getObject(4, LocalDateTime.class))), gate);
        List<BuildView> android = AppControls.APPS.stream().map(app -> floors.stream().filter(f -> f.app().equals(app)).findFirst()
                .orElse(new BuildView(app, 0, 0, null))).toList();
        var messages = jdbc.query("SELECT id,text_fr,text_en,audience,tone,shown,push,created_at,ends_at,withdrawn_at,push_people,push_sent,push_done_at "
                + "FROM announcement WHERE gate_hash=? ORDER BY created_at DESC,id LIMIT 20", (rs, n) -> {
                    Instant ends = instant(rs.getObject(9, LocalDateTime.class));
                    boolean withdrawn = rs.getObject(10) != null, push = rs.getBoolean(7);
                    return new MessageView(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5),
                            withdrawn ? "withdrawn" : now.isBefore(ends) ? "shown" : "ended", rs.getBoolean(6),
                            !push ? "none" : rs.getObject(13) != null || withdrawn ? "done" : "waiting", rs.getInt(11), rs.getInt(12),
                            instant(rs.getObject(8, LocalDateTime.class)), ends);
                }, gate);
        var changes = jdbc.query("SELECT control,detail,changed_at FROM founder_control_change WHERE gate_hash=? ORDER BY seq DESC LIMIT 20",
                (rs, n) -> new ChangeView(rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class))), gate);
        return new ControlsView(services, subscription, android, messages, changes, changesLeft(now, reader), Math.max(0, PUSHES_PER_DAY - pushes(now).size()),
                pushConfigured.getAsBoolean());
    }

    /** Of one person (K106): somebody who used up his day never keeps the founder from putting things right. */
    int changesLeft(Instant now, String person) {
        return Math.max(0, CHANGES_PER_DAY - count("SELECT COUNT(*) FROM founder_control_change WHERE gate_hash=? AND changed_by=? AND changed_at>?", gate, person,
                sql(now.minus(DAY))));
    }

    private int count(String sql, Object... values) {
        Integer found = jdbc.queryForObject(sql, Integer.class, values);
        return found == null ? 0 : found;
    }
    private static long wait(Instant now, Instant oldest) { return Math.max(1, Duration.between(now, oldest.plus(DAY)).toSeconds()); }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal(), outcome.retryAfter());
        return outcome.value();
    }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return value == null ? null : LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "FounderControls[REDACTED]"; }
}
