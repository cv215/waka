package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Founder, 19 December 2026 (« Notre moteur, prix inchangés »): the measures of the maps service, the shapes of our engine. */
class DrawnByOurEngineTest {
    private static final GeoPoint A = new GeoPoint(new BigDecimal("3.866700"), new BigDecimal("11.516700")),
            B = new GeoPoint(new BigDecimal("3.889000"), new BigDecimal("11.506000"));
    private static final String THEIRS = Polylines.encode(List.of(A, new GeoPoint(new BigDecimal("3.900000"), new BigDecimal("11.500000")), B)),
            OURS = Polylines.encode(List.of(A, B));

    /** A maps service that measures and draws its own shapes, which must never reach a map. */
    private static final class Service implements RoadProvider {
        boolean spare;
        @Override public BigDecimal roadDistanceMetres(GeoPoint o, GeoPoint d) { return BigDecimal.valueOf(4_520); }
        @Override public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) { return 312; }
        @Override public RoadRoute roadRoute(GeoPoint o, GeoPoint d) { return new RoadRoute(BigDecimal.valueOf(4_520), THEIRS, 540); }
        @Override public Road road(GeoPoint from, GeoPoint to) { return new Road(4_520, 540, THEIRS); }
        @Override public String encodedPath(List<GeoPoint> stops) { return THEIRS; }
        @Override public boolean spare() { return spare; }
    }

    private final List<List<GeoPoint>> asked = new ArrayList<>();
    private volatile boolean down;
    private final RoutePathProvider engine = stops -> {
        asked.add(stops);
        if (down) throw new RouteDistanceProvider.RouteUnavailableException();
        return OURS;
    };

    @Test void theSameMeasuresAndPricesOurShapes() throws Exception {
        Service service = new Service();
        DrawnByOurEngine roads = new DrawnByOurEngine(service, engine);
        assertSame(service, roads.measures());
        assertEquals(BigDecimal.valueOf(4_520), roads.roadDistanceMetres(A, B), "the price's length is unchanged");
        assertEquals(312, roads.pickupSeconds(A, B), "the pickup time is unchanged");
        var route = roads.roadRoute(A, B);
        assertEquals(BigDecimal.valueOf(4_520), route.metres());
        assertEquals(540, route.seconds());
        assertEquals(OURS, route.path(), "the quote's line is ours");
        var road = roads.road(A, B);
        assertEquals(4_520, road.metres());
        assertEquals(540, road.seconds());
        assertEquals(OURS, road.path(), "a voyage's road is ours");
        assertEquals(OURS, roads.encodedPath(List.of(A, B)), "the driver's way on the client's map is ours");
        assertEquals(List.of(List.of(A, B), List.of(A, B), List.of(A, B)), asked);
        assertTrue(roads.spare(), "drawing again never takes from the service's allowance");
        assertFalse(service.spare);
    }

    @Test void ourEngineDownIsNoLineNeverARefusedPrice() throws Exception {
        down = true;
        DrawnByOurEngine roads = new DrawnByOurEngine(new Service(), engine);
        var route = roads.roadRoute(A, B);
        assertEquals(BigDecimal.valueOf(4_520), route.metres(), "the price is still given");
        assertNull(route.path(), "without our engine, no line: never the service's");
        assertNull(roads.road(A, B).path());
    }
}
