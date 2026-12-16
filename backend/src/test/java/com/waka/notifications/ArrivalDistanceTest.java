package com.waka.notifications;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

/** The distance read in « Es-tu bien arrivé ? » (founder, 16 December 2026): rounded, never « 1000 m », a comma for the kilometres. */
class ArrivalDistanceTest {
    @Test void distancesReadAsTheyAreSaid() {
        assertEquals("510 m", DriverAlerts.far(511));
        assertEquals("990 m", DriverAlerts.far(994));
        assertEquals("1,0 km", DriverAlerts.far(996));
        assertEquals("3,2 km", DriverAlerts.far(3152));
        assertEquals("12,0 km", DriverAlerts.far(12_049));
    }
}
