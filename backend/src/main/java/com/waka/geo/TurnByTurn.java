package com.waka.geo;

import java.util.List;

/**
 * The voice guide of the driver (K70, founder, 18 December 2026: « Oui, développe-le »): a road and its manoeuvres computed
 * by our own engine on OpenStreetMap data (ODbL). Never Google's (its terms forbid a voice to read its directions) nor
 * Mapbox's (a licence is needed for an app used while driving). The words are the app's: only what to do is given here.
 */
public interface TurnByTurn {
    /**
     * One manoeuvre. {@code kind}: depart, continue, turn, slight, sharp, uturn, keep, ramp, exit, merge, roundabout, ferry,
     * stop (a stop on the way: the client's meeting point) or arrive. {@code side}: left, right, straight or null.
     * {@code exit}: the exit to take at a roundabout, else null. {@code street}: the name of the road taken, from the map,
     * or null. {@code at}: where it is done. {@code along}: metres from the start of the road to that point.
     */
    record Step(String kind, String side, Integer exit, String street, GeoPoint at, long along) {
        @Override public String toString() { return "Step[REDACTED]"; }
    }

    /** The whole road: its length, its time, its shape (encoded polyline, five decimals) and its manoeuvres in order. */
    record Guide(long metres, int seconds, String path, List<Step> steps) {
        public Guide { steps = List.copyOf(steps); }
        @Override public String toString() { return "Guide[REDACTED]"; }
    }

    /**
     * The road through these points, in order; {@code null} when no road joins them (a point far from any road).
     * The engine that cannot answer, or answers something unreadable, throws: nothing is guessed.
     */
    Guide guide(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException;
}
