package com.waka.referrals;

import com.waka.mobility.incident.DisputeWindow;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;

import static org.junit.jupiter.api.Assertions.*;

/** R05 window, without a database: twelve calendar months on the Douala calendar, the last valid day when one is missing. */
class ReferralBonusesTest {
    private static Instant douala(String local) { return LocalDateTime.parse(local).atZone(ReferralBonuses.CALENDAR).toInstant(); }

    @Test void twelveCalendarMonthsLaterAtTheSameTimeOfDay() {
        assertEquals(douala("2027-11-05T14:30:00"), ReferralBonuses.windowEnd(douala("2026-11-05T14:30:00")));
        assertEquals(douala("2028-01-31T08:00:00"), ReferralBonuses.windowEnd(douala("2027-01-31T08:00:00")), "the 31st exists in January");
        // Calendar months, not 365 days: a year holding 29 February lasts 366 days.
        assertEquals(douala("2028-03-01T09:00:00"), ReferralBonuses.windowEnd(douala("2027-03-01T09:00:00")));
    }

    @Test void aDayMissingInTheArrivalMonthBecomesItsLastValidDay() {
        assertEquals(douala("2029-02-28T10:00:00"), ReferralBonuses.windowEnd(douala("2028-02-29T10:00:00")),
                "29 February 2028 gives 28 February 2029, never 1 March");
    }

    @Test void theMonthsAreCountedOnTheDoualaCalendarNotInUtc() {
        // 28 February 2028 at 23:30 UTC is already 29 February at 00:30 in Douala.
        Instant start = Instant.parse("2028-02-28T23:30:00Z");
        assertEquals(Instant.parse("2029-02-27T23:30:00Z"), ReferralBonuses.windowEnd(start), "28 February 2029 at 00:30 in Douala");
        assertNotEquals(start.atZone(java.time.ZoneOffset.UTC).plusMonths(12).toInstant(), ReferralBonuses.windowEnd(start));
    }

    @Test void aBonusLineShowsTheDayInDoualaNeverTheTime() {
        assertEquals(douala("2026-10-29T00:00:00"), ReferralBonuses.day(Instant.parse("2026-10-29T10:17:42.123456Z")));
        // 23:30 UTC is already the next day in Douala.
        assertEquals(douala("2026-10-30T00:00:00"), ReferralBonuses.day(Instant.parse("2026-10-29T23:30:00Z")));
    }

    /**
     * « Tout le jour versé à 4 h » (founder, 6 December 2026): the payout boundary is 04:00 in Douala (03:00 UTC). A run at
     * 04:00 exactly makes that day's payout, one a microsecond before still the day before's; a ride of any hour of a
     * day is paid at 04:00 the next day, when the longest dispute window of its last minute is over.
     */
    @Test void thePayoutIsAt4InDoualaTheDayAfterTheRide() {
        Instant tuesday = douala("2026-11-03T04:00:00");
        assertEquals(Instant.parse("2026-11-03T03:00:00Z"), tuesday);
        assertEquals(DisputeWindow.MAX_HOURS, ReferralBonuses.PAYOUT_TIME.getHour(), "every ride of the day is past its window by then");
        assertEquals(tuesday, ReferralBonuses.lastPayout(tuesday));
        assertEquals(tuesday.minus(Duration.ofDays(1)), ReferralBonuses.lastPayout(tuesday.minusNanos(1_000)));
        assertEquals(tuesday, ReferralBonuses.lastPayout(douala("2026-11-03T23:59:59")));
        assertEquals(tuesday.plus(Duration.ofDays(1)), ReferralBonuses.nextPayout(tuesday));
        assertEquals(tuesday, ReferralBonuses.nextPayout(tuesday.minusNanos(1_000)));
        assertEquals(tuesday, ReferralBonuses.nextPayout(douala("2026-11-03T00:00:00")), "from midnight to 04:00, today's payout");
        for (String end : List.of("2026-11-02T00:00:00", "2026-11-02T10:00:00", "2026-11-02T23:30:00", "2026-11-02T23:59:59.999999")) {
            assertEquals(tuesday, ReferralBonuses.payoutOf(douala(end)), end);
        }
        assertEquals(tuesday.plus(Duration.ofDays(1)), ReferralBonuses.payoutOf(douala("2026-11-03T00:00:00")));
    }

    // ---- Locks and eligibility, recorded without a database ----

    private static final String A = "10000000-0000-0000-0000-000000000000", B = "20000000-0000-0000-0000-000000000000",
            C = "30000000-0000-0000-0000-000000000000", D = "40000000-0000-0000-0000-000000000000";
    private static final Instant END = Instant.parse("2026-12-06T10:00:00Z");

    @Test void accountsAreLockedOnceEachInAscendingIdOrderWhateverTheOrderGiven() {
        var jdbc = new Recording(Map.of());
        ReferralBonuses.lockInOrder(jdbc, "g", List.of(D, B, D, A));
        assertEquals(List.of("lock " + A, "lock " + B, "lock " + D), jdbc.calls);
    }

    /** Two rides whose referrers are crossed: both finishes take the referees, then the referrers, in the same order. */
    @Test void twoFinishesWithCrossedReferrersLockTheirAccountsInTheSameOrder() {
        // Ride 1: client D referred by A, driver C referred by B. Ride 2: client C referred by B, driver D referred by A.
        // Locked in the order of the parts (client's referrer first), ride 1 would take A then B and ride 2 B then A.
        var first = new Recording(Map.of(D, A, C, B));
        assertEquals(new ReferralBonuses.Referrers(A, B), ReferralBonuses.eligibleReferrersLocked(first, "g", D, C, 315, END));
        assertEquals(List.of("lock " + C, "lock " + D, "link " + D, "link " + C, "lock " + A, "lock " + B), first.locksAndLinks());

        var second = new Recording(Map.of(C, B, D, A));
        assertEquals(new ReferralBonuses.Referrers(B, A), ReferralBonuses.eligibleReferrersLocked(second, "g", C, D, 315, END));
        assertEquals(List.of("lock " + C, "lock " + D, "link " + C, "link " + D, "lock " + A, "lock " + B), second.locksAndLinks(),
                "the referees first, then the referrers, each in ascending id order");
    }

    /** R05: a course totally free for its client pays no bonus; the referees are still locked, no link is even read. */
    @Test void aRideTheClientDidNotPayHimselfOwesNoBonus() {
        var jdbc = new Recording(Map.of(C, A, D, B));
        assertEquals(new ReferralBonuses.Referrers(null, null), ReferralBonuses.eligibleReferrersLocked(jdbc, "g", C, D, 0, END));
        assertEquals(List.of("lock " + C, "lock " + D), jdbc.locksAndLinks());
        assertEquals(new ReferralBonuses.Referrers(null, null), ReferralBonuses.eligibleReferrersLocked(new Recording(Map.of(C, A, D, B)), "g", C, D, -5, END));
        assertEquals(new ReferralBonuses.Referrers(A, B), ReferralBonuses.eligibleReferrersLocked(new Recording(Map.of(C, A, D, B)), "g", C, D, 1, END),
                "one franc paid by the client is enough");
    }

    /** Records each statement; every account is ACTIVE and every referee had his first service a month before END. */
    private static final class Recording extends JdbcTemplate {
        private final Map<String, String> links;
        final List<String> calls = new ArrayList<>();
        Recording(Map<String, String> links) { this.links = links; }
        List<String> locksAndLinks() { return calls.stream().filter(c -> c.startsWith("lock ") || c.startsWith("link ")).toList(); }
        @Override @SuppressWarnings("unchecked") public <T> List<T> queryForList(String sql, Class<T> type, Object... args) {
            String account = (String) args[1];
            if (sql.contains("FROM identity_account") && sql.endsWith("FOR UPDATE")) {
                calls.add("lock " + account);
                return (List<T>) List.of("ACTIVE");
            }
            if (sql.contains("FROM referral_link")) {
                calls.add("link " + account);
                return links.containsKey(account) ? (List<T>) List.of(links.get(account)) : List.of();
            }
            throw new AssertionError(sql);
        }
        @Override @SuppressWarnings("unchecked") public <T> List<T> query(String sql, RowMapper<T> mapper, Object... args) {
            calls.add("first " + args[1]);
            return (List<T>) List.of(LocalDateTime.ofInstant(END.minusSeconds(30L * 86_400), ZoneOffset.UTC));
        }
    }
}
