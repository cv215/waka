package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;

/** Founder, 20 December 2026 (« chauffeur compris aussi »): the server follows each public's map at each call. */
class MapsRouterTest {
    private static final GeoPoint A = new GeoPoint(new BigDecimal("4.05"), new BigDecimal("9.70")), B = new GeoPoint(new BigDecimal("4.03"), new BigDecimal("9.695"));
    private final Map<MapsChoice.Audience, MapProvider> chosen = new EnumMap<>(Map.of(MapsChoice.Audience.PASSENGERS, MapProvider.GOOGLE,
            MapsChoice.Audience.DRIVERS, MapProvider.GOOGLE));
    private final Fake google = new Fake(2874), ours = new Fake(3215);

    private MapsRouter router(RoadProvider google, RoadProvider ours) { return new MapsRouter(chosen::get, google, ours, () -> ours != null); }

    @Test void followsTheChoiceAtEachCall() throws Exception {
        RoadProvider passengers = router(google, ours).measuring(MapsChoice.Audience.PASSENGERS);
        assertEquals(new BigDecimal(2874), passengers.roadRoute(A, B).metres());
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        assertEquals(new BigDecimal(3215), passengers.roadRoute(A, B).metres());
        assertEquals(321, passengers.pickupSeconds(A, B));
        assertEquals("path3215", passengers.encodedPath(List.of(A, B)));
        assertEquals(1, google.calls.get());
        assertEquals(3, ours.calls.get());
    }

    @Test void theSwitchSaysWhichServiceMeasures() {
        var passengers = (MapsRouter.Switched) router(google, ours).measuring(MapsChoice.Audience.PASSENGERS);
        assertEquals(MapProvider.GOOGLE, passengers.pick().provider());
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        assertEquals(MapProvider.OUIMOON, passengers.pick().provider());
        assertEquals(ours, passengers.pick().roads());
    }

    @Test void aMissingServiceFallsBackToTheOther() throws Exception {
        assertEquals(new BigDecimal(3215), router(null, ours).measuring(MapsChoice.Audience.PASSENGERS).roadRoute(A, B).metres());
        chosen.put(MapsChoice.Audience.DRIVERS, MapProvider.OUIMOON);
        var drivers = (MapsRouter.Switched) router(google, null).measuring(MapsChoice.Audience.DRIVERS);
        assertEquals(new BigDecimal(2874), drivers.roadRoute(A, B).metres());
        assertEquals(MapProvider.GOOGLE, drivers.pick().provider(), "the service that really measures");
    }

    @Test void ourEngineDownMeansNoGoogleCall() {
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        ours.down = true;
        RoadProvider passengers = router(google, ours).measuring(MapsChoice.Audience.PASSENGERS);
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> passengers.roadRoute(A, B));
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> passengers.pickupSeconds(A, B));
        assertEquals(0, google.calls.get(), "never a Google call behind the founder's back");
    }

    @Test void apartAndPickupFollowTheTwoChoices() {
        var router = router(google, ours);
        assertFalse(router.driverRoadsApart());
        assertEquals(600, router.maxPickupSeconds());
        chosen.put(MapsChoice.Audience.DRIVERS, MapProvider.OUIMOON);
        assertTrue(router.driverRoadsApart());
        assertEquals(MapsRouter.MAX_PICKUP_SECONDS_OURS, router.maxPickupSeconds());
        assertEquals(MapsRouter.MAX_PICKUP_SECONDS_GOOGLE, MapsRouter.MAX_PICKUP_SECONDS_OURS, "our times follow Google's now: the same 10 minutes");
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        assertFalse(router.driverRoadsApart());
        assertFalse(router(google, null).driverRoadsApart(), "one service only: never apart");
        assertEquals(600, router(google, null).maxPickupSeconds());
    }

    @Test void drawingFollowsTheScreen() throws Exception {
        var router = router(google, ours);
        assertEquals("path2874", router.drawingFor(MapProvider.GOOGLE).encodedPath(List.of(A, B)));
        assertEquals("path3215", router.drawingFor(MapProvider.OUIMOON).encodedPath(List.of(A, B)));
        assertNull(router(google, null).drawingFor(MapProvider.OUIMOON).encodedPath(List.of(A, B)), "Google's line never goes to our map");
        assertEquals(1, google.calls.get());
        assertEquals("path3215", router(null, ours).drawingFor(MapProvider.GOOGLE).encodedPath(List.of(A, B)));
    }

    @Test void anOldAppGetsOurLinesOnly() throws Exception {
        RoutePathProvider screen = router(google, ours).drawingForTheScreen();
        assertEquals("path3215", screen.encodedPath(List.of(A, B)), "no header: our map, our line");
        assertEquals(0, google.calls.get());
        assertEquals("path2874", MapScreen.showing(MapProvider.GOOGLE, () -> {
            try { return screen.encodedPath(List.of(A, B)); } catch (RouteDistanceProvider.RouteUnavailableException e) { throw new IllegalStateException(e); }
        }));
        assertNull(router(google, null).drawingForTheScreen().encodedPath(List.of(A, B)));
        assertEquals(new RoutePathProvider.Road(3215, 100, "path3215"), screen.road(A, B));
    }

    @Test void sparesAsTheServiceInUse() {
        google.spare = false;
        var passengers = router(google, ours).measuring(MapsChoice.Audience.PASSENGERS);
        assertFalse(passengers.spare());
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        assertTrue(passengers.spare());
    }

    @Test void tellsWhatIsThere() {
        assertTrue(router(google, ours).googleConfigured());
        assertFalse(router(null, ours).googleConfigured());
        assertTrue(router(google, ours).oursAnswers());
        assertFalse(router(google, null).oursAnswers());
        assertEquals(MapProvider.GOOGLE, router(google, ours).provider(MapsChoice.Audience.DRIVERS));
    }

    @Test void oneServiceAtLeast() {
        assertEquals("MAPS_SERVICE_REQUIRED", assertThrows(IllegalArgumentException.class, () -> router(null, null)).getMessage());
    }

    private static final class Fake implements RoadProvider {
        final AtomicInteger calls = new AtomicInteger();
        final long metres;
        volatile boolean down, spare = true;
        Fake(long metres) { this.metres = metres; }
        private void call() throws RouteUnavailableException { calls.incrementAndGet(); if (down) throw new RouteUnavailableException(); }
        @Override public BigDecimal roadDistanceMetres(GeoPoint from, GeoPoint to) throws RouteUnavailableException { call(); return BigDecimal.valueOf(metres); }
        @Override public RoadRoute roadRoute(GeoPoint from, GeoPoint to) throws RouteUnavailableException { call(); return new RoadRoute(BigDecimal.valueOf(metres), "path" + metres, 100); }
        @Override public Integer pickupSeconds(GeoPoint from, GeoPoint to) throws RouteUnavailableException { call(); return (int) (metres / 10); }
        @Override public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException { call(); return "path" + metres; }
        @Override public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException { call(); return new Road(metres, 100, "path" + metres); }
        @Override public boolean spare() { return spare; }
    }
}
