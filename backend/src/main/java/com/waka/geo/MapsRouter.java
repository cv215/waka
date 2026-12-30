package com.waka.geo;

import java.math.BigDecimal;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.function.BooleanSupplier;
import java.util.function.Function;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris
 * aussi »): which maps service answers, chosen again at each call. The passengers' map measures the prices; the drivers'
 * map measures the pickups, the proposals and the drivers' roads. A line is drawn for the map the screen shows: Google's
 * only for a Google map (its terms), ours for any other. A service that is not configured is replaced by the other; a
 * service that fails is never replaced behind the founder's back: the call is "unavailable".
 */
public final class MapsRouter {
    /** The usual longest road time to a client, with Google's times. */
    public static final int MAX_PICKUP_SECONDS_GOOGLE = 600;
    /**
     * With our engine's times, doubled to follow Google's after the measure of 100 trips (founder, 20 December 2026,
     * « Corriger puis mettre en ligne »): the same 10 minutes, so the same drivers stay within reach.
     */
    public static final int MAX_PICKUP_SECONDS_OURS = MAX_PICKUP_SECONDS_GOOGLE;

    /** The service that answers a public now, and which map it is. */
    public record Pick(MapProvider provider, RoadProvider roads) { }

    /** A public's roads, following its map at each call; {@link #pick()} says which service answers now. */
    public interface Switched extends RoadProvider {
        Pick pick();
    }

    private static final RoutePathProvider NOTHING_DRAWN = stops -> null;

    private final Function<MapsChoice.Audience, MapProvider> choice;
    private final RoadProvider google, ours;
    private final BooleanSupplier oursAnswers;
    private final Map<MapsChoice.Audience, Switched> views = new EnumMap<>(MapsChoice.Audience.class);

    public MapsRouter(MapsChoice choice, RoadProvider google, ValhallaRoads ours) {
        this(Objects.requireNonNull(choice)::of, google, ours, ours == null ? () -> false : ours::answers);
    }

    /** {@code google} or {@code ours} may be null (not configured), not both. */
    public MapsRouter(Function<MapsChoice.Audience, MapProvider> choice, RoadProvider google, RoadProvider ours, BooleanSupplier oursAnswers) {
        if (google == null && ours == null) throw new IllegalArgumentException("MAPS_SERVICE_REQUIRED");
        this.choice = Objects.requireNonNull(choice);
        this.google = google;
        this.ours = ours;
        this.oursAnswers = Objects.requireNonNull(oursAnswers);
        for (MapsChoice.Audience audience : MapsChoice.Audience.values()) views.put(audience, new View(audience));
    }

    /** The map the founder chose for this public. */
    public MapProvider provider(MapsChoice.Audience audience) { return choice.apply(audience); }

    /** The service that answers this public now: the one chosen, or the other when the chosen one is not configured. */
    public Pick pick(MapsChoice.Audience audience) {
        if (provider(audience) == MapProvider.OUIMOON) return ours != null ? new Pick(MapProvider.OUIMOON, ours) : new Pick(MapProvider.GOOGLE, google);
        return google != null ? new Pick(MapProvider.GOOGLE, google) : new Pick(MapProvider.OUIMOON, ours);
    }

    /** This public's roads, chosen again at each call. */
    public RoadProvider measuring(MapsChoice.Audience audience) { return views.get(Objects.requireNonNull(audience)); }

    /** Lines for a screen that shows this map: Google's only for Google's map; for ours, our engine's or none. */
    public RoutePathProvider drawingFor(MapProvider screen) {
        if (screen == MapProvider.GOOGLE) return google != null ? google : ours;
        return ours != null ? ours : NOTHING_DRAWN;
    }

    /** Lines for the screen of the current request ({@link MapScreen}): the request decides at each call. */
    public RoutePathProvider drawingForTheScreen() { return forTheScreen; }

    private final RoutePathProvider forTheScreen = new RoutePathProvider() {
        @Override public Tour tour(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
            return drawingFor(MapScreen.current()).tour(stops);
        }
        @Override public String encodedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
            return drawingFor(MapScreen.current()).encodedPath(stops);
        }
        @Override public Road road(GeoPoint from, GeoPoint to) throws RouteDistanceProvider.RouteUnavailableException {
            return drawingFor(MapScreen.current()).road(from, to);
        }
        @Override public boolean spare() { return drawingFor(MapScreen.current()).spare(); }
        @Override public String toString() { return "MapsRouter.ForTheScreen"; }
    };

    /** True when the passengers' and the drivers' roads come from two services: a quote's shape then never reaches a driver. */
    public boolean driverRoadsApart() {
        return pick(MapsChoice.Audience.PASSENGERS).provider() != pick(MapsChoice.Audience.DRIVERS).provider();
    }

    /** The longest road time to a client, as the drivers' service of the moment counts it. */
    public int maxPickupSeconds() {
        return pick(MapsChoice.Audience.DRIVERS).provider() == MapProvider.OUIMOON ? MAX_PICKUP_SECONDS_OURS : MAX_PICKUP_SECONDS_GOOGLE;
    }

    public boolean googleConfigured() { return google != null; }

    /** Our engine is configured and measures the witness trip now. */
    public boolean oursAnswers() { return ours != null && oursAnswers.getAsBoolean(); }

    private final class View implements Switched {
        private final MapsChoice.Audience audience;
        View(MapsChoice.Audience audience) { this.audience = audience; }

        @Override public Pick pick() { return MapsRouter.this.pick(audience); }
        private RoadProvider now() { return pick().roads(); }

        @Override public BigDecimal roadDistanceMetres(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
            return now().roadDistanceMetres(origin, destination);
        }
        @Override public RoadRoute roadRoute(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
            return now().roadRoute(origin, destination);
        }
        @Override public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) throws RouteUnavailableException {
            return now().pickupSeconds(driver, pickup);
        }
        @Override public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException { return now().encodedPath(stops); }
        @Override public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException { return now().road(from, to); }
        @Override public boolean spare() { return now().spare(); }
        @Override public String toString() { return "MapsRouter.View[" + audience.wire() + "]"; }
    }

    @Override public String toString() { return "MapsRouter[REDACTED]"; }
}
