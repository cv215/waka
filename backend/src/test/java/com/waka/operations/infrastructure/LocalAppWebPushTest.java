package com.waka.operations.infrastructure;

import com.waka.notifications.NotificationService;
import com.waka.notifications.PushRouter;
import com.waka.notifications.PushSender;
import com.waka.notifications.WebPushSender;
import java.security.SecureRandom;
import java.time.Clock;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 13 December 2026 (« l'app ne crash pas »): the server starts when the website's notifications cannot be set
 * up (their key refused by the database) and when Firebase is not configured; only those functions are off.
 */
class LocalAppWebPushTest {
    private static final String ANDROID = "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001";

    private static java.security.KeyPair pair(SecureRandom random) {
        try {
            var generator = java.security.KeyPairGenerator.getInstance("EC");
            generator.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"), random);
            return generator.generateKeyPair();
        } catch (java.security.GeneralSecurityException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    @Test void withoutItsKeyTheWebsitesNotificationsAreOffAndTheServerStarts() {
        var random = new SecureRandom();
        WebPushSender off = assertDoesNotThrow(() -> LocalAppAssembly.webPush(() -> { throw new IllegalStateException("WEB_PUSH_KEY"); },
                Clock.systemUTC(), random));
        assertNull(off, "no sender: the key's route answers 503 and the app asks nothing");
        WebPushSender on = LocalAppAssembly.webPush(() -> pair(random), Clock.systemUTC(), random);
        assertNotNull(on);
        assertEquals(87, on.publicKey().length(), "65 bytes in Base64url");
    }

    @Test void withNeitherFirebaseNorTheWebsiteNothingIsTriedAndNothingBreaks() {
        // The assembly then gives the notifications no sender at all (a router needs one); the service knows it.
        assertThrows(IllegalArgumentException.class, () -> new PushRouter(null, null));
        // Without any sender, the service sends nothing and the rounds do nothing (ActivityNotificationsMySqlVerificationTest).
        var message = new PushSender.Message("Ouimoon", "Une course ?", "ride_wish", java.util.Map.of(), "ouimoon_activite", 600, false);
        // Firebase only, website off: an Android phone is reached, a browser is left aside (never forgotten).
        PushSender phonesOnly = new PushRouter((token, title, body) -> PushSender.Result.SENT, null);
        assertTrue(phonesOnly.serves(ANDROID));
        assertFalse(phonesOnly.serves("wp1.abc.def.ghi"));
        assertEquals(PushSender.Result.FAILED, phonesOnly.deliver("wp1.abc.def.ghi", message));
    }

    @Test void theWebsiteAloneCarriesTheRideAlertsWithoutFirebase() {
        // Founder, 15 December 2026 (« Sonnerie + notification »): a driver's or a client's browser is reached without Firebase;
        // an Android phone is then left aside, never tried (NotificationService.alertsConfigured, DriverAlerts).
        var random = new SecureRandom();
        WebPushSender web = LocalAppAssembly.webPush(() -> pair(random), Clock.systemUTC(), random);
        PushSender websiteOnly = new PushRouter(null, web);
        assertTrue(websiteOnly.serves(WebPushSender.PREFIX + ".abc.def.ghi"));
        assertFalse(websiteOnly.serves(ANDROID));
        assertEquals(PushSender.Result.FAILED, websiteOnly.alert(ANDROID, new PushSender.Alert("Ouimoon", "Ton chauffeur est là", "driver_arrived", 600)));
    }
}
