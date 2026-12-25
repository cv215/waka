package com.waka.pricing;

import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import static org.junit.jupiter.api.Assertions.*;

/** Vraie BD, en lecture seule (un seul essai d'ecriture, annule) ; les migrations sont executees SEPAREMENT par le coordinateur. */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class PricingMySqlVerificationTest {
    @Test
    void realMigratedMySqlMatchesIndependentOracleWithoutWrites() {
        var datasource = new DriverManagerDataSource();
        datasource.setUrl(required("WAKA_DB_URL"));
        datasource.setUsername(required("WAKA_DB_USER"));
        datasource.setPassword(required("WAKA_DB_PASSWORD"));
        var jdbc = new JdbcTemplate(datasource);
        var repository = new JdbcFareScheduleRepository(jdbc);
        // Ne pas inclure l'exception JDBC dans le bilan : elle pourrait citer l'URL locale.
        com.waka.pricing.domain.FareSchedule schedule;
        try {
            schedule = repository.findByVersion("launch-v1");
        } catch (Exception ignored) {
            fail("MYSQL_PRICING_READ_FAILED");
            return;
        }
        assertEquals(PricingOracle.schedule(), schedule);
        assertEquals(19, schedule.bands().size());
        var engine = new PricingEngine();
        for (var row : PricingOracle.rows("07_oracles_repartitions.csv")) {
            var band = schedule.bands().stream().filter(b -> b.id().equals(row[1])).findFirst().orElseThrow();
            var distance = BigDecimal.valueOf(band.lowerMetres());
            boolean payerEligible = Boolean.parseBoolean(row[4]);
            boolean driverEligible = Boolean.parseBoolean(row[5]);
            var result = "VIP".equals(row[2])
                    ? engine.vip(schedule, distance, payerEligible, driverEligible)
                    : engine.shared(schedule, distance, Integer.parseInt(row[3]), payerEligible, driverEligible);
            assertEquals(Long.parseLong(row[12]), result.priceXaf(), row[0]);
            assertEquals(Long.parseLong(row[13]), result.commissionXaf(), row[0]);
            assertEquals(Long.parseLong(row[14]), result.driverXaf(), row[0]);
            assertEquals(Long.parseLong(row[15]), result.payerReferrerXaf(), row[0]);
            assertEquals(Long.parseLong(row[16]), result.driverReferrerXaf(), row[0]);
            assertEquals(Long.parseLong(row[17]), result.wakaBeforeCostsXaf(), row[0]);
            PricingEngineTest.assertConservation(result);
        }
        var unknown = assertThrows(PricingException.class,
                () -> repository.findByVersion("missing-version"));
        assertEquals(PricingException.Code.UNKNOWN_FARE_VERSION, unknown.code());
        assertEquals(PricingException.Code.UNKNOWN_FARE_VERSION, assertThrows(PricingException.class,
                () -> repository.findByVersion("' OR '1'='1")).code());
        assertEquals(PricingException.Code.UNKNOWN_FARE_VERSION, assertThrows(PricingException.class,
                () -> repository.findByVersion("LAUNCH-V1")).code());
    }

    /** V54: launch-v2 as read from MySQL is the founder's grid of 6 December 2026, figure by figure. */
    @Test
    void realMigratedMySqlHasTheFoundersThirtyKilometreGrid() {
        var datasource = new DriverManagerDataSource();
        datasource.setUrl(required("WAKA_DB_URL"));
        datasource.setUsername(required("WAKA_DB_USER"));
        datasource.setPassword(required("WAKA_DB_PASSWORD"));
        var repository = new JdbcFareScheduleRepository(new JdbcTemplate(datasource));
        com.waka.pricing.domain.FareSchedule schedule;
        try {
            schedule = repository.findByVersion("launch-v2");
        } catch (Exception ignored) {
            fail("MYSQL_PRICING_READ_FAILED");
            return;
        }
        assertEquals(PricingOracle.thirtyKmSchedule(), schedule);
        assertEquals(30, schedule.bands().size());
        assertEquals(30_000, schedule.lastMetre());
        var engine = new PricingEngine();
        for (var row : PricingOracle.rows("08_grille_30km_fondateur.csv")) {
            var distance = new BigDecimal(row[1]);
            var seat = engine.shared(schedule, distance, 1, true, true);
            assertEquals(row[0], seat.band().id());
            assertEquals(Long.parseLong(row[4]), seat.priceXaf(), row[0]);
            assertEquals(Long.parseLong(row[5]), seat.commissionXaf(), row[0]);
            var vip = engine.vip(schedule, distance, true, true);
            assertEquals(Long.parseLong(row[6]), vip.priceXaf(), row[0]);
            assertEquals(Long.parseLong(row[7]), vip.commissionXaf(), row[0]);
        }
        assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE, assertThrows(PricingException.class,
                () -> engine.shared(schedule, new BigDecimal("30001"), 1, false, false)).code());
        assertEquals(PricingOracle.schedule(), repository.findByVersion("launch-v1"), "launch-v1 is unchanged");
    }

    /** V83: launch-v4 as read from MySQL is the grid of 16 December 2026; the older grids have not moved. */
    @Test
    void realMigratedMySqlHasTheLatestGridAndKeepsTheOlderOnes() {
        var datasource = new DriverManagerDataSource();
        datasource.setUrl(required("WAKA_DB_URL"));
        datasource.setUsername(required("WAKA_DB_USER"));
        datasource.setPassword(required("WAKA_DB_PASSWORD"));
        var repository = new JdbcFareScheduleRepository(new JdbcTemplate(datasource));
        assertEquals(PricingOracle.driverEightyFivePercent(), repository.findByVersion("launch-v9"), "V113, 25 December 2026");
        assertEquals(PricingOracle.sharedSeatsPlusTwentyFive(), repository.findByVersion("launch-v8"), "launch-v8 is unchanged");
        assertEquals(PricingOracle.vipPlusTen(), repository.findByVersion("launch-v7"), "launch-v7 is unchanged");
        assertEquals(PricingOracle.sharedSeatsPlusTwenty(), repository.findByVersion("launch-v6"), "launch-v6 is unchanged");
        assertEquals(PricingOracle.cityBeyondThirtyKm(), repository.findByVersion("launch-v5"), "launch-v5 is unchanged");
        assertEquals(PricingOracle.vipCloseToYango(), repository.findByVersion("launch-v4"), "launch-v4 is unchanged");
        assertEquals(PricingOracle.belowYangoSchedule(), repository.findByVersion("launch-v3"), "launch-v3 is unchanged");
        assertEquals(PricingOracle.thirtyKmSchedule(), repository.findByVersion("launch-v2"), "launch-v2 is unchanged");
        assertEquals(PricingOracle.schedule(), repository.findByVersion("launch-v1"), "launch-v1 is unchanged");
    }

    /**
     * V113 where the founder had already chosen prices from the administration: the client keeps paying them, the driver gets his
     * 85 % on them, and « Revenir aux prix d'avant » never leads back to a grid with the former parts. The last part of the
     * migration is played on such choices, then undone.
     */
    @Test
    void thePricesChosenBeforeTheEightyFivePercentStayTheSameForTheClient() throws Exception {
        String script;
        try (var file = getClass().getResourceAsStream("/db/migration/V113__driver_eighty_five_percent.sql")) {
            script = new String(file.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8).replace("\r", "");
        }
        script = script.substring(script.indexOf("-- Les prix choisis depuis l'administration")).replaceAll("(?m)^--.*$", "");
        String sold = "essai-prix-choisis";
        try (var connection = java.sql.DriverManager.getConnection(required("WAKA_DB_URL"), required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"))) {
            connection.setAutoCommit(false);
            try (var statement = connection.createStatement()) {
                statement.executeUpdate("INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf) "
                        + "VALUES ('" + sold + "', 'XAF', 2, 5, 2)");
                statement.executeUpdate("INSERT INTO fare_band (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, "
                        + "vip_price_xaf, base_unit_price_xaf, base_vip_price_xaf, vip_rule_unit_price_xaf) SELECT '" + sold + "', band_code, lower_metres, "
                        + "upper_metres, upper_inclusive, unit_price_xaf + 20, vip_price_xaf + 100, base_unit_price_xaf, base_vip_price_xaf, "
                        + "base_unit_price_xaf FROM fare_band WHERE schedule_version = 'launch-v8'");
                String[][] choices = { { "a", "launch-v8", "launch-v7" }, { "b", sold, "launch-v8" }, { "c", sold, "launch-v7" } };
                for (String[] choice : choices) {
                    statement.executeUpdate("INSERT INTO fare_choice (gate_hash, version, previous_version, changed_at, changed_by) VALUES ('"
                            + choice[0].repeat(64) + "', '" + choice[1] + "', '" + choice[2] + "', UTC_TIMESTAMP(6), '" + java.util.UUID.randomUUID() + "')");
                }
                for (String order : script.split(";")) if (!order.isBlank()) statement.executeUpdate(order);
                String[] expected = { "launch-v9", sold + "-85", sold + "-85" };
                for (int i = 0; i < choices.length; i++) {
                    try (var row = statement.executeQuery("SELECT version, previous_version FROM fare_choice WHERE gate_hash='" + choices[i][0].repeat(64) + "'")) {
                        assertTrue(row.next());
                        assertEquals(List.of(expected[i], "launch-v9"), List.of(row.getString(1), row.getString(2)), choices[i][1]);
                    }
                }
                try (var row = statement.executeQuery("SELECT COUNT(*), SUM(n.unit_price_xaf = o.unit_price_xaf AND n.vip_price_xaf = o.vip_price_xaf "
                        + "AND n.base_unit_price_xaf = o.base_unit_price_xaf AND n.base_vip_price_xaf = o.base_vip_price_xaf "
                        + "AND n.vip_rule_unit_price_xaf = o.vip_rule_unit_price_xaf AND n.upper_metres = o.upper_metres AND n.upper_inclusive = o.upper_inclusive), "
                        + "MIN(s.commission_ceiling_percent), SUM(f.commission_ceiling_percent IS NULL) FROM fare_band n JOIN fare_band o "
                        + "ON o.schedule_version='" + sold + "' AND o.lower_metres=n.lower_metres JOIN fare_schedule s ON s.version=n.schedule_version "
                        + "JOIN fare_schedule f ON f.version=o.schedule_version WHERE n.schedule_version='" + sold + "-85'")) {
                    assertTrue(row.next());
                    assertEquals(List.of(58, 58, 15, 58), List.of(row.getInt(1), row.getInt(2), row.getInt(3), row.getInt(4)),
                            "the same 58 bands with the ceiling; the grid of the rides already ordered has none");
                }
            } finally {
                connection.rollback();
            }
        }
    }

    /** V113: the database itself refuses a ceiling that is not a percentage; nothing stays. */
    @Test
    void theDatabaseRefusesACeilingThatIsNotAPercentage() throws Exception {
        try (var connection = java.sql.DriverManager.getConnection(required("WAKA_DB_URL"), required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"))) {
            connection.setAutoCommit(false);
            try (var statement = connection.prepareStatement("INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, "
                    + "seat_driver_referral_xaf, commission_ceiling_percent) VALUES ('essai-plafond', 'XAF', 2, 5, 2, ?)")) {
                for (int wrong : new int[] { 0, -5, 101 }) {
                    statement.setInt(1, wrong);
                    assertThrows(java.sql.SQLException.class, statement::executeUpdate, "" + wrong);
                }
                statement.setInt(1, 15);
                assertEquals(1, statement.executeUpdate());
            } finally {
                connection.rollback();
            }
        }
    }

    /** V97: the database itself refuses a VIP base that is not an even rise of a written VIP; nothing stays. */
    @Test
    void theDatabaseRefusesAVipBaseThatIsNotAnEvenRiseAndKeepsNothing() throws Exception {
        String insert = "INSERT INTO fare_band (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, "
                + "unit_price_xaf, vip_price_xaf, base_unit_price_xaf, base_vip_price_xaf) VALUES ('launch-v7', ?, ?, 59900, 0, 380, ?, 320, ?)";
        try (var connection = java.sql.DriverManager.getConnection(required("WAKA_DB_URL"), required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"))) {
            connection.setAutoCommit(false);
            try {
                Object[][] bad = { { 1055, 950 }, { 950, 1060 }, { 1050, 0 }, { 1050, -50 } };
                for (Object[] row : bad) {
                    try (var statement = connection.prepareStatement(insert)) {
                        statement.setString(1, "B98");
                        statement.setInt(2, 59800);
                        statement.setObject(3, row[0]);
                        statement.setInt(4, (Integer) row[1]);
                        assertThrows(java.sql.SQLException.class, statement::executeUpdate, java.util.Arrays.toString(row));
                    }
                }
                // A VIP base without a written VIP (and without a seat base, so that only this check can refuse it).
                try (var statement = connection.prepareStatement("INSERT INTO fare_band (schedule_version, band_code, lower_metres, "
                        + "upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf, base_vip_price_xaf) "
                        + "VALUES ('launch-v7', 'B98', 59800, 59900, 0, 380, NULL, NULL, 950)")) {
                    assertThrows(java.sql.SQLException.class, statement::executeUpdate, "no written VIP");
                }
                try (var statement = connection.prepareStatement(insert)) {
                    statement.setString(1, "B99");
                    statement.setInt(2, 59810);
                    statement.setInt(3, 1050);
                    statement.setInt(4, 950);
                    assertEquals(1, statement.executeUpdate(), "an even VIP rise is accepted");
                }
            } finally {
                connection.rollback();
            }
            try (var statement = connection.prepareStatement(
                    "SELECT COUNT(*) FROM fare_band WHERE schedule_version='launch-v7' AND band_code IN ('B98', 'B99')");
                    var rows = statement.executeQuery()) {
                rows.next();
                assertEquals(0, rows.getInt(1), "nothing stays");
            }
        }
    }

    /**
     * V96: the database itself refuses a base that is not an even rise of a band with a written VIP, whatever writes it.
     * Every try runs in one transaction rolled back at the end: nothing stays.
     */
    @Test
    void theDatabaseRefusesABaseThatIsNotAnEvenRiseAndKeepsNothing() throws Exception {
        String insert = "INSERT INTO fare_band (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, "
                + "unit_price_xaf, vip_price_xaf, base_unit_price_xaf) VALUES ('launch-v6', ?, ?, 59900, 0, ?, ?, ?)";
        try (var connection = java.sql.DriverManager.getConnection(required("WAKA_DB_URL"), required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"))) {
            connection.setAutoCommit(false);
            try {
                Object[][] bad = { { 385, 950, 320 }, { 380, 950, 390 }, { 380, 950, 0 }, { 380, null, 320 } };
                for (Object[] row : bad) {
                    try (var statement = connection.prepareStatement(insert)) {
                        statement.setString(1, "B98");
                        statement.setInt(2, 59800);
                        statement.setInt(3, (Integer) row[0]);
                        statement.setObject(4, row[1]);
                        statement.setInt(5, (Integer) row[2]);
                        assertThrows(java.sql.SQLException.class, statement::executeUpdate, java.util.Arrays.toString(row));
                    }
                }
                try (var statement = connection.prepareStatement(insert)) {
                    statement.setString(1, "B99");
                    statement.setInt(2, 59810);
                    statement.setInt(3, 380);
                    statement.setInt(4, 950);
                    statement.setInt(5, 320);
                    assertEquals(1, statement.executeUpdate(), "an even rise with a written VIP is accepted");
                }
            } finally {
                connection.rollback();
            }
            try (var statement = connection.prepareStatement(
                    "SELECT COUNT(*) FROM fare_band WHERE schedule_version='launch-v6' AND band_code IN ('B98', 'B99')");
                    var rows = statement.executeQuery()) {
                rows.next();
                assertEquals(0, rows.getInt(1), "nothing stays");
            }
        }
    }

    private static String required(String key) {
        var value = System.getenv(key);
        if (value == null || value.isBlank()) { throw new IllegalStateException("MISSING_MYSQL_TEST_ENV"); }
        return value;
    }
}
