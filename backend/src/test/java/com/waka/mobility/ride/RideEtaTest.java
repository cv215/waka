package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.*;

import com.waka.geo.GeoPoint;
import java.math.BigDecimal;
import org.junit.jupiter.api.Test;

/** Founder, 15 December 2026 (« Comme Google Maps »): the time left shown to the client, without any maps call. */
class RideEtaTest {
    private static final GeoPoint BASTOS = new GeoPoint(new BigDecimal("3.8950"), new BigDecimal("11.5100"));
    private static final GeoPoint POSTE = new GeoPoint(new BigDecimal("3.8620"), new BigDecimal("11.5180"));

    @Test void theTimeLeftFollowsTheDistanceAndTheDetourOfTheQuote() {
        double straight = 3_770;
        assertEquals(1.3, PersistentRideService.roadFactor(BASTOS, POSTE, (int) (straight * 1.3)), 0.02, "the quote's own detour");
        assertEquals(1.8, PersistentRideService.roadFactor(BASTOS, POSTE, 20_000), "never more than 1.8");
        assertEquals(1.1, PersistentRideService.roadFactor(BASTOS, POSTE, 3_000), "never less than 1.1");
        assertEquals(1.3, PersistentRideService.roadFactor(BASTOS, BASTOS, 500), "too short to tell");
        assertEquals(1.3, PersistentRideService.roadFactor(BASTOS, POSTE, 0), "no road distance");
        int eta = PersistentRideService.etaSeconds(BASTOS, POSTE, 1.3);
        assertEquals(straight * 1.3 / 6.94, eta, 15, "about 25 km/h");
        assertEquals(0, PersistentRideService.etaSeconds(BASTOS, BASTOS, 1.3));
    }

    @Test void aVeryFarPointNeverGivesMoreThanADay() {
        assertEquals(PersistentRideService.MAX_ETA_SECONDS,
                PersistentRideService.etaSeconds(new GeoPoint(new BigDecimal("1.0"), new BigDecimal("9.0")), new GeoPoint(new BigDecimal("12.0"), new BigDecimal("15.5")), 1.8));
    }
}
