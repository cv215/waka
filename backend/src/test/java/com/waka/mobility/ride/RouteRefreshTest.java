package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import java.math.BigDecimal;
import java.time.Instant;
import org.junit.jupiter.api.Test;

/**
 * Cost audit of 11 December 2026 (founder: « Réduire les appels »): a drawn route is kept five minutes, then only
 * while the car stays within 300 m of where it started; a car waiting at a pickup costs no new maps call.
 */
class RouteRefreshTest {
    private static GeoPoint at(String lat, String lon) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lon)); }
    private static final Instant DRAWN = Instant.parse("2026-12-11T10:00:00Z");
    private static final GeoPoint START = at("3.848", "11.502");

    @Test void withinFiveMinutesTheRouteIsKeptWhereverTheCarIs() {
        assertTrue(PersistentRideService.fresh(DRAWN, START, at("3.900", "11.502"), DRAWN.plusSeconds(299)));
    }

    @Test void afterFiveMinutesOnlyACarThatMovedLessThan300MetresKeepsIt() {
        Instant later = DRAWN.plusSeconds(301);
        assertTrue(PersistentRideService.fresh(DRAWN, START, START, later), "waiting at the pickup: no new call");
        assertTrue(PersistentRideService.fresh(DRAWN, START, at("3.850", "11.502"), later), "about 220 m: still kept");
        assertFalse(PersistentRideService.fresh(DRAWN, START, at("3.851", "11.502"), later), "about 330 m: asked again");
        assertFalse(PersistentRideService.fresh(DRAWN, null, START, later), "unknown start: asked again");
    }

    /** Founder, 15 December 2026 (« Guidage dans Ouimoon »): no call for a driver on his road, a new road for one who left it. */
    @Test void theGuidedRoadIsAskedAgainOnlyWhenTheDriverLeftIt() {
        GeoPoint end = at("3.890", "11.502");
        String road = com.waka.geo.Polylines.encode(java.util.List.of(START, end));
        GeoPoint halfway = at("3.870", "11.5025"), away = at("3.870", "11.506");
        assertTrue(PersistentRideService.keepPlan(DRAWN, START, road, halfway, DRAWN.plusSeconds(900), true), "on his road: kept, however far he went");
        assertFalse(PersistentRideService.keepPlan(DRAWN, START, road, halfway, DRAWN.plusSeconds(1_900), true), "half an hour later: asked again");
        assertTrue(PersistentRideService.keepPlan(DRAWN, START, road, away, DRAWN.plusSeconds(50), true), "never twice within a minute");
        assertFalse(PersistentRideService.keepPlan(DRAWN, START, road, away, DRAWN.plusSeconds(61), true), "about 440 m away: a new road");
        assertTrue(PersistentRideService.keepPlan(DRAWN, START, road, away, DRAWN.plusSeconds(61), false), "the allowance is kept for the prices");
        assertFalse(PersistentRideService.keepPlan(DRAWN, START, road, away, DRAWN.plusSeconds(301), false), "then as before: every five minutes");
        assertEquals(440, com.waka.geo.Polylines.metresTo(road, away), 10);
        assertEquals(Double.MAX_VALUE, com.waka.geo.Polylines.metresTo("\u0001", away));
    }
}
