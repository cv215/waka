package com.waka.identity.admin;

import com.waka.identity.admin.AdminOverview.Period;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** K103: the bars of each period, today included, with no gap and no overlap, whatever the calendar does. */
class AdminOverviewPeriodTest {
    private static List<LocalDate> bars(Period period, LocalDate today) {
        List<LocalDate> bars = new ArrayList<>();
        for (LocalDate bar = period.from(today); !bar.isAfter(today); bar = period.next(bar)) bars.add(bar);
        return bars;
    }

    @Test void everyDayOfTwoYearsHasItsBars() {
        for (LocalDate day = LocalDate.of(2027, 1, 1); day.isBefore(LocalDate.of(2029, 1, 1)); day = day.plusDays(1)) {
            assertEquals(7, bars(Period.WEEK, day).size());
            assertEquals(30, bars(Period.MONTH, day).size());
            assertEquals(12, bars(Period.YEAR, day).size(), "twelve months on " + day);
            for (Period period : Period.values()) {
                var bars = bars(period, day);
                assertEquals(period.bar(day), bars.getLast(), "today is in the last bar");
                assertEquals(bars.getFirst(), period.bar(period.from(day)), "the first bar is whole");
            }
        }
    }

    @Test void theTimeBeforeStopsAtTheSameHour() {
        var now = ZonedDateTime.of(2028, 2, 29, 15, 30, 0, 0, ZoneId.of("Africa/Douala"));
        assertEquals(now.minusDays(7), Period.WEEK.before(now));
        assertEquals(now.minusDays(30), Period.MONTH.before(now));
        assertEquals(ZonedDateTime.of(2027, 2, 28, 15, 30, 0, 0, now.getZone()), Period.YEAR.before(now), "no 29 February the year before");
        for (Period period : Period.values()) {
            var start = period.from(now.toLocalDate()).atStartOfDay(now.getZone());
            assertTrue(!period.before(now).isAfter(start), "the time before never overlaps the period itself");
        }
    }
}
