package com.waka.notifications;

import static org.junit.jupiter.api.Assertions.*;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import org.junit.jupiter.api.Test;

/** The rules of the driver alerts that need no database (the rest: AdmissionReviewMySqlVerificationTest). */
class DriverAlertsTest {
    @Test void theAreaIsKeptToAboutOneKilometreAndDistancesAreRight() {
        assertEquals(384, DriverAlerts.cell(new BigDecimal("3.848")));
        assertEquals(1150, DriverAlerts.cell(new BigDecimal("11.502")));
        assertEquals(-1, DriverAlerts.cell(new BigDecimal("-0.004")), "floor, also south of the equator");
        // Two neighbouring cells are about 1.1 km apart in Cameroon; 3 cells about 3.3 km (beyond the 3 km reach).
        double one = DriverAlerts.kilometres(384, 1150, 385, 1150), three = DriverAlerts.kilometres(384, 1150, 387, 1150);
        assertTrue(one > 1.0 && one < 1.2, "one cell: " + one);
        assertTrue(three > DriverAlerts.NEARBY_KM, "three cells north are beyond 3 km");
        assertTrue(DriverAlerts.kilometres(384, 1150, 386, 1151) <= DriverAlerts.NEARBY_KM);
        assertEquals(0, DriverAlerts.kilometres(384, 1150, 384, 1150), 1e-9);
    }

    @Test void townsMatchWithoutCaseAccentsOrTheSpotInTown() {
        assertEquals("yaounde", DriverAlerts.townKey("Yaoundé"));
        assertEquals("yaounde", DriverAlerts.townKey("  YAOUNDE , gare de Mvan"));
        assertEquals("yaounde", DriverAlerts.townKey("Yaoundé - Mvan"));
        assertEquals("douala", DriverAlerts.townKey("Douala (Akwa)"));
        assertEquals("ebolowa", DriverAlerts.townKey("Ébolowa"));
        assertEquals("bafoussam", DriverAlerts.townKey("bafoussam"));
        assertEquals("sangmelima", DriverAlerts.townKey("Sangmélima"));
        assertEquals("mont febe", DriverAlerts.townKey("Mont-Fébé"), "a dash inside a name keeps the name");
        // What an alert shows: the town as its reader typed it, without the spot in town.
        assertEquals("Yaoundé", DriverAlerts.town("Yaoundé, gare de Mvan"));
        assertEquals("Douala", DriverAlerts.town("Douala (Akwa)"));
        assertEquals("Douala", DriverAlerts.town("Douala, WhatsApp 6 99 00 00 00"), "nothing after the comma reaches a phone");
        assertEquals("", DriverAlerts.townKey("東京"), "a town without Latin letters has no key: such a request is refused");
    }

    @Test void aTownIsPlainTextOfTwoToSixtyCharacters() {
        assertEquals("Kribi", DriverAlerts.place("  Kribi  "));
        for (String bad : new String[] { null, "", "K", "<script>alert(1)</script>", "Douala\nYaoundé", "x".repeat(61),
                "Douala" + (char) 0x202E + "ruof", "Edéa" + (char) 0x0000, "12", "--", "" + (char) 0x3164 + (char) 0x3164,
                "Kribi" + (char) 0x2800 }) {
            assertThrows(DriverAlerts.AlertException.class, () -> DriverAlerts.place(bad), String.valueOf(bad));
        }
    }

    @Test void alertsSayTheEssentialInFrenchAndNothingAboutTheClient() {
        assertEquals("1" + (char) 0x202F + "080 F", DriverAlerts.money(1080));
        assertEquals("12" + (char) 0x202F + "500 F", DriverAlerts.money(12_500));
        assertEquals("600 F", DriverAlerts.money(600));
        assertEquals("samedi 12 décembre", DriverAlerts.dayText(LocalDate.of(2026, 12, 12)));
        assertThrows(IllegalArgumentException.class, () -> new PushSender.Alert("Titre", "Texte", "Bad Kind!", 30));
        assertThrows(IllegalArgumentException.class, () -> new PushSender.Alert("Titre", "Texte", "ride_proposal", 5));
        assertEquals("Alert[ride_proposal]", new PushSender.Alert("Titre", "Texte", "ride_proposal", 30).toString(), "no text in logs");
    }

    @Test void anUrgentAlertWakesThePhoneAndIsDroppedWhenTooLate() throws Exception {
        String urgent = new String(FcmPushSender.message("jeton-du-telephone", "Nouvelle course à 4 min", "Tu gagnes 1 080 F.",
                "ride_proposal", "HIGH", 30), StandardCharsets.UTF_8);
        assertTrue(urgent.contains("\"priority\":\"HIGH\""));
        assertTrue(urgent.contains("\"ttl\":\"30s\""));
        assertTrue(urgent.contains("\"kind\":\"ride_proposal\""));
        String reminder = new String(FcmPushSender.message("jeton-du-telephone", "Ouimoon", "Rappel"), StandardCharsets.UTF_8);
        assertTrue(reminder.contains("\"priority\":\"NORMAL\"") && reminder.contains("\"ttl\":\"86400s\"") && reminder.contains("\"kind\":\"reminder\""),
                "reminders keep their behaviour");
    }
}
