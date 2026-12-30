package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

import java.security.SecureRandom;
import java.sql.Connection;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.HexFormat;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DelegatingDataSource;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

/** Founder, 20 December 2026 (« Bouton dans l'admin »): the map of the passengers and of the drivers, read from MySQL. */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class MapsChoiceMySqlVerificationTest {
    private static final Instant MORNING = Instant.parse("2026-12-20T07:00:00Z");
    private JdbcTemplate jdbc;
    private Breakable source;
    private String gate;
    private MutableClock clock;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        source = new Breakable(new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD")));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        byte[] random = new byte[32]; new SecureRandom().nextBytes(random);
        gate = HexFormat.of().formatHex(random);
        clock = new MutableClock();
    }

    @AfterEach void clean() {
        if (jdbc == null || gate == null) return;
        source.broken.set(false);
        jdbc.update("DELETE FROM maps_choice_change WHERE gate_hash=?", gate);
        jdbc.update("DELETE FROM maps_choice WHERE gate_hash=?", gate);
    }

    @Test void noRowMeansGoogle() {
        var choice = new MapsChoice(jdbc, gate, clock);
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.PASSENGERS));
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS));
        assertNull(choice.current(MapsChoice.Audience.DRIVERS).previous());
        assertNull(choice.current(MapsChoice.Audience.DRIVERS).changedAt());
    }

    @Test void aChangeIsSeenWithinThirtySeconds() {
        var choice = new MapsChoice(jdbc, gate, clock);
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS));
        choose("drivers", "ouimoon", "google");
        clock.advance(29);
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS), "kept 30 seconds");
        clock.advance(2);
        var now = choice.current(MapsChoice.Audience.DRIVERS);
        assertEquals(MapProvider.OUIMOON, now.provider());
        assertEquals(MapProvider.GOOGLE, now.previous());
        assertEquals(MORNING, now.changedAt());
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.PASSENGERS), "the passengers keep theirs");
        jdbc.update("UPDATE maps_choice SET provider='google', previous_provider='ouimoon' WHERE gate_hash=? AND audience='drivers'", gate);
        choice.forget();
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS), "forget reads again at once");
    }

    @Test void aDatabaseErrorKeepsTheLastValue() {
        choose("passengers", "ouimoon", "google");
        var choice = new MapsChoice(jdbc, gate, clock);
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.PASSENGERS));
        source.broken.set(true);
        clock.advance(31);
        assertEquals(MapProvider.OUIMOON, choice.of(MapsChoice.Audience.PASSENGERS));
        choice.forget();
        assertEquals(MapProvider.GOOGLE, choice.of(MapsChoice.Audience.DRIVERS), "nothing known yet: Google");
    }

    @Test void theTablesRefuseAnUnknownMap() {
        org.junit.jupiter.api.Assertions.assertThrows(org.springframework.dao.DataAccessException.class, () -> choose("drivers", "mapbox", null));
        org.junit.jupiter.api.Assertions.assertThrows(org.springframework.dao.DataAccessException.class, () -> choose("riders", "google", null));
    }

    private void choose(String audience, String provider, String previous) {
        jdbc.update("INSERT INTO maps_choice (gate_hash,audience,provider,previous_provider,changed_at,changed_by) VALUES (?,?,?,?,?,?)",
                gate, audience, provider, previous, LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), UUID.randomUUID().toString());
    }

    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    /** The database, which a test can cut. */
    private static final class Breakable extends DelegatingDataSource {
        final AtomicBoolean broken = new AtomicBoolean();
        Breakable(DriverManagerDataSource target) { super(target); }
        @Override public Connection getConnection() throws SQLException {
            if (broken.get()) throw new SQLException("cut");
            return super.getConnection();
        }
    }

    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(MORNING);
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
