package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import com.waka.geo.Polylines;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.TurnByTurn;
import com.waka.mobility.ride.PersistentRideService.DriverGuide;
import com.waka.mobility.ride.PersistentRideService.RideView;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;

/** K70, the driver's voice guide: who gets it, through which points, and how often our engine is asked. */
class DriverGuideTest {
    private static final Instant START = Instant.parse("2026-12-18T07:00:00Z");
    // Yaoundé: the car, the client's meeting point, his arrival.
    private static final GeoPoint CAR = at(3.8667, 11.5167), CLIENT = at(3.8700, 11.5167), ARRIVAL = at(3.8890, 11.5060);
    private static final GeoPoint LILLE = at(50.6292, 3.0573), DOUALA = at(4.0500, 9.7000);
    private static final UUID RIDE = UUID.randomUUID();
    private static final String DRIVER = UUID.randomUUID().toString();

    private static GeoPoint at(double lat, double lon) {
        return new GeoPoint(BigDecimal.valueOf(lat).setScale(6, RoundingMode.HALF_UP), BigDecimal.valueOf(lon).setScale(6, RoundingMode.HALF_UP));
    }

    private static final class Engine implements TurnByTurn {
        final List<List<GeoPoint>> calls = new ArrayList<>();
        boolean down, noRoad;
        @Override public Guide guide(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
            calls.add(List.copyOf(stops));
            if (down) throw new RouteDistanceProvider.RouteUnavailableException();
            if (noRoad) return null;
            return new Guide(2500, 300, Polylines.encode(stops), List.of(new Step("turn", "right", null, "Rue Foch", stops.get(1), 120),
                    new Step("arrive", null, null, null, stops.getLast(), 2500)));
        }
    }

    private final Engine engine = new Engine();
    private final DriverGuides guides = new DriverGuides();

    private static RideView ride(String role, String state, GeoPoint pickup, GeoPoint dropoff) {
        return new RideView(RIDE, "shared", 1, 230, 0, state, START, null, role, null, null, pickup, dropoff,
                null, null, null, null, null, 0, null, 0, null);
    }

    private DriverGuide guide(String role, String state, GeoPoint from, int seconds) {
        return PersistentRideService.guideOf(ride(role, state, CLIENT, ARRIVAL), DRIVER, from, guides, engine, START.plusSeconds(seconds));
    }

    @Test void theDriverGoesToHisClientThenToTheArrival() {
        DriverGuide guide = guide("driver", "confirmed", CAR, 0);
        assertEquals(List.of(CAR, CLIENT, ARRIVAL), engine.calls.getFirst());
        assertEquals(2500L, guide.metres());
        assertEquals(300, guide.seconds());
        assertEquals("turn", guide.steps().getFirst().kind());
        assertEquals("DriverGuide[REDACTED]", guide.toString(), "never a point in a log");
        guide("driver", "driver_arrived", CLIENT, 60);
        assertEquals(List.of(CLIENT, CLIENT, ARRIVAL), engine.calls.getLast(), "at the door: the road starts from there");
        guide("driver", "boarded", CLIENT, 120);
        assertEquals(List.of(CLIENT, ARRIVAL), engine.calls.getLast(), "on board: straight to the arrival");
    }

    @Test void onlyTheDriverOfTheRideAndOnlyWhileItIsGoing() {
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class, () -> guide("client", "confirmed", CAR, 0)).code());
        for (String state : List.of("awaiting_payment", "finished", "cancelled_by_client", "cancelled_by_driver", "client_absent", "expired")) {
            DriverGuide none = guide("driver", state, CAR, 0);
            assertNull(none.path(), state);
            assertTrue(none.steps().isEmpty(), state);
        }
        assertEquals(0, engine.calls.size(), "the engine is never asked for them");
    }

    @Test void aPositionElsewhereAsksNothing() {
        assertNull(guide("driver", "confirmed", LILLE, 0).path(), "another region than the ride's");
        assertNull(guide("driver", "boarded", DOUALA, 0).path(), "200 km from the arrival: not the car");
        assertEquals(0, engine.calls.size());
        // A ride in the Nord is guided as one in Cameroon.
        var lille = ride("driver", "boarded", LILLE, at(50.6372, 3.0633));
        PersistentRideService.guideOf(lille, DRIVER, at(50.6300, 3.0600), guides, engine, START);
        assertEquals(List.of(at(50.6300, 3.0600), at(50.6372, 3.0633)), engine.calls.getLast());
    }

    @Test void noEngineOrAnEngineDownIsUnavailableAndNoRoadIsEmpty() {
        assertEquals(RideException.Code.SERVICE_UNAVAILABLE, assertThrows(RideException.class,
                () -> PersistentRideService.guideOf(ride("driver", "confirmed", CLIENT, ARRIVAL), DRIVER, CAR, guides, null, START)).code());
        engine.down = true;
        assertEquals(RideException.Code.SERVICE_UNAVAILABLE, assertThrows(RideException.class, () -> guide("driver", "confirmed", CAR, 0)).code());
        engine.down = false;
        engine.noRoad = true;
        assertTrue(guide("driver", "confirmed", at(3.8668, 11.5167), 30).steps().isEmpty());
    }

    @Test void theSameQuestionAgainGetsTheSameRoadWithoutTheEngine() {
        DriverGuide first = guide("driver", "confirmed", CAR, 0);
        DriverGuide again = guide("driver", "confirmed", at(3.8668, 11.5167), 5);
        assertEquals(1, engine.calls.size(), "11 m further, 5 s later: the road already computed");
        assertEquals(first, again);
        guide("driver", "confirmed", at(3.8670, 11.5167), 6);
        assertEquals(2, engine.calls.size(), "33 m away: he left the road, a new one");
        guide("driver", "confirmed", at(3.8670, 11.5167), 30);
        assertEquals(3, engine.calls.size(), "asked again after 10 s");
    }

    @Test void eachDriverHasHisOwnLimit() {
        int s = 0;
        for (int i = 0; i < DriverGuides.PER_TEN_MINUTES; i++) guide("driver", "confirmed", at(3.8667 + i * 0.001, 11.5167), s += 11);
        assertEquals(DriverGuides.PER_TEN_MINUTES, engine.calls.size());
        int at = s + 11;
        assertEquals(RideException.Code.TOO_MANY_GUIDES, assertThrows(RideException.class, () -> guide("driver", "confirmed", CAR, at)).code());
        assertEquals(DriverGuides.PER_TEN_MINUTES, engine.calls.size(), "refused before the engine");
        // Another driver is not held back by the first one.
        PersistentRideService.guideOf(ride("driver", "confirmed", CLIENT, ARRIVAL), UUID.randomUUID().toString(), CAR, guides, engine, START.plusSeconds(at));
        assertEquals(DriverGuides.PER_TEN_MINUTES + 1, engine.calls.size());
        // Ten minutes later he may ask again; never more than the day's limit.
        guide("driver", "confirmed", CAR, at + 600);
        int asked = DriverGuides.PER_TEN_MINUTES + 1;
        for (int t = at + 601; t < 86_000; t += 21) {
            try { guide("driver", "confirmed", at(3.8 + (t % 97) * 0.001, 11.5167), t); asked++; } catch (RideException limit) { assertEquals(RideException.Code.TOO_MANY_GUIDES, limit.code()); }
        }
        assertTrue(engine.calls.size() <= DriverGuides.PER_DAY + 1, "calls: " + engine.calls.size());
        assertTrue(asked > DriverGuides.PER_TEN_MINUTES);
    }
}
