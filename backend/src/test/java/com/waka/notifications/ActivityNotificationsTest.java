package com.waka.notifications;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZonedDateTime;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 13 December 2026: « 5 notifications minimum par jour et des notifications qui donnent envie de faire une
 * course ». The slots of a day (spread, never at night), the texts (warm, short, « tu », no em dash, no exclamation), and
 * what a notification may carry (codes and its own id, never a name or a place typed by someone).
 */
class ActivityNotificationsTest {
    private static final String PAUL = "6b0f3c2a-8d1e-4f5a-9b7c-2e4d6f8a0b1c", AMINA = "1c3e5a7b-9d2f-4b6a-8c0e-3f5a7b9d1e2c";
    private static final LocalDate MONDAY = LocalDate.of(2026, 12, 14);

    @Test void fiveSlotsADaySpreadBetweenEightAndTwentyAtLeastAQuarterOfTheirPartApart() {
        var settings = ActivityNotifications.Settings.DEFAULT;
        assertEquals(new ActivityNotifications.Settings(5, 8, 20, 100), settings, "the founder's minimum: five a day");
        List<Instant> slots = ActivityNotifications.slots(PAUL, MONDAY, settings);
        assertEquals(5, slots.size());
        Instant start = MONDAY.atTime(8, 0).atZone(ActivityNotifications.DOUALA).toInstant();
        for (int i = 0; i < slots.size(); i++) {
            Instant from = start.plus(Duration.ofMinutes(144L * i)), to = from.plus(Duration.ofMinutes(144));
            assertFalse(slots.get(i).isBefore(from.plus(Duration.ofMinutes(21))), "slot " + i + " after the first 15 % of its part");
            assertTrue(slots.get(i).isBefore(to.minus(Duration.ofMinutes(21))), "slot " + i + " before the last 15 %");
            if (i > 0) assertTrue(Duration.between(slots.get(i - 1), slots.get(i)).toMinutes() >= 43, "spread over the day");
        }
        assertEquals(slots, ActivityNotifications.slots(PAUL, MONDAY, settings), "the same moments at every round");
        assertNotEquals(slots, ActivityNotifications.slots(AMINA, MONDAY, settings), "each person their own moments");
        assertNotEquals(slots, ActivityNotifications.slots(PAUL, MONDAY.plusDays(1), settings).stream()
                .map(t -> t.minus(Duration.ofDays(1))).toList(), "and different ones each day");
    }

    @Test void neverAtNightWhateverTheSettingAndNoneWhenTheFounderChoosesZero() {
        for (int perDay = 1; perDay <= 10; perDay++) {
            for (int[] hours : new int[][] { { 7, 21 }, { 8, 20 }, { 19, 21 }, { 7, 9 } }) {
                var settings = new ActivityNotifications.Settings(perDay, hours[0], hours[1], 100);
                for (String person : List.of(PAUL, AMINA)) {
                    List<Instant> slots = ActivityNotifications.slots(person, MONDAY, settings);
                    assertEquals(perDay, slots.size());
                    for (Instant slot : slots) {
                        ZonedDateTime local = slot.atZone(ActivityNotifications.DOUALA);
                        assertTrue(local.getHour() >= hours[0] && local.getHour() < hours[1], perDay + " a day: " + local);
                        assertEquals(MONDAY, local.toLocalDate());
                    }
                    assertEquals(slots.stream().sorted().toList(), slots, "in order");
                    assertEquals(perDay, new HashSet<>(slots).size(), "never two at the same moment");
                }
            }
        }
        assertEquals(List.of(), ActivityNotifications.slots(PAUL, MONDAY, new ActivityNotifications.Settings(0, 8, 20, 100)));
        for (int[] bad : new int[][] { { 11, 8, 20, 100 }, { -1, 8, 20, 100 }, { 5, 6, 20, 100 }, { 5, 8, 22, 100 }, { 5, 12, 13, 100 },
                { 5, 20, 21, 100 }, { 5, 8, 20, 0 }, { 5, 8, 20, 1_000_001 } }) {
            assertFalse(ActivityNotifications.Settings.valid(bad[0], bad[1], bad[2], bad[3]), java.util.Arrays.toString(bad));
            assertThrows(IllegalArgumentException.class, () -> new ActivityNotifications.Settings(bad[0], bad[1], bad[2], bad[3]));
        }
    }

    @Test void theAlwaysTrueMessagesAreWarmShortAndWithoutFiguresInBothLanguages() {
        assertEquals(ActivityNotifications.WISH_VARIANTS, ActivityNotifications.WISHES_FR.length);
        assertEquals(ActivityNotifications.WISH_VARIANTS, ActivityNotifications.WISHES_EN.length);
        Set<String> titles = new HashSet<>();
        for (String[][] texts : List.of(ActivityNotifications.WISHES_FR, ActivityNotifications.WISHES_EN)) {
            for (String[] text : texts) {
                assertEquals(2, text.length);
                assertTrue(titles.add(text[0]), "never the same title twice: " + text[0]);
                assertTrue(text[0].length() <= 50 && text[1].length() <= 120, text[0]);
                for (String part : text) {
                    assertFalse(part.contains("\u2014") || part.contains("\u2013"), "no long dash: " + part);
                    assertFalse(part.contains("!"), "no exclamation: " + part);
                    assertFalse(part.matches(".*[0-9].*"), "no figure in an always-true message: " + part);
                }
            }
        }
        for (String[] text : ActivityNotifications.WISHES_FR) {
            String both = (text[0] + " " + text[1]).toLowerCase(java.util.Locale.FRENCH);
            assertFalse(both.matches(".*(?<![-\\p{L}])vous\\b.*"), "tutoiement: " + both);
            assertFalse(both.matches(".* [?:;].*"), "a no-break space before ? : ; in French: " + both);
        }
    }

    @Test void datesMoneyRushHoursAndTownsAreWrittenAsPeopleSayThem() {
        assertEquals("Aujourd'hui", ActivityNotifications.day(MONDAY, MONDAY, false));
        assertEquals("Demain", ActivityNotifications.day(MONDAY.plusDays(1), MONDAY, false));
        assertEquals("Samedi 19 décembre", ActivityNotifications.day(MONDAY.plusDays(5), MONDAY, false));
        assertEquals("Saturday 19 December", ActivityNotifications.day(MONDAY.plusDays(5), MONDAY, true));
        assertEquals("6 500 F", ActivityNotifications.money(6500, false));
        assertEquals("6,500 F", ActivityNotifications.money(6500, true));
        assertEquals("12 345", ActivityNotifications.number(12345, false));
        assertEquals("am", ActivityNotifications.rush(LocalTime.of(6, 30)));
        assertEquals("am", ActivityNotifications.rush(LocalTime.of(9, 29)));
        assertNull(ActivityNotifications.rush(LocalTime.of(9, 30)));
        assertNull(ActivityNotifications.rush(LocalTime.of(13, 0)));
        assertEquals("pm", ActivityNotifications.rush(LocalTime.of(16, 0)));
        assertNull(ActivityNotifications.rush(LocalTime.of(19, 30)));
        assertEquals("de Douala", ActivityNotifications.of("Douala"));
        assertEquals("d'Ebolowa", ActivityNotifications.of("Ebolowa"));
        assertEquals("d'Édéa", ActivityNotifications.of("Édéa"));
    }

    @Test void aNotificationCarriesItsKindAndItsOwnIdOnlyNeverATextTypedBySomeone() {
        var ok = new PushSender.Message("Envie de bouger ?", "Ta prochaine course est à quelques gestes.", "ride_wish",
                Map.of("id", "0f8e7d6c-5b4a-4392-8170-6f5e4d3c2b1a"), ActivityNotifications.CHANNEL, 3600, false);
        assertEquals("Message[ride_wish]", ok.toString(), "the texts never reach the logs");
        for (Map<String, String> bad : List.of(Map.of("id", "Rue de la Joie, Akwa"), Map.of("title", "x"), Map.of("id", "<script>"),
                Map.of("Nom", "Paul"))) {
            assertThrows(IllegalArgumentException.class, () -> new PushSender.Message("Titre", "Texte", "ride_wish", bad,
                    ActivityNotifications.CHANNEL, 3600, false), bad.toString());
        }
        assertThrows(IllegalArgumentException.class, () -> new PushSender.Message("T".repeat(81), "Texte", "ride_wish", Map.of(), null, 60, false));
        assertThrows(IllegalArgumentException.class, () -> new PushSender.Message("Titre", "Texte", "Ride Wish", Map.of(), null, 60, false));
    }

    /** K88: what is left to this person, in their language, with the last day in Douala; never what they spent. */
    @Test void theOfferOfTheMonthSaysWhatIsLeft() {
        var end = java.time.Instant.parse("2027-02-28T23:00:00Z");
        var one = new com.waka.finance.PromotionService.Monthly(java.util.UUID.randomUUID(), 1250, 3, 1, end);
        assertEquals("\u22121 250 F sur ta prochaine course, jusqu'au 28 février. Elle s'applique toute seule.",
                ActivityNotifications.monthlyOffer(one, false).body().replaceAll("[\\u00a0\\u202f]", " "));
        assertEquals("\u22121,250\u00a0F on your next ride, until 28 February. It applies by itself.", ActivityNotifications.monthlyOffer(one, true).body());
        var three = new com.waka.finance.PromotionService.Monthly(java.util.UUID.randomUUID(), 50, 3, 3, end);
        assertEquals("\u221250\u00a0F on your next 3 rides, until 28 February. It applies by itself.", ActivityNotifications.monthlyOffer(three, true).body());
        assertEquals(three.promotionId().toString(), ActivityNotifications.monthlyOffer(three, true).ref());
    }
}
