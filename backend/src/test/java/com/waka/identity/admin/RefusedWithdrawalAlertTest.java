package com.waka.identity.admin;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.identity.admin.RefusedWithdrawalAlert.Told;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Founder, 15 December 2026: he learns at once, and why, that withdrawals do not leave; then once an hour at most. */
class RefusedWithdrawalAlertTest {
    private final List<String> sent = new ArrayList<>();
    private final Later clock = new Later();
    private boolean mailWorks = true;
    private final RefusedWithdrawalAlert alert = new RefusedWithdrawalAlert((subject, text) -> {
        if (mailWorks) sent.add(subject + "\n" + text);
        return mailWorks;
    }, clock);

    @Test void theFirstRefusalIsToldAtOnceThenOneSummaryAnHour() {
        assertEquals(new Told(0, false), alert.tell(), "nothing to tell");
        alert.refused("ip_not_whitelisted");
        assertEquals(new Told(1, true), alert.tell());
        assertTrue(sent.getFirst().startsWith("Un retrait n’a pas pu partir\n"), sent.getFirst());
        assertTrue(sent.getFirst().contains("1 × ip_not_whitelisted : l’adresse de notre serveur"), sent.getFirst());

        alert.refused("ip_not_whitelisted");
        alert.refused("no_such_reason");
        alert.refused(null);
        clock.now = clock.now.plus(Duration.ofMinutes(59));
        assertEquals(new Told(0, false), alert.tell(), "not within the hour");
        clock.now = clock.now.plus(Duration.ofMinutes(1));
        assertEquals(new Told(3, true), alert.tell());
        assertTrue(sent.getLast().startsWith("3 retraits n’ont pas pu partir\n"), sent.getLast());
        assertTrue(sent.getLast().contains("1 × no_such_reason : raison donnée par SasPay"), sent.getLast());
        assertTrue(sent.getLast().contains("1 × unknown"), sent.getLast());
        clock.now = clock.now.plus(Duration.ofHours(2));
        assertEquals(new Told(0, false), alert.tell(), "each refusal is told once");
        assertEquals(2, sent.size());
    }

    @Test void anEmailThatCouldNotLeaveIsTriedAgainFiveMinutesLater() {
        mailWorks = false;
        alert.refused("payout_not_enabled");
        assertEquals(new Told(1, false), alert.tell());
        mailWorks = true;
        assertEquals(new Told(0, false), alert.tell(), "the mail service is left alone for 5 minutes");
        alert.refused("payout_not_enabled");
        clock.now = clock.now.plus(Duration.ofMinutes(5));
        assertEquals(new Told(2, true), alert.tell(), "none is lost");
    }

    @Test void withNobodyToTellItTriesHourlyNotEveryFiveMinutes() {
        mailWorks = false;
        alert.refused("wallet_frozen");
        int tries = 0;
        for (int minute = 0; minute < 24 * 60; minute++, clock.now = clock.now.plus(Duration.ofMinutes(1))) {
            if (alert.tell().refused() > 0) tries++;
        }
        assertEquals(25, tries, "at once, 5 minutes later, then every hour");
    }

    @Test void manyReasonsAtOnceStayBounded() {
        for (int i = 0; i < 500; i++) alert.refused("reason_" + i);
        assertEquals(new Told(500, true), alert.tell());
        assertTrue(sent.getFirst().contains("492 × unknown"), sent.getFirst());
        assertFalse(sent.getFirst().contains("reason_9"), sent.getFirst());
    }

    private static final class Later extends Clock {
        private Instant now = Instant.parse("2026-12-15T22:26:01Z");
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    }
}
