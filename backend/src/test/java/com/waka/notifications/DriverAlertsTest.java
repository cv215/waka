package com.waka.notifications;

import static org.junit.jupiter.api.Assertions.*;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.util.List;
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

    /** The owner of an account learns that its address changed, and what to do when it was not them. */
    @Test void aChangedAddressIsToldWithoutAnyAddressOfTheAccount() {
        var alert = DriverAlerts.addressChangedAlert();
        assertEquals("L’adresse e-mail de ton compte a changé", alert.title());
        assertEquals("C’est toi ? Tout va bien. Sinon, écris vite à assistance@ouimoon.com.", alert.body());
        assertEquals("ouimoon_activite", PushSender.channelOf(alert.kind()));
    }

    /** K86 (22 December 2026): the answer of the assistance, in words anybody may read on a locked phone. */
    @Test void theAnswerToAReportNeverSaysWhatItIsAbout() {
        for (var alert : List.of(DriverAlerts.answeredAlert(), DriverAlerts.decidedAlert(), DriverAlerts.refundRefusedAlert(), DriverAlerts.lostItemAlert(true),
                DriverAlerts.lostItemAlert(false))) {
            assertEquals("ouimoon_activite", PushSender.channelOf(alert.kind()), "silent");
            assertTrue(alert.body().contains("Activité"), alert.body());
            String all = (alert.title() + " " + alert.body()).toLowerCase(java.util.Locale.ROOT);
            assertFalse(all.contains("sécurité") || all.contains("espèces") || all.contains("signalement"), all);
        }
        assertEquals("3" + (char) 0x202F + "000 F sont revenus sur ton crédit Ouimoon.", DriverAlerts.refundGrantedAlert(3000).body());
        assertEquals("3" + (char) 0x202F + "000 F sont repris sur tes gains. Ouvre Ouimoon, dans « Activité », pour lire pourquoi.",
                DriverAlerts.shareTakenAlert(3000).body());
    }

    /** Founder, 22 December 2026: the stopover and the delay of a voyage, in the words of the design, silent. */
    @Test void aStopoverAndADelayAreToldWithTheNameOfTheListOnly() {
        var atStop = DriverAlerts.stopoverAlert("Edéa", java.time.Instant.parse("2026-12-23T08:05:00Z"));
        assertEquals("Ton chauffeur est arrivé à Edéa, reprise de la route vers 9 h 05.", atStop.body(), "Cameroon time");
        assertEquals("ouimoon_activite", PushSender.channelOf(atStop.kind()));
        assertEquals("Ton chauffeur est arrivé à ton point de montée, reprise de la route vers 9 h 05.",
                DriverAlerts.stopoverAlert(null, java.time.Instant.parse("2026-12-23T08:05:00Z")).body(), "a typed place is never shown");
        var late = DriverAlerts.lateAlert("Douala", 25, java.time.Instant.parse("2026-12-23T10:15:00Z"));
        assertEquals("Retard d’environ 25 min : arrivée à Douala vers 11 h 15.", late.body());
        assertEquals("ouimoon_activite", PushSender.channelOf(late.kind()));
        assertEquals("Retard d’environ 25 min : arrivée vers 11 h 15.", DriverAlerts.lateAlert(null, 25, java.time.Instant.parse("2026-12-23T10:15:00Z")).body());
    }

    /** K82 (audit of 21 December 2026): the candidate learns each decision, silently, and a locked phone never shows the reason. */
    @Test void aDecisionOnAFileIsToldWithFixedWordsOnly() {
        assertEquals("Ton dossier chauffeur est accepté", DriverAlerts.fileAlert("approve").title());
        assertEquals("Ton dossier chauffeur n’est pas accepté", DriverAlerts.fileAlert("refuse").title());
        assertEquals("Ton dossier chauffeur est à corriger", DriverAlerts.fileAlert("request_correction").title());
        for (String action : new String[] { "approve", "refuse", "request_correction" }) {
            var alert = DriverAlerts.fileAlert(action);
            assertEquals("ouimoon_activite", PushSender.channelOf(alert.kind()), "only the rides ring");
            assertTrue(alert.body().contains("Ouvre Ouimoon"), action);
        }
        assertThrows(IllegalArgumentException.class, () -> DriverAlerts.fileAlert("grant"));
    }

    /** Audit of 21 December 2026: declared absent, the passenger learns what comes back and that he may contest it. */
    @Test void anAbsentPassengerIsToldWhatComesBackAndThatHeMayContest() {
        var absent = DriverAlerts.absentAlert(4200);
        assertEquals("Tu récupères 4" + (char) 0x202F + "200 F dans ton crédit Ouimoon. Tu étais au rendez-vous ? Tu as 48 h pour contester, dans Voyages.",
                absent.body());
        assertEquals("ouimoon_activite", PushSender.channelOf(absent.kind()), "silent, as every voyage");
    }

    /** Founder, 15 December 2026: « les notifications sonores et les rappels sonores c'est que pour une course ». */
    /** Founder, 30 December 2026: something left in the car. Never a name nor a word somebody typed: these reach a locked screen. */
    @Test void aCallAfterTheRideSaysFixedWordsOnly() {
        var ring = DriverAlerts.clientRingAlert();
        assertEquals("Ton client a oublié quelque chose", ring.title());
        assertEquals("client_ring", ring.kind());
        assertEquals("Message de ton client", DriverAlerts.afterRideMessageAlert(true).title());
        assertEquals("Message de ton chauffeur", DriverAlerts.afterRideMessageAlert(false).title());
        assertEquals("ride_message", DriverAlerts.afterRideMessageAlert(false).kind());
        assertEquals("ouimoon_activite", PushSender.channelOf("ride_message"));
    }

    /** Founder, 31 December 2026: a voice call. No name on a locked screen; the missed call takes the place of the ringing one. */
    @Test void aVoiceCallRingsAsLongAsItWaitsAndTheMissedOneReplacesIt() throws Exception {
        var call = DriverAlerts.callAlert(true);
        assertEquals("Ton client t’appelle", call.title());
        assertEquals("Ton chauffeur t’appelle", DriverAlerts.callAlert(false).title());
        assertEquals(45, call.ttlSeconds());
        assertEquals("Ton chauffeur a essayé de t’appeler.", DriverAlerts.missedCallAlert(false).body());
        for (var alert : java.util.List.of(call, DriverAlerts.missedCallAlert(true))) {
            assertTrue(new String(FcmPushSender.message("jeton-du-telephone", alert.title(), alert.body(), alert.kind(), "HIGH", alert.ttlSeconds(),
                    java.util.Map.of(), PushSender.channelOf(alert.kind())), StandardCharsets.UTF_8).contains("\"tag\":\"ride_call\""), alert.kind());
        }
        // The end of a ride rings several times (1 January 2027): one notification on the phone, never a pile of the same question.
        for (String kind : new String[] { "arrival_question", "ride_end" }) {
            assertTrue(new String(FcmPushSender.message("jeton-du-telephone", "Titre", "Texte", kind, "HIGH", 240, java.util.Map.of(), PushSender.channelOf(kind)),
                    StandardCharsets.UTF_8).contains("\"tag\":\"" + kind + "\""), kind);
        }
        assertFalse(new String(FcmPushSender.message("jeton-du-telephone", "Titre", "Texte"), StandardCharsets.UTF_8).contains("\"tag\""));
        // Rung again, on Android only: the website's worker rings by itself, and would start again from the beginning.
        assertFalse(PushSender.RINGING.contains(PushSender.CALL_AGAIN));
        assertEquals(PushSender.Result.SENT, new PushRouter(null, new WebPushSender(WebPushSender.generate(new java.security.SecureRandom()),
                "https://ouimoon.com", java.time.Clock.systemUTC(), new java.security.SecureRandom())).alert(WebPushSender.PREFIX + "illisible",
                new PushSender.Alert(call.title(), call.body(), PushSender.CALL_AGAIN, 33)), "nothing goes out to a browser");
    }

    @Test void onlyTheRidesRingOnThePhoneAndTheWebsiteAgrees() throws Exception {
        for (String kind : new String[] { "ride_proposal", "nearby_client", "driver_near", "driver_arrived", "driver_found", "client_ring", "ride_call", "arrival_question", "ride_end" }) {
            assertEquals("ouimoon_course", PushSender.channelOf(kind), kind);
        }
        for (String kind : new String[] { "voyage_match", "voyage_request", "reminder", "ride_wish", "city_moment", "weekly_rides", "voyage_seats",
                "drivers_nearby", "first_ride", "ride_paid", "ride_cancelled", "ride_reminder", "ride_closed", "voyage_paid", "voyage_cancelled", "no_driver", "ride_message", "missed_call", "arrival_soon", "ride_waiting", "ride_settled" }) {
            assertEquals("ouimoon_activite", PushSender.channelOf(kind), kind);
        }
        assertTrue(new String(FcmPushSender.message("jeton-du-telephone", "Titre", "Texte"), StandardCharsets.UTF_8).contains("\"channel_id\":\"ouimoon_activite\""));
        // The website's worker keeps the same list.
        String worker = java.nio.file.Files.readString(java.nio.file.Path.of("..", "apps", "mobile", "web", "push-sw.js"));
        var list = java.util.regex.Pattern.compile("const RINGING = \\[([^\\]]+)]").matcher(worker);
        assertTrue(list.find());
        assertEquals(PushSender.RINGING, java.util.Arrays.stream(list.group(1).split(",")).map(k -> k.trim().replace("'", ""))
                .collect(java.util.stream.Collectors.toSet()));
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
