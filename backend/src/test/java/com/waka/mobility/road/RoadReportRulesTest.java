package com.waka.mobility.road;

import com.waka.geo.GeoPoint;
import java.math.BigDecimal;
import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.Random;
import java.util.Set;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Founder, 10 December 2026: the fixed rules of road reports, without a database. */
class RoadReportRulesTest {
    @Test void kindsLifetimesAndThresholdsAreTheFoundersOnes() {
        assertEquals(Set.of("traffic", "accident", "check", "camera"), PersistentRoadReportService.KINDS);
        assertEquals(Map.of("traffic", Duration.ofMinutes(30), "accident", Duration.ofMinutes(60), "check", Duration.ofMinutes(60),
                "camera", Duration.ofMinutes(180)), PersistentRoadReportService.LIFETIMES);
        assertEquals(500, PersistentRoadReportService.SAME_PLACE_METRES);
        assertEquals(15_000, PersistentRoadReportService.AROUND_METRES);
        assertEquals(2, PersistentRoadReportService.CONFIRMED);
        assertEquals(2, PersistentRoadReportService.GONE_TO_END);
        assertEquals(12, PersistentRoadReportService.REPORTS_PER_HOUR);
        assertEquals(100, PersistentRoadReportService.LISTED);
    }

    @Test void distancesAreMetresOnTheSphere() {
        // One thousandth of a degree of latitude is about 111 m everywhere.
        assertEquals(111.2, PersistentRoadReportService.metres(3.848, 11.502, 3.849, 11.502), 0.2);
        assertEquals(0, PersistentRoadReportService.metres(3.848, 11.502, 3.848, 11.502), 1e-9);
        // Yaounde to Douala centres, about 194 km as the crow flies.
        assertEquals(194_000, PersistentRoadReportService.metres(3.848, 11.502, 4.051, 9.768), 2_000);
    }

    @Test void theSearchBoxNeverMissesAPointWithinTheDistance() {
        Random random = new Random(10);
        for (int i = 0; i < 20_000; i++) {
            double lat = 1.5 + random.nextDouble() * 11.7, lng = 8.3 + random.nextDouble() * 8.0;
            double metres = random.nextBoolean() ? 500 : 15_000;
            double bearing = random.nextDouble() * 2 * Math.PI, distance = random.nextDouble() * metres;
            double pLat = lat + distance * Math.cos(bearing) / 111_320.0;
            double pLng = lng + distance * Math.sin(bearing) / (111_320.0 * Math.cos(Math.toRadians(lat)));
            if (PersistentRoadReportService.metres(lat, lng, pLat, pLng) > metres) continue;
            double[] box = PersistentRoadReportService.box(lat, lng, metres);
            assertTrue(pLat >= box[0] && pLat <= box[1] && pLng >= box[2] && pLng <= box[3], "a near point is inside the box");
        }
    }

    @Test void returnedPositionsAreRoundedToAbout11Metres() {
        assertEquals(3.8481, PersistentRoadReportService.rounded(new BigDecimal("3.848149")));
        assertEquals(3.8482, PersistentRoadReportService.rounded(new BigDecimal("3.84815")));
        assertEquals(11.5, PersistentRoadReportService.rounded(new BigDecimal("11.5")));
    }

    @Test void onlyPointsInsideTheServedRegionsAreAccepted() {
        PersistentRoadReportService.requireServed(point("3.848", "11.502"));
        PersistentRoadReportService.requireServed(point("10.591", "14.316"));
        PersistentRoadReportService.requireServed(point("50.6292", "3.0573")); // Lille, 18 December 2026
        PersistentRoadReportService.requireServed(point("51.0344", "2.3768")); // Dunkerque
        // 20 December 2026: all of mainland France may be opened by the founder; a report there is kept either way.
        PersistentRoadReportService.requireServed(point("48.8566", "2.3522")); // Paris
        PersistentRoadReportService.requireServed(point("49.8941", "2.2958")); // Amiens
        PersistentRoadReportService.requireServed(point("45.7640", "4.8357")); // Lyon
        for (GeoPoint outside : new GeoPoint[] { point("6.5244", "3.3792"), point("0", "0"),
                point("1.4", "11"), point("13.3", "14"), point("5", "8.2"), point("5", "16.4"),
                point("50.8503", "4.3517"), point("41.3874", "2.1686"), null }) {
            var refusal = assertThrows(RoadReportException.class, () -> PersistentRoadReportService.requireServed(outside));
            assertEquals(RoadReportException.Code.INVALID_REQUEST, refusal.code());
        }
    }

    @Test void theWaitAfterTheLimitIsInWholeSecondsAndAtLeastOne() {
        Instant now = Instant.parse("2026-12-10T10:00:00Z");
        assertEquals(1200, PersistentRoadReportService.retryAfter(now.plusSeconds(1200), now));
        assertEquals(1, PersistentRoadReportService.retryAfter(now.plusMillis(1), now));
        assertEquals(1, PersistentRoadReportService.retryAfter(now.minusSeconds(5), now));
        assertEquals(2, PersistentRoadReportService.retryAfter(now.plusMillis(1001), now));
    }

    @Test void theViewNeverPrintsItsContent() {
        var view = new PersistentRoadReportService.ReportView(java.util.UUID.randomUUID(), "camera", 3.8481, 11.5021, false, 1, Instant.EPOCH, true);
        assertEquals("ReportView[REDACTED]", view.toString());
    }

    private static GeoPoint point(String lat, String lng) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)); }
}
