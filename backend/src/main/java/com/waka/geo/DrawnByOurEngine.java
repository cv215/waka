package com.waka.geo;

import java.math.BigDecimal;
import java.util.List;
import java.util.Objects;

/**
 * Founder, 19 December 2026 (« Notre moteur, prix inchangés »): every map is MapLibre now, on which neither Google's roads
 * (its terms, 3.2.3) nor, to be safe, Mapbox's may be drawn. The lengths and times stay those of the maps service in use
 * (the prices, the pickup times: unchanged); the shapes shown come from our own engine. A shape our engine cannot give is
 * no line at all, never a price refused.
 */
public final class DrawnByOurEngine implements RoadProvider {
    private final RoadProvider measures;
    private final RoutePathProvider drawing;

    public DrawnByOurEngine(RoadProvider measures, RoutePathProvider drawing) {
        this.measures = Objects.requireNonNull(measures);
        this.drawing = Objects.requireNonNull(drawing);
    }

    /** The service that measures, for what depends on it (its own pickup limit). */
    public RoadProvider measures() { return measures; }

    @Override
    public BigDecimal roadDistanceMetres(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        return measures.roadDistanceMetres(origin, destination);
    }

    @Override
    public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) throws RouteUnavailableException {
        return measures.pickupSeconds(driver, pickup);
    }

    @Override
    public RoadRoute roadRoute(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        RoadRoute measured = measures.roadRoute(origin, destination);
        return measured == null ? null : new RoadRoute(measured.metres(), shape(List.of(origin, destination)), measured.seconds());
    }

    @Override
    public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
        Road measured = measures.road(from, to);
        return measured == null ? null : new Road(measured.metres(), measured.seconds(), shape(List.of(from, to)));
    }

    @Override
    public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException { return drawing.encodedPath(stops); }

    /** Drawing again costs what our engine costs (nothing), never the measuring service's allowance. */
    @Override
    public boolean spare() { return drawing.spare(); }

    private String shape(List<GeoPoint> stops) {
        try {
            return drawing.encodedPath(stops);
        } catch (RouteUnavailableException | RuntimeException none) {
            return null;
        }
    }
}
