package com.waka.geo;

import java.math.BigDecimal;
import java.util.List;
import java.util.function.BooleanSupplier;

/**
 * Where rides are taken. Cameroon, every city (founder, 11 December 2026), and since 18 December 2026 the Nord in France
 * (founder: « rends la utilisable ici », « en tout cas dans ma région du nord », and in the form « ouimoon.com pour tous »).
 * A ride starts and ends in the same region: no trip joins Cameroon and France.
 * <p>
 * Founder, 20 December 2026: « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi de
 * fermer cette possibilité moi meme depuis mon poste admin ». While he keeps it open (read again at each call), mainland
 * France is served as the Nord is, and a trip may join the Nord to the rest of France; closed, the Nord alone.
 */
public final class ServedAreas implements ServiceArea {
    public enum Region { CAMEROON, NORD, FRANCE }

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

    /** Mainland France (Natural Earth 1:10m, public domain), served only while the founder keeps it open. */
    public static final CountryServiceArea FRANCE = CountryServiceArea.load("/geo/france-frontiere.txt");

    /** Cameroon and the Nord, France closed: the areas before the founder's switch. */
    public static final ServedAreas LAUNCH = new ServedAreas(() -> false);

    private final ServiceArea cameroon, nord, france;
    private final BooleanSupplier franceOpen;
    private final ServiceArea frenchSide = this::french;

    /** Cameroon, the Nord, and mainland France while {@code franceOpen} says so (asked again at each call). */
    public ServedAreas(BooleanSupplier franceOpen) { this(CountryServiceArea.CAMEROON, NORD, FRANCE, franceOpen); }

    ServedAreas(ServiceArea cameroon, ServiceArea nord, ServiceArea france, BooleanSupplier franceOpen) {
        if (cameroon == null || nord == null || france == null || franceOpen == null) throw new IllegalArgumentException("NO_AREA");
        this.cameroon = cameroon;
        this.nord = nord;
        this.france = france;
        this.franceOpen = franceOpen;
    }

    /** The region of a point, or null when no ride is taken there. */
    public Region region(GeoPoint point) {
        if (point == null) return null;
        if (cameroon.covers(point)) return Region.CAMEROON;
        if (nord.covers(point)) return Region.NORD;
        if (franceOpen.getAsBoolean() && france.covers(point)) return Region.FRANCE;
        return null;
    }

    @Override public boolean covers(GeoPoint point) { return region(point) != null; }

    /** Both points served, and in the same region; the Nord and the rest of France make one while France is open. */
    @Override public boolean joins(GeoPoint origin, GeoPoint destination) {
        Region from = region(origin), to = region(destination);
        if (from == null || to == null) return false;
        return from == to || (from != Region.CAMEROON && to != Region.CAMEROON);
    }

    /** The served part of France now: the Nord, and the rest while it is open. For the French State's address search. */
    public ServiceArea frenchSide() { return frenchSide; }

    private boolean french(GeoPoint point) {
        Region region = region(point);
        return region == Region.NORD || region == Region.FRANCE;
    }

    /** In the Nord or in mainland France, whether open or not: the language of a search, a road report. */
    public static boolean inFrance(GeoPoint point) { return point != null && (NORD.covers(point) || FRANCE.covers(point)); }

    /** Where a ride could ever be taken (Cameroon, the Nord, mainland France): the point that steers a search. */
    public static boolean servable(GeoPoint point) { return point != null && (CountryServiceArea.CAMEROON.covers(point) || inFrance(point)); }

    private static CircleServiceArea.City city(String code, String lat, String lng, int radiusMetres) {
        return new CircleServiceArea.City(code, new GeoPoint(new BigDecimal(lat), new BigDecimal(lng)), radiusMetres);
    }
}
