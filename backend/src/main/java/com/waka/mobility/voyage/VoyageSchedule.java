package com.waka.mobility.voyage;

import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.RateWindows;
import java.text.Normalizer;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/**
 * Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement (la map) ... la durée de
 * l'escale ... les heures de reprise de la route bien sûr avec une marge de sécurité »): the stops of a voyage chosen in our
 * list of places, and their times calculated here from our own engine. The phone never sends a time but the departure.
 */
public final class VoyageSchedule {
    /** What the driver chose for one stop: the place, an optional precision (« gare routière »), the stopover length. */
    public record StopInput(String placeId, String detail, int waitMinutes) {
        @Override public String toString() { return "StopInput[REDACTED]"; }
    }
    /** {@code text}: what the stop is called on every screen, « Edéa » or « Edéa, gare routière ». */
    public record PlannedStop(VoyagePlaces.Place place, String text, Instant arrivesAt, Instant leavesAt, int waitMinutes) { }
    public record Planned(List<PlannedStop> stops) { }

    /** The precision a driver may add to a place. */
    public static final int MAX_DETAIL = 40;

    private final PersistentSessionService sessions;
    private final VoyagePlaces places;
    private final VoyageRoads roads;
    /** Far above what fingers type, so one account cannot keep the server busy. */
    private final RateWindows searches, previews;

    /** {@code sessions} may be null only where nothing is asked through a session (the calculation alone). */
    public VoyageSchedule(PersistentSessionService sessions, VoyagePlaces places, VoyageRoads roads, Clock clock) {
        this.sessions = sessions;
        this.places = Objects.requireNonNull(places);
        this.roads = Objects.requireNonNull(roads);
        Objects.requireNonNull(clock);
        searches = new RateWindows(clock::millis, new RateWindows.Window(60, Duration.ofMinutes(1)), new RateWindows.Window(3_000, Duration.ofDays(1)));
        previews = new RateWindows(clock::millis, new RateWindows.Window(20, Duration.ofMinutes(1)), new RateWindows.Window(600, Duration.ofDays(1)));
    }

    /** The places whose name starts with what was typed, for a signed-in account. */
    public List<VoyagePlaces.Place> places(char[] token, String client, String query) {
        return search(account(token, client), query);
    }

    /** The times the voyage would have, for a signed-in account; nothing is kept. */
    public Planned preview(char[] token, String client, Instant departure, List<StopInput> stops, int shortBreaks, int mealBreaks) {
        return previewFor(account(token, client), departure, stops, shortBreaks, mealBreaks);
    }

    List<VoyagePlaces.Place> search(String account, String query) {
        if (searches.acquire(account) != 0) throw new VoyageException(VoyageException.Code.RATE_LIMITED);
        return places.search(query);
    }

    Planned previewFor(String account, Instant departure, List<StopInput> stops, int shortBreaks, int mealBreaks) {
        if (previews.acquire(account) != 0) throw new VoyageException(VoyageException.Code.RATE_LIMITED);
        return plan(account, departure, stops, shortBreaks, mealBreaks);
    }

    /**
     * The stops and their times. Refused: a wrong request ({@code INVALID_REQUEST}), a place outside the list
     * ({@code UNKNOWN_PLACE}), our engine silent ({@code ROUTE_UNAVAILABLE}), two places no road joins ({@code NO_ROAD}).
     */
    public Planned plan(String account, Instant departure, List<StopInput> stops, int shortBreaks, int mealBreaks) {
        Objects.requireNonNull(account);
        if (departure == null || stops == null || stops.size() < VoyageRules.MIN_STOPS || stops.size() > VoyageRules.MAX_STOPS
                || shortBreaks < 0 || shortBreaks > PersistentVoyageService.MAX_SHORT_BREAKS
                || mealBreaks < 0 || mealBreaks > PersistentVoyageService.MAX_MEAL_BREAKS) throw invalid();
        List<VoyagePlaces.Place> chosen = new ArrayList<>();
        List<String> texts = new ArrayList<>();
        List<Integer> waits = new ArrayList<>();
        for (int i = 0; i < stops.size(); i++) {
            StopInput stop = stops.get(i);
            if (stop == null) throw invalid();
            boolean end = i == 0 || i == stops.size() - 1;
            if (end ? stop.waitMinutes() != 0 : !VoyageTimes.STOPOVER_MINUTES.contains(stop.waitMinutes())) throw invalid();
            String detail = detail(stop.detail());
            waits.add(stop.waitMinutes());
            chosen.add(null);
            texts.add(detail);
        }
        for (int i = 0; i < stops.size(); i++) {
            var place = places.byId(stops.get(i).placeId()).orElseThrow(() -> new VoyageException(VoyageException.Code.UNKNOWN_PLACE));
            if (i > 0 && chosen.get(i - 1).id().equals(place.id())) throw invalid();
            chosen.set(i, place);
            String detail = texts.get(i);
            texts.set(i, PersistentVoyageService.place(detail.isEmpty() ? place.name() : place.name() + ", " + detail));
        }
        List<Integer> legs = new ArrayList<>();
        for (int i = 1; i < chosen.size(); i++) {
            try {
                legs.add(roads.betweenPlaces(account, chosen.get(i - 1), chosen.get(i))
                        .orElseThrow(() -> new VoyageException(VoyageException.Code.NO_ROAD)).seconds());
            } catch (RouteUnavailableException unavailable) {
                throw new VoyageException(VoyageException.Code.ROUTE_UNAVAILABLE);
            }
        }
        var times = VoyageTimes.plan(departure.truncatedTo(ChronoUnit.SECONDS), legs, waits, shortBreaks, mealBreaks);
        List<PlannedStop> planned = new ArrayList<>();
        for (int i = 0; i < chosen.size(); i++) {
            planned.add(new PlannedStop(chosen.get(i), texts.get(i), times.get(i).arrivesAt(), times.get(i).leavesAt(), waits.get(i)));
        }
        return new Planned(List.copyOf(planned));
    }

    /** Empty, or the precision on one line, 40 characters at most. */
    private static String detail(String input) {
        if (input == null) return "";
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip();
        if (text.isEmpty()) return "";
        if (text.codePointCount(0, text.length()) > MAX_DETAIL || text.chars().anyMatch(c -> c < 0x20 || c == 0x7f)) throw invalid();
        return text.replaceAll("\\s+", " ");
    }

    private String account(char[] token, String client) {
        if (sessions == null) throw new VoyageException(VoyageException.Code.SERVICE_UNAVAILABLE);
        return sessions.withAuthenticatedRead(token, client, session -> session.accountId().toString());
    }

    private static VoyageException invalid() { return new VoyageException(VoyageException.Code.INVALID_REQUEST); }
}
