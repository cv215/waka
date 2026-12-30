package com.waka.mobility.voyage;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider.RouteUnavailableException;
import com.waka.geo.RoutePathProvider;
import com.waka.identity.admin.CameroonCities;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Founder, 15 December 2026 (« Google, 1 fois par jour »): the maps calls of the voyages stay few, whatever is asked. */
class VoyageRoadsTest {
    private Instant now = Instant.parse("2026-12-15T08:00:00Z");
    private final Clock clock = new Clock() {
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    };
    private final List<String> calls = new ArrayList<>();
    private boolean down, none, spare = true;
    private final VoyageRoads roads = new VoyageRoads(new RoutePathProvider() {
        @Override public String encodedPath(List<GeoPoint> stops) { throw new AssertionError("one call for the three"); }
        @Override public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
            calls.add(from.canonical() + ">" + to.canonical());
            if (down) throw new RouteUnavailableException();
            return none ? null : new Road(54_000, 4_200, "_p~iF~ps|U_ulLnnqC");
        }
        @Override public boolean spare() { return spare; }
    }, clock);

    @Test void onePairAsksOnceADayForEveryone() {
        for (int i = 0; i < 50; i++) assertEquals(4_200, roads.between("awa", "DSCHANG", "BAFOUSSAM").orElseThrow().seconds());
        assertEquals(List.of("5.444,10.053>5.478,10.418"), calls);
        roads.between("awa", "BAFOUSSAM", "DSCHANG");
        assertEquals(2, calls.size(), "the way back is another road");
        now = now.plus(Duration.ofHours(25));
        roads.between("awa", "DSCHANG", "BAFOUSSAM");
        assertEquals(3, calls.size());
    }

    /** Founder, 20 December 2026: a road drawn for Google's map is never shown on ours, and the reverse is measured apart. */
    @Test void eachMapItsOwnRoad() {
        roads.between("awa", "DSCHANG", "BAFOUSSAM");
        com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> roads.between("awa", "DSCHANG", "BAFOUSSAM"));
        assertEquals(2, calls.size());
        roads.between("awa", "DSCHANG", "BAFOUSSAM");
        assertEquals(2, calls.size(), "kept for our map");
    }

    @Test void nothingIsAskedForUnknownOrEqualTowns() {
        assertTrue(roads.between("awa", "YAOUNDE", "YAOUNDE").isEmpty());
        assertTrue(roads.between("awa", "PARIS", "DOUALA").isEmpty());
        assertTrue(roads.between("awa", null, "DOUALA").isEmpty());
        assertTrue(calls.isEmpty());
    }

    @Test void aFailureKeepsYesterdaysRoadAndIsNotRepeatedByEveryVisitor() {
        roads.between("awa", "YAOUNDE", "DOUALA");
        now = now.plus(Duration.ofHours(30));
        down = true;
        for (int i = 0; i < 20; i++) assertTrue(roads.between("awa", "YAOUNDE", "DOUALA").isPresent(), "yesterday's road is still the road");
        assertEquals(2, calls.size());
        assertTrue(roads.between("awa", "YAOUNDE", "KRIBI").isEmpty());
        assertTrue(roads.between("awa", "YAOUNDE", "KRIBI").isEmpty());
        assertEquals(3, calls.size());
        now = now.plus(Duration.ofMinutes(11));
        down = false;
        assertTrue(roads.between("awa", "YAOUNDE", "KRIBI").isPresent());
    }

    @Test void noRoadIsAnAnswerKeptForTheDay() {
        none = true;
        assertTrue(roads.between("awa", "YAOUNDE", "KOUSSERI").isEmpty());
        assertTrue(roads.between("awa", "YAOUNDE", "KOUSSERI").isEmpty());
        assertEquals(1, calls.size());
    }

    @Test void walkingThroughEveryPairCannotSpendTheDaysAllowance() {
        List<String> codes = List.of("YAOUNDE", "DOUALA", "BAFOUSSAM", "BAMENDA", "GAROUA", "MAROUA", "NGAOUNDERE", "BERTOUA", "EBOLOWA",
                "KRIBI", "LIMBE", "BUEA", "KUMBA", "EDEA");
        for (String a : codes) for (String b : codes) roads.between("account-" + a, a, b);
        assertEquals(VoyageRoads.MAX_READS_A_DAY, calls.size());
        now = now.plus(Duration.ofDays(1));
        spare = false;
        roads.between("awa", "KUMBO", "KUMBA");
        assertEquals(VoyageRoads.MAX_READS_A_DAY, calls.size(), "the rest of the allowance is for the prices");
    }

    @Test void oneAccountCannotSpendTheRoadsOfTheOthers() {
        List<String> codes = List.of("YAOUNDE", "DOUALA", "BAFOUSSAM", "BAMENDA", "GAROUA", "MAROUA");
        for (int round = 0; round < 3; round++) for (String a : codes) for (String b : codes) roads.between("walker", a, b);
        assertEquals(VoyageRoads.PER_ACCOUNT_A_DAY, calls.size(), "one account walking through the pairs");
        assertTrue(roads.between("awa", "KRIBI", "EDEA").isPresent(), "the others still get their roads");
        assertTrue(roads.between("walker", "KRIBI", "EDEA").isPresent(), "a road already read is free for everyone");
        assertEquals(VoyageRoads.PER_ACCOUNT_A_DAY + 1, calls.size());

        // Calls without answer count as well: a failure is not a way round the limit.
        now = now.plus(Duration.ofDays(1));
        calls.clear();
        down = true;
        for (String a : codes) for (String b : codes) roads.between("walker", a, b);
        assertEquals(VoyageRoads.PER_ACCOUNT_A_DAY, calls.size(), "a new day, the same limit");
    }

    @Test void theLastTownReachedNeverGoesBackAndAReturnTripDoesNotEndAtItsStart() {
        var trip = stops("Yaoundé, Mvan", "Relais sans nom", "Edéa", "Douala Akwa", "Yaoundé");
        assertNull(VoyageLiveService.reached(trip, null, new GeoPoint(new java.math.BigDecimal("3.6"), new java.math.BigDecimal("10.8"))), "on the road");
        assertEquals(0, VoyageLiveService.reached(trip, null, centre("YAOUNDE")));
        assertEquals(0, VoyageLiveService.reached(trip, 0, centre("YAOUNDE")), "still at the departure");
        assertEquals(2, VoyageLiveService.reached(trip, 0, centre("EDEA")));
        assertEquals(3, VoyageLiveService.reached(trip, 0, centre("DOUALA")), "Edéa was crossed without network");
        assertEquals(3, VoyageLiveService.reached(trip, 3, centre("EDEA")), "on the way back, never an earlier stop");
        assertEquals(4, VoyageLiveService.reached(trip, 3, centre("YAOUNDE")));
    }

    /** Final review, 22 December 2026: a town of the 27 chosen in the list is entered anywhere in its radius, as before. */
    @Test void aTownOfTheListIsEnteredAnywhereInTheTownItNames() {
        var trip = List.of(listed("Yaoundé, gare de Mvan", "3.868987", "11.521334", VoyageLiveService.TOWN_METRES),
                listed("Pouma", "3.85", "10.52", VoyageLiveService.VILLAGE_METRES),
                listed("Douala", "4.042939", "9.706202", VoyageLiveService.TOWN_METRES));
        assertEquals(0, VoyageLiveService.reached(trip, null, new GeoPoint(new java.math.BigDecimal("3.84"), new java.math.BigDecimal("11.49"))),
                "Mvan, 4 km from the centre of Yaoundé");
        assertEquals(0, VoyageLiveService.reached(trip, 0, new GeoPoint(new java.math.BigDecimal("3.85"), new java.math.BigDecimal("10.58"))),
                "6 km from Pouma: a village is only its own circle");
        assertEquals(2, VoyageLiveService.reached(trip, 0, new GeoPoint(new java.math.BigDecimal("4.075"), new java.math.BigDecimal("9.665"))),
                "Bonabéri, 6 km from the centre of Douala");
    }
    private static VoyageLiveService.Row listed(String place, String latitude, String longitude, double radius) {
        Instant at = Instant.parse("2026-12-16T05:00:00Z");
        return new VoyageLiveService.Row(new PersistentVoyageService.Stop(place, at), "id", new GeoPoint(new java.math.BigDecimal(latitude),
                new java.math.BigDecimal(longitude)), radius, at, 0, null, null);
    }

    /** Typed places, as before 22 December 2026: no point of their own. */
    private static List<VoyageLiveService.Row> stops(String... places) {
        Instant at = Instant.parse("2026-12-16T05:00:00Z");
        List<VoyageLiveService.Row> stops = new ArrayList<>();
        for (String place : places) {
            at = at.plusSeconds(3600);
            stops.add(new VoyageLiveService.Row(new PersistentVoyageService.Stop(place, at), null, null, 0, at, 0, null, null));
        }
        return stops;
    }
    private static GeoPoint centre(String code) {
        var city = CameroonCities.city(code);
        return new GeoPoint(java.math.BigDecimal.valueOf(city.lat()), java.math.BigDecimal.valueOf(city.lng()));
    }

    // Founder, 22 December 2026: the times of a voyage come from our own engine, between the places the driver chose.
    private static final VoyagePlaces.Place EDEA = new VoyagePlaces.Place("p1", "Edéa", "Littoral", null, 3.799, 10.126, true);
    private static final VoyagePlaces.Place DOUALA = new VoyagePlaces.Place("p2", "Douala", "Littoral", null, 4.043, 9.706, true);

    private VoyageRoads ours(int perAccount) {
        return new VoyageRoads(new RoutePathProvider() {
            @Override public String encodedPath(List<GeoPoint> stops) { throw new AssertionError(); }
            @Override public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
                calls.add(from.canonical() + ">" + to.canonical());
                if (down) throw new RouteUnavailableException();
                return none ? null : new Road(90_000, 5_400, "_p~iF~ps|U");
            }
        }, clock, perAccount, 2_000);
    }

    @Test void placesRoadReadOncePerDay() throws RouteUnavailableException {
        VoyageRoads roads = ours(60);
        for (int i = 0; i < 20; i++) assertEquals(5_400, roads.betweenPlaces("awa", EDEA, DOUALA).orElseThrow().seconds());
        assertEquals(1, calls.size());
        now = now.plus(Duration.ofHours(25));
        roads.betweenPlaces("ben", EDEA, DOUALA);
        assertEquals(2, calls.size(), "read again the next day");
        assertEquals(java.util.Optional.empty(), roads.betweenPlaces("awa", EDEA, EDEA));
        assertEquals(2, calls.size(), "nothing asked for one place");
    }

    @Test void placesRoadIgnoresTheScreen() throws RouteUnavailableException {
        VoyageRoads roads = ours(60);
        var onGoogle = com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> {
            try { return roads.betweenPlaces("awa", EDEA, DOUALA); } catch (RouteUnavailableException e) { throw new AssertionError(e); }
        });
        assertEquals(onGoogle, roads.betweenPlaces("awa", EDEA, DOUALA));
        assertEquals(1, calls.size(), "the same road whatever the screen shows");
    }

    @Test void placesPerAccountCap() throws RouteUnavailableException {
        VoyageRoads roads = ours(3);
        for (int i = 0; i < 3; i++) {
            var other = new VoyagePlaces.Place("q" + i, "Lieu " + i, "Littoral", null, 4 + i * 0.1, 9.8, false);
            roads.betweenPlaces("awa", EDEA, other);
        }
        var fourth = new VoyagePlaces.Place("q9", "Lieu 9", "Littoral", null, 4.9, 9.8, false);
        assertThrows(RouteUnavailableException.class, () -> roads.betweenPlaces("awa", EDEA, fourth), "try again later, never « no road »");
        assertEquals(3, calls.size());
        assertTrue(roads.betweenPlaces("awa", EDEA, new VoyagePlaces.Place("q0", "Lieu 0", "Littoral", null, 4, 9.8, false)).isPresent(),
                "the roads already read stay open");
        roads.betweenPlaces("ben", EDEA, fourth);
        assertEquals(4, calls.size(), "another account is not held back");
    }

    @Test void placesEngineDownThrows() throws RouteUnavailableException {
        VoyageRoads roads = ours(60);
        down = true;
        assertThrows(RouteUnavailableException.class, () -> roads.betweenPlaces("awa", EDEA, DOUALA));
        assertThrows(RouteUnavailableException.class, () -> roads.betweenPlaces("awa", EDEA, DOUALA));
        assertEquals(1, calls.size(), "not asked again before ten minutes");
        down = false;
        now = now.plus(Duration.ofMinutes(11));
        assertTrue(roads.betweenPlaces("awa", EDEA, DOUALA).isPresent());
        none = true;
        now = now.plus(Duration.ofDays(2));
        assertEquals(java.util.Optional.empty(), roads.betweenPlaces("awa", DOUALA, EDEA), "no road at all is an answer");
    }
}
