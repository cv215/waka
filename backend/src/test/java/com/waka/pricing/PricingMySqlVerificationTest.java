package com.waka.pricing;

import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import static org.junit.jupiter.api.Assertions.*;

/** Vraie BD, en lecture seule ; les migrations sont executees SEPAREMENT par le coordinateur. */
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
        assertEquals(PricingOracle.cityBeyondThirtyKm(), repository.findByVersion("launch-v5"), "V93, 19 December 2026");
        assertEquals(PricingOracle.vipCloseToYango(), repository.findByVersion("launch-v4"), "launch-v4 is unchanged");
        assertEquals(PricingOracle.belowYangoSchedule(), repository.findByVersion("launch-v3"), "launch-v3 is unchanged");
        assertEquals(PricingOracle.thirtyKmSchedule(), repository.findByVersion("launch-v2"), "launch-v2 is unchanged");
        assertEquals(PricingOracle.schedule(), repository.findByVersion("launch-v1"), "launch-v1 is unchanged");
    }

    private static String required(String key) {
        var value = System.getenv(key);
        if (value == null || value.isBlank()) { throw new IllegalStateException("MISSING_MYSQL_TEST_ENV"); }
        return value;
    }
}
