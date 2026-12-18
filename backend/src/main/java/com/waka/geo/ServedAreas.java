package com.waka.geo;

import java.math.BigDecimal;
import java.util.List;

/**
 * Where rides are taken. Cameroon, every city (founder, 11 December 2026), and since 18 December 2026 the Nord in France
 * (founder: « rends la utilisable ici », « en tout cas dans ma région du nord », and in the form « ouimoon.com pour tous »).
 * A ride starts and ends in the same region: no trip joins Cameroon and France.
 */
public final class ServedAreas implements ServiceArea {
    public enum Region { CAMEROON, NORD }

    /**
     * The Nord (département 59), as the circles of its towns: the metropolis of Lille, the coast of Dunkerque, the Flanders,
     * Douai, Valenciennes, Cambrai and the Sambre-Avesnois. Each circle meets the next, so a trip inside the Nord is never cut;
     * the edges reach a few kilometres beyond it (Pas-de-Calais, Belgium), which is accepted.
     */
    public static final CircleServiceArea NORD = new CircleServiceArea(List.of(
            city("LILLE", "50.6292", "3.0573", 30_000),
            city("DUNKERQUE", "51.0344", "2.3768", 25_000),
            city("HAZEBROUCK", "50.7237", "2.5390", 20_000),
            city("DOUAI", "50.3703", "3.0794", 20_000),
            city("VALENCIENNES", "50.3570", "3.5235", 22_000),
            city("CAMBRAI", "50.1759", "3.2346", 20_000),
            city("MAUBEUGE", "50.2775", "3.9727", 20_000),
            city("AVESNES", "50.1236", "3.9278", 20_000)));

    public static final ServedAreas LAUNCH = new ServedAreas(CountryServiceArea.CAMEROON, NORD);

    private final ServiceArea cameroon, nord;

    ServedAreas(ServiceArea cameroon, ServiceArea nord) {
        if (cameroon == null || nord == null) throw new IllegalArgumentException("NO_AREA");
        this.cameroon = cameroon;
        this.nord = nord;
    }

    /** The region of a point, or null when no ride is taken there. */
    public Region region(GeoPoint point) {
        if (point == null) return null;
        if (cameroon.covers(point)) return Region.CAMEROON;
        if (nord.covers(point)) return Region.NORD;
        return null;
    }

    @Override public boolean covers(GeoPoint point) { return region(point) != null; }

    /** Both points served, and in the same region. */
    @Override public boolean joins(GeoPoint origin, GeoPoint destination) {
        Region from = region(origin);
        return from != null && from == region(destination);
    }

    private static CircleServiceArea.City city(String code, String lat, String lng, int radiusMetres) {
        return new CircleServiceArea.City(code, new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)), radiusMetres);
    }
}
