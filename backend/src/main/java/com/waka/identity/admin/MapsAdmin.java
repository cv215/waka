package com.waka.identity.admin;

import com.waka.geo.FranceOpening;
import com.waka.geo.MapProvider;
import com.waka.geo.MapsChoice;
import com.waka.geo.MapsRouter;
import com.waka.geo.MapsUsage;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.IntSupplier;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris
 * aussi », « JE PARLES DE MA MAP MAPLIBRE »): the map of the passengers and the drivers' one, Google or Ouimoon (MapLibre
 * and our engine), read and changed with MAPS only, the founder's and whoever he gave it to (K106). A choice that cannot work is refused
 * with its reason: our engine silent (MAPS_ENGINE_DOWN), our places missing (MAPS_PLACES_MISSING), Google's server key
 * missing (MAPS_GOOGLE_KEY_MISSING). {@value #CHANGES_PER_DAY} changes in 24 hours at most. Each change is kept apart with
 * its author and audited; the same Idempotency-Key with the same public and map is the same change, with another
 * IDEMPOTENCY_KEY_REUSED. Choosing the map already chosen changes nothing and costs nothing.
 * <p>
 * Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi
 * de fermer cette possibilité moi meme depuis mon poste admin ». On the same page, by the same super administrator only:
 * all of mainland France open or closed ({@link #france}), with its own {@value #CHANGES_PER_DAY} changes a day, kept apart
 * and audited the same way.
 */
public final class MapsAdmin {
    public static final int CHANGES_PER_DAY = 20;
    private static final Duration DAY = Duration.ofHours(24);

    /** {@code refusedReason}: why the other map cannot be chosen now for this public, or null. */
    public record Choice(String provider, String previous, Instant changedAt, String refusedReason) { }
    public record MapsView(Choice passengers, Choice drivers, boolean engineAnswers, boolean googleConfigured, int googleRoutesUsed,
            int googleRoutesLimit, int googlePlacesUsed, int googlePlacesLimit, int changesLeftToday, boolean franceOpen,
            Instant franceChangedAt) { }
    public record ChangeOutcome(MapsView maps, boolean idempotentReplay) { }
    private record Outcome<T>(T value, AdminException.Code refusal, long retryAfter) {
        Outcome(T value, AdminException.Code refusal) { this(value, refusal, 0); }
    }
    /** What the server can do now, read once per request (our engine answers within 3 seconds). */
    private record Means(boolean engineAnswers, boolean placesKnown, boolean googleConfigured) {
        AdminException.Code refusal(MapProvider to) {
            if (to == MapProvider.GOOGLE) return googleConfigured ? null : AdminException.Code.MAPS_GOOGLE_KEY_MISSING;
            if (!engineAnswers) return AdminException.Code.MAPS_ENGINE_DOWN;
            return placesKnown ? null : AdminException.Code.MAPS_PLACES_MISSING;
        }
    }

    private final PersistentAdminService admin;
    private final MapsChoice choice;
    private final FranceOpening opening;
    private final MapsRouter router;
    private final IntSupplier ourPlaces;
    private final MapsUsage usage;
    private final int googleRoutesLimit, googlePlacesLimit;
    private final JdbcTemplate jdbc;
    private final String gate;

    /**
     * {@code router}: null without any maps service (local trials: nothing can be chosen). {@code ourPlaces}: how many places
     * our list holds. The two limits: the daily allowances the server was started with.
     */
    public MapsAdmin(PersistentAdminService admin, MapsChoice choice, FranceOpening opening, MapsRouter router, IntSupplier ourPlaces,
            MapsUsage usage, int googleRoutesLimit, int googlePlacesLimit) {
        this.admin = Objects.requireNonNull(admin);
        this.choice = Objects.requireNonNull(choice);
        this.opening = Objects.requireNonNull(opening);
        this.router = router;
        this.ourPlaces = Objects.requireNonNull(ourPlaces);
        this.usage = Objects.requireNonNull(usage);
        this.googleRoutesLimit = googleRoutesLimit;
        this.googlePlacesLimit = googlePlacesLimit;
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public MapsView view(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.MAPS,
                (session, context) -> new Outcome<>(view(means(), session.serverTime(), context.accountId().toString()), null), code -> new Outcome<MapsView>(null, code)));
    }

    /** Puts {@code audience} on {@code provider}; refused with its reason when that map cannot work now. */
    public ChangeOutcome change(char[] token, String client, char[] adminToken, UUID key, MapsChoice.Audience audience, MapProvider provider) {
        if (key == null || audience == null || provider == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean[] replay = new boolean[1];
        MapsView maps = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.MAPS, (session, context) -> {
            String actor = context.accountId().toString();
            String request = admin.crypto().requestHash("waka-maps-choice-v1", gate, actor, key.toString());
            String payload = admin.crypto().requestHash("waka-maps-choice-payload-v1", gate, actor, audience.wire(), provider.wire());
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            List<String> previous = jdbc.query("SELECT payload_mac FROM maps_choice_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                if (!AdminCrypto.equal(previous.getFirst(), payload)) return new Outcome<MapsView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                replay[0] = true;
                return new Outcome<>(view(means(), now, actor), null);
            }
            // One change at a time: the row of this public is locked (or its absence, by the gate's other row).
            List<String[]> rows = jdbc.query("SELECT provider,previous_provider FROM maps_choice WHERE gate_hash=? AND audience=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, audience.wire());
            MapProvider current = rows.isEmpty() ? MapProvider.GOOGLE : MapProvider.parse(rows.getFirst()[0]);
            Means means = means();
            if (current == provider) return new Outcome<>(view(means, now, actor), null);
            AdminException.Code refusal = means.refusal(provider);
            if (refusal != null) return new Outcome<MapsView>(null, refusal);
            List<Instant> recent = jdbc.query("SELECT changed_at FROM maps_choice_change WHERE gate_hash=? AND changed_by=? AND changed_at>? ORDER BY changed_at DESC "
                    + "LIMIT " + CHANGES_PER_DAY, (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(DAY)));
            if (recent.size() >= CHANGES_PER_DAY) {
                long wait = Math.max(1, Duration.between(now, recent.getLast().plus(DAY)).toSeconds());
                return new Outcome<MapsView>(null, AdminException.Code.RATE_LIMITED, wait);
            }
            jdbc.update("INSERT INTO maps_choice (gate_hash,audience,provider,previous_provider,changed_at,changed_by) VALUES (?,?,?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE provider=?,previous_provider=?,changed_at=?,changed_by=?", gate, audience.wire(), provider.wire(),
                    current.wire(), sql(now), actor, provider.wire(), current.wire(), sql(now), actor);
            jdbc.update("INSERT INTO maps_choice_change (gate_hash,audience,provider,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?)",
                    gate, audience.wire(), provider.wire(), sql(now), actor, request, payload);
            admin.auditEvent(now, "MAPS_PROVIDER_CHANGED", actor, context.scope(AdminFunction.MAPS), "maps_choice", audience.wire(),
                    current.name() + "_TO_" + provider.name(), context.adminSessionId().toString());
            return new Outcome<>(view(means, now, actor), null);
        }, code -> new Outcome<MapsView>(null, code)));
        // Every server of this machine reads the new map at its next request; the others within 30 seconds.
        if (!replay[0]) choice.forget();
        return new ChangeOutcome(maps, replay[0]);
    }

    /** Opens or closes all of mainland France; doing what is already done changes nothing and costs nothing. */
    public ChangeOutcome france(char[] token, String client, char[] adminToken, UUID key, boolean open) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean[] replay = new boolean[1];
        MapsView maps = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.MAPS, (session, context) -> {
            String actor = context.accountId().toString();
            String request = admin.crypto().requestHash("waka-france-opening-v1", gate, actor, key.toString());
            String payload = admin.crypto().requestHash("waka-france-opening-payload-v1", gate, actor, open ? "open" : "closed");
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            List<String> previous = jdbc.query("SELECT payload_mac FROM region_opening_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                if (!AdminCrypto.equal(previous.getFirst(), payload)) return new Outcome<MapsView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                replay[0] = true;
                return new Outcome<>(view(means(), now, actor), null);
            }
            List<Boolean> rows = jdbc.query("SELECT opened FROM region_opening WHERE gate_hash=? AND region='france' FOR UPDATE",
                    (rs, n) -> rs.getBoolean(1), gate);
            boolean current = !rows.isEmpty() && rows.getFirst();
            if (current == open) return new Outcome<>(view(means(), now, actor), null);
            List<Instant> recent = jdbc.query("SELECT changed_at FROM region_opening_change WHERE gate_hash=? AND changed_by=? AND changed_at>? ORDER BY changed_at DESC "
                    + "LIMIT " + CHANGES_PER_DAY, (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(DAY)));
            if (recent.size() >= CHANGES_PER_DAY) {
                long wait = Math.max(1, Duration.between(now, recent.getLast().plus(DAY)).toSeconds());
                return new Outcome<MapsView>(null, AdminException.Code.RATE_LIMITED, wait);
            }
            jdbc.update("INSERT INTO region_opening (gate_hash,region,opened,changed_at,changed_by) VALUES (?,'france',?,?,?) "
                    + "ON DUPLICATE KEY UPDATE opened=?,changed_at=?,changed_by=?", gate, open, sql(now), actor, open, sql(now), actor);
            jdbc.update("INSERT INTO region_opening_change (gate_hash,region,opened,changed_at,changed_by,request_mac,payload_mac) "
                    + "VALUES (?,'france',?,?,?,?,?)", gate, open, sql(now), actor, request, payload);
            admin.auditEvent(now, "FRANCE_OPENING_CHANGED", actor, context.scope(AdminFunction.MAPS), "region_opening", "france",
                    open ? "CLOSED_TO_OPEN" : "OPEN_TO_CLOSED", context.adminSessionId().toString());
            return new Outcome<>(view(means(), now, actor), null);
        }, code -> new Outcome<MapsView>(null, code)));
        // Every server of this machine reads it at its next request; the others within 30 seconds.
        if (!replay[0]) opening.forget();
        return new ChangeOutcome(maps, replay[0]);
    }

    private Means means() {
        return new Means(router != null && router.oursAnswers(), ourPlaces.getAsInt() > 0, router != null && router.googleConfigured());
    }

    /** {@code reader}: the changes left are of one person (K106), so that nobody uses up the founder's day. */
    private MapsView view(Means means, Instant now, String reader) {
        var rows = jdbc.query("SELECT audience,provider,previous_provider,changed_at FROM maps_choice WHERE gate_hash=?",
                (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)) }, gate);
        Choice passengers = choice(rows, MapsChoice.Audience.PASSENGERS, means), drivers = choice(rows, MapsChoice.Audience.DRIVERS, means);
        Integer done = jdbc.queryForObject("SELECT COUNT(*) FROM maps_choice_change WHERE gate_hash=? AND changed_by=? AND changed_at>?", Integer.class, gate,
                reader, sql(now.minus(DAY)));
        LocalDate day = LocalDate.ofInstant(now, ZoneOffset.UTC);
        List<Object[]> france = jdbc.query("SELECT opened,changed_at FROM region_opening WHERE gate_hash=? AND region='france'",
                (rs, n) -> new Object[] { rs.getBoolean(1), instant(rs.getObject(2, LocalDateTime.class)) }, gate);
        boolean franceOpen = !france.isEmpty() && (Boolean) france.getFirst()[0];
        return new MapsView(passengers, drivers, means.engineAnswers(), means.googleConfigured(),
                usage.usedToday(MapsUsage.Service.GOOGLE_ROUTES, day), googleRoutesLimit,
                usage.usedToday(MapsUsage.Service.GOOGLE_PLACES, day), googlePlacesLimit,
                Math.max(0, CHANGES_PER_DAY - (done == null ? 0 : done)), franceOpen, france.isEmpty() ? null : (Instant) france.getFirst()[1]);
    }

    private static Choice choice(List<Object[]> rows, MapsChoice.Audience audience, Means means) {
        for (Object[] row : rows) {
            if (!audience.wire().equals(row[0])) continue;
            MapProvider now = MapProvider.parse((String) row[1]);
            return new Choice(now.wire(), (String) row[2], (Instant) row[3], name(means.refusal(other(now))));
        }
        return new Choice(MapProvider.GOOGLE.wire(), null, null, name(means.refusal(MapProvider.OUIMOON)));
    }

    private static MapProvider other(MapProvider provider) { return provider == MapProvider.GOOGLE ? MapProvider.OUIMOON : MapProvider.GOOGLE; }
    private static String name(AdminException.Code code) { return code == null ? null : code.name(); }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal(), outcome.retryAfter());
        return outcome.value();
    }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "MapsAdmin[REDACTED]"; }
}
