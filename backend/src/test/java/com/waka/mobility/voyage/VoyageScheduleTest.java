package com.waka.mobility.voyage;

import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import com.waka.geo.RoutePathProvider;
import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.function.Executable;
import static org.junit.jupiter.api.Assertions.*;

/** Founder, 22 December 2026: the times of a voyage, calculated by the server from the places and the stopovers chosen. */
class VoyageScheduleTest {
    private static final Instant SEVEN = Instant.parse("2026-12-23T07:00:00Z");
    private final List<String> calls = new ArrayList<>();
    private boolean down, none;
    private final Clock clock = Clock.fixed(Instant.parse("2026-12-22T08:00:00Z"), ZoneOffset.UTC);
    private final VoyagePlaces places = new VoyagePlaces(new ByteArrayInputStream(String.join("\n",
            String.join("\t", "yde", "Yaoundé", "", "Centre", "3.869", "11.521", "100", "osm", "ville"),
            String.join("\t", "eda", "Edéa", "", "Littoral", "3.799", "10.126", "100", "osm", "ville"),
            String.join("\t", "dla", "Douala", "", "Littoral", "4.043", "9.706", "100", "osm", "ville"),
            String.join("\t", "djo", "Djaouro (Chefferie) de Wouro Walewol Bouski", "", "Nord", "9.1", "13.4", "10", "osm", "village"))
            .getBytes(StandardCharsets.UTF_8)));
    private final VoyageSchedule schedule = new VoyageSchedule(null, places, new VoyageRoads(new RoutePathProvider() {
        @Override public String encodedPath(List<GeoPoint> stops) { throw new AssertionError(); }
        @Override public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
            calls.add(from.canonical() + ">" + to.canonical());
            if (down) throw new RouteUnavailableException();
            return none ? null : new Road(100_000, 3_600, "_p~iF~ps|U");
        }
    }, clock, 60, 2_000), clock);

    private static VoyageSchedule.StopInput stop(String id, String detail, int wait) { return new VoyageSchedule.StopInput(id, detail, wait); }

    private static void refused(VoyageException.Code code, Executable call) {
        assertEquals(code, assertThrows(VoyageException.class, call).code());
    }

    @Test void stopoverTimesComeFromTheRoad() {
        var planned = schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0), stop("eda", "gare routière", 30), stop("dla", "", 0)), 0, 0);
        assertEquals(List.of("Yaoundé", "Edéa, gare routière", "Douala"), planned.stops().stream().map(VoyageSchedule.PlannedStop::text).toList());
        var edea = planned.stops().get(1);
        assertEquals(Instant.parse("2026-12-23T08:10:00Z"), edea.arrivesAt(), "1 h of road and 10 min of margin");
        assertEquals(Instant.parse("2026-12-23T08:40:00Z"), edea.leavesAt());
        assertEquals(30, edea.waitMinutes());
        assertEquals(Instant.parse("2026-12-23T09:50:00Z"), planned.stops().getLast().arrivesAt());
        assertEquals("eda", edea.place().id());
    }

    @Test void planUsesTheSameRoadWhateverTheScreen() {
        var input = List.of(stop("yde", null, 0), stop("dla", null, 0));
        var onGoogle = MapScreen.showing(MapProvider.GOOGLE, () -> schedule.plan("awa", SEVEN, input, 0, 0));
        assertEquals(onGoogle, MapScreen.showing(MapProvider.OUIMOON, () -> schedule.plan("awa", SEVEN, input, 0, 0)));
        assertEquals(1, calls.size());
    }

    @Test void detailTrimmedAnd40Max() {
        var planned = schedule.plan("awa", SEVEN, List.of(stop("yde", "  Mvan  ", 0), stop("dla", null, 0)), 0, 0);
        assertEquals("Yaoundé, Mvan", planned.stops().getFirst().text());
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", "x".repeat(41), 0), stop("dla", null, 0)), 0, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", "gare\nroutière", 0), stop("dla", null, 0)), 0, 0));
    }

    @Test void textIs60Max() {
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN,
                List.of(stop("djo", "derrière le grand marché", 0), stop("dla", null, 0)), 0, 0));
        assertEquals(43, schedule.plan("awa", SEVEN, List.of(stop("djo", null, 0), stop("dla", null, 0)), 0, 0).stops().getFirst().text().length());
    }

    @Test void firstAndLastWaitMustBeZero() {
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 15), stop("dla", null, 0)), 0, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0), stop("eda", null, 20), stop("dla", null, 0)), 0, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0), stop("dla", null, 0)), 7, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0)), 0, 0));
        refused(VoyageException.Code.INVALID_REQUEST, () -> schedule.plan("awa", SEVEN,
                List.of(stop("yde", null, 0), stop("yde", null, 15), stop("dla", null, 0)), 0, 0));
        assertTrue(calls.isEmpty(), "nothing asked of the engine for a wrong request");
    }

    @Test void unknownPlaceRefused() {
        refused(VoyageException.Code.UNKNOWN_PLACE, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0), stop("nowhere", null, 0)), 0, 0));
    }

    @Test void engineDownOrNoRoad() {
        down = true;
        refused(VoyageException.Code.ROUTE_UNAVAILABLE, () -> schedule.plan("awa", SEVEN, List.of(stop("yde", null, 0), stop("dla", null, 0)), 0, 0));
        down = false;
        none = true;
        refused(VoyageException.Code.NO_ROAD, () -> schedule.plan("awa", SEVEN, List.of(stop("eda", null, 0), stop("dla", null, 0)), 0, 0));
    }

    @Test void placesRateLimited() {
        for (int i = 0; i < 60; i++) assertEquals("eda", schedule.search("awa", "edea").getFirst().id());
        refused(VoyageException.Code.RATE_LIMITED, () -> schedule.search("awa", "edea"));
        assertFalse(schedule.search("ben", "edea").isEmpty(), "another account is not held back");
    }

    @Test void previewsRateLimited() {
        var input = List.of(stop("yde", null, 0), stop("dla", null, 0));
        for (int i = 0; i < 20; i++) schedule.previewFor("awa", SEVEN, input, 0, 0);
        refused(VoyageException.Code.RATE_LIMITED, () -> schedule.previewFor("awa", SEVEN, input, 0, 0));
    }
}
