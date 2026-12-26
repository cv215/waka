package com.waka.controls;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.locks.ReentrantLock;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * What the founder decides from the administration for the whole app (21 December 2026: « une main mise total sur l'app »):
 * the services on hold, the Android builds asked for, the messages to everyone, the price grid on sale and the subscription
 * as it is shown. Read from the database at most every {@link #KEPT}, by one reader at a time; the others keep the value they
 * have. When the database cannot be read, the last value stays; before any, everything is open and the prices are those of
 * {@link #DEFAULT_FARES}. What moves money or decides who may drive reads {@link SubscriptionPolicy#read} itself.
 */
public final class AppControls {
    static final Duration KEPT = Duration.ofSeconds(10);
    /** The grid on sale until the founder changes it (launch-v10, 26 December 2026). */
    public static final String DEFAULT_FARES = "launch-v10";
    /** The phones get the newest messages only. */
    public static final int MESSAGES_SHOWN = 4;
    public static final List<String> APPS = List.of("client", "driver");

    public record Build(int minimum, int latest) {
        static final Build NONE = new Build(0, 0);
    }
    /** {@code audience}: everyone, passengers or drivers. {@code tone}: info or important. */
    public record Message(UUID id, String fr, String en, String audience, String tone) { }
    public record View(Set<AppService> paused, Map<String, Build> android, List<Message> messages, SubscriptionPolicy subscription,
            String fareVersion) {
        static final View DEFAULT = new View(Set.of(), Map.of(), List.of(), SubscriptionPolicy.OFF, DEFAULT_FARES);
        public Build build(String app) { return android.getOrDefault(app, Build.NONE); }
    }
    private record Read(View view, Instant until) { }

    private final JdbcTemplate jdbc;
    private final String gate;
    private final Clock clock;
    private final ReentrantLock reading = new ReentrantLock();
    private volatile Read read;

    public AppControls(JdbcTemplate jdbc, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    public boolean paused(AppService service) { return view().paused().contains(service); }

    /** Before something new begins, once a repeated request has found what it had begun. */
    public void require(AppService service) {
        if (paused(service)) throw new ServicePausedException(service);
    }

    /** The grid of the next prices; a price already given keeps its own. */
    public String fareVersion() { return view().fareVersion(); }

    public View view() {
        Read known = read;
        Instant now = clock.instant();
        if (known != null && now.isBefore(known.until())) return known.view();
        if (known != null) {
            if (!reading.tryLock()) return known.view();
        } else {
            reading.lock();
        }
        try {
            Read again = read;
            if (again != null && again != known && now.isBefore(again.until())) return again.view();
            View view;
            try { view = readNow(now); }
            // A row that cannot be understood stops nobody either: the last value stays.
            catch (org.springframework.dao.DataAccessException | IllegalArgumentException unread) { view = again == null ? View.DEFAULT : again.view(); }
            read = new Read(view, now.plus(KEPT));
            return view;
        } finally {
            reading.unlock();
        }
    }

    /** After a change on this server: read again at the next call, keeping the last value if the database fails. */
    public void forget() {
        Read known = read;
        if (known != null) read = new Read(known.view(), Instant.MIN);
    }

    private View readNow(Instant now) {
        Set<AppService> paused = EnumSet.noneOf(AppService.class);
        for (String service : jdbc.queryForList("SELECT service FROM service_pause WHERE gate_hash=? AND paused=1", String.class, gate)) {
            paused.add(AppService.parse(service));
        }
        Map<String, Build> android = new TreeMap<>();
        jdbc.query("SELECT app,minimum_build,latest_build FROM app_build_floor WHERE gate_hash=?",
                rs -> { android.put(rs.getString(1), new Build(rs.getInt(2), rs.getInt(3))); }, gate);
        List<Message> messages = new ArrayList<>(jdbc.query("SELECT id,text_fr,text_en,audience,tone FROM announcement WHERE gate_hash=? AND shown=1 "
                + "AND withdrawn_at IS NULL AND ends_at>? ORDER BY created_at DESC,id LIMIT " + MESSAGES_SHOWN,
                (rs, n) -> new Message(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5)),
                gate, LocalDateTime.ofInstant(now, ZoneOffset.UTC)));
        var fares = jdbc.queryForList("SELECT version FROM fare_choice WHERE gate_hash=?", String.class, gate);
        return new View(Collections.unmodifiableSet(paused), Collections.unmodifiableMap(android), List.copyOf(messages),
                SubscriptionPolicy.read(jdbc, gate), fares.isEmpty() ? DEFAULT_FARES : fares.getFirst());
    }

    @Override public String toString() { return "AppControls[REDACTED]"; }
}
