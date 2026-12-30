package com.waka.mobility.voyage;

import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Audit of 21 December 2026: what the server accepts as « the car waited at the stop ». */
class VoyagePresenceTest {
    private static final Instant PLANNED = Instant.parse("2026-12-23T07:00:00Z");
    private static Instant at(long minutes) { return PLANNED.plus(Duration.ofMinutes(minutes)); }
    private static VoyagePresence here(long... minutes) {
        VoyagePresence presence = VoyagePresence.NEVER;
        for (long minute : minutes) presence = presence.seen(true, PLANNED, at(minute));
        return presence;
    }

    @Test void tenMinutesAfterTheTimeOrAfterHisOwnArrival() {
        assertFalse(VoyagePresence.NEVER.proves(PLANNED));
        assertFalse(here(-10, 0, 9).proves(PLANNED));
        assertTrue(here(-10, 0, 10).proves(PLANNED));
        assertFalse(here(20, 29).proves(PLANNED));
        assertTrue(here(20, 30).proves(PLANNED));
        assertFalse(here(10).proves(PLANNED), "seen once proves no wait");
    }

    @Test void leavingBeforeTheEndStartsAgainAndAProofStays() {
        var left = here(-5, 5).seen(false, PLANNED, at(7));
        assertEquals(VoyagePresence.NEVER, left);
        assertFalse(left.seen(true, PLANNED, at(12)).proves(PLANNED));
        assertTrue(left.seen(true, PLANNED, at(12)).seen(true, PLANNED, at(22)).proves(PLANNED));
        var proof = here(0, 10);
        assertEquals(proof, proof.seen(false, PLANNED, at(11)));
        assertEquals(proof, proof.seen(true, PLANNED, at(300)));
    }

    @Test void tooSoonTooLateOrTooLongSilentIsNoWait() {
        assertEquals(VoyagePresence.NEVER, here(-181));
        assertNotEquals(VoyagePresence.NEVER, here(-180));
        assertNotEquals(VoyagePresence.NEVER, here(30));
        assertFalse(here(31, 45).proves(PLANNED), "half an hour late: the passengers had every reason to be gone");
        assertTrue(here(-15, 12).proves(PLANNED), "a phone locked while he waits");
        assertFalse(here(-60, 20).proves(PLANNED), "nobody knows where he was for an hour and twenty minutes");
        assertFalse(here(-60, 45).proves(PLANNED));
    }
}
