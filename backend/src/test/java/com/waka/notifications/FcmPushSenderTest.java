package com.waka.notifications;

import com.sun.net.httpserver.HttpServer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;

/** K45: Google's token service and Firebase are played on 127.0.0.1 with a key made for the test; nothing leaves this computer. */
class FcmPushSenderTest {
    private static final JsonMapper JSON = new JsonMapper();
    private static final String SERVICE = "ouimoon-rappels@ouimoon-app.iam.gserviceaccount.com";
    private static final String PHONE = "eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-etoa-0123456789";
    private HttpServer server;
    private final List<String> assertions = new ArrayList<>(), sends = new ArrayList<>(), bearers = new ArrayList<>();
    private final AtomicInteger tokenCalls = new AtomicInteger();
    private final AtomicReference<Integer> sendStatus = new AtomicReference<>(200);
    private final AtomicReference<String> sendAnswer = new AtomicReference<>("{\"name\":\"projects/ouimoon-app/messages/1\"}");
    private final MutableClock clock = new MutableClock();
    private KeyPair keys;

    @AfterEach void stop() { if (server != null) server.stop(0); }

    @Test void signsOneShortJwtThenSendsWithTheCachedAccessToken() throws Exception {
        var sender = sender();
        assertEquals(PushSender.Result.SENT, sender.send(PHONE, "Ouimoon", "Besoin de te déplacer ?"));
        assertEquals(PushSender.Result.SENT, sender.send(PHONE, "Ouimoon", "Encore"));
        assertEquals(1, tokenCalls.get(), "the access token is kept for its lifetime");
        String jwt = assertions.getFirst();
        String[] parts = jwt.split("\\.");
        assertEquals(3, parts.length);
        Signature check = Signature.getInstance("SHA256withRSA");
        check.initVerify(keys.getPublic());
        check.update((parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII));
        assertTrue(check.verify(Base64.getUrlDecoder().decode(parts[2])), "signed by the service account's key");
        var claims = JSON.readTree(Base64.getUrlDecoder().decode(parts[1]));
        assertEquals(SERVICE, claims.get("iss").asString());
        assertEquals("https://www.googleapis.com/auth/firebase.messaging", claims.get("scope").asString());
        assertEquals("https://oauth2.googleapis.com/token", claims.get("aud").asString());
        assertEquals(3600, claims.get("exp").asLong() - claims.get("iat").asLong());

        var message = JSON.readTree(sends.getFirst()).get("message");
        assertEquals(PHONE, message.get("token").asString());
        assertEquals("Ouimoon", message.get("notification").get("title").asString());
        assertEquals("NORMAL", message.get("android").get("priority").asString());
        assertEquals("Bearer jeton-acces-local", bearers.getFirst());
        assertFalse(sends.getFirst().contains("PRIVATE"), "the key never travels");

        clock.now = clock.now.plusSeconds(3400);
        sender.send(PHONE, "Ouimoon", "Plus tard");
        assertEquals(2, tokenCalls.get(), "renewed before it ends");
    }

    @Test void aPhoneThatIsGoneIsSaidSoAndOtherErrorsAreRetriedLater() throws Exception {
        var sender = sender();
        sendStatus.set(404); sendAnswer.set("{\"error\":{\"status\":\"NOT_FOUND\",\"details\":[{\"errorCode\":\"UNREGISTERED\"}]}}");
        assertEquals(PushSender.Result.GONE, sender.send(PHONE, "Ouimoon", "x"));
        sendStatus.set(404); sendAnswer.set("{\"error\":{\"code\":404,\"message\":\"Requested entity was not found.\",\"status\":\"NOT_FOUND\"}}");
        assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"), "a wrong project or a disabled API never erases the phones");
        sendStatus.set(400); sendAnswer.set("{\"error\":{\"message\":\"The registration token is not a valid FCM registration token\"}}");
        assertEquals(PushSender.Result.GONE, sender.send(PHONE, "Ouimoon", "x"));
        sendStatus.set(400); sendAnswer.set("{\"error\":{\"message\":\"Invalid JSON payload\"}}");
        assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"), "our own mistake never forgets a phone");
        sendStatus.set(503);
        assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"));
        sendStatus.set(401);
        assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"));
        int before = tokenCalls.get();
        sendStatus.set(200);
        assertEquals(PushSender.Result.SENT, sender.send(PHONE, "Ouimoon", "x"));
        assertEquals(before + 1, tokenCalls.get(), "a refused access token is asked again");
        assertEquals(PushSender.Result.FAILED, sender.send(null, "Ouimoon", "x"));
    }

    /**
     * Founder, 14 December 2026 (« Oui, corrige-les »): a phone is forgotten at once only when Google says its token is
     * gone or invalid; a token of another Firebase project is refused for that phone only; an outage, a quota or a slow
     * answer forgets nothing, and only an accepted notification proves that Firebase works.
     */
    @Test void onlyGoogleSayingTheTokenIsGoneForgetsAPhoneAndAnOutageForgetsNothing() throws Exception {
        var sender = sender();
        var since = clock.instant();
        sendStatus.set(400); sendAnswer.set("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"details\":[{\"fieldViolations\":"
                + "[{\"field\":\"message.token\",\"description\":\"Invalid value\"}]}]}}");
        assertEquals(PushSender.Result.GONE, sender.send(PHONE, "Ouimoon", "x"), "INVALID_ARGUMENT about the token");
        sendStatus.set(400); sendAnswer.set("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"message\":\"Invalid value at 'message.android.ttl'\"}}");
        assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"), "INVALID_ARGUMENT about our message: the phone stays");
        int tokens = tokenCalls.get();
        sendStatus.set(403); sendAnswer.set("{\"error\":{\"code\":403,\"status\":\"PERMISSION_DENIED\",\"details\":[{\"errorCode\":\"SENDER_ID_MISMATCH\"}]}}");
        assertEquals(PushSender.Result.REFUSED, sender.send(PHONE, "Ouimoon", "x"), "another project's token: refused for this phone only");
        for (int status : new int[] { 429, 500, 503 }) {
            sendStatus.set(status); sendAnswer.set("{\"error\":{\"code\":" + status + "}}");
            assertEquals(PushSender.Result.FAILED, sender.send(PHONE, "Ouimoon", "x"), "a passing error: " + status);
        }
        assertEquals(tokens, tokenCalls.get(), "the access token was fine: kept");
        assertFalse(sender.deliveredSince(PHONE, "reminder", since), "nothing accepted yet: no proof that Firebase works");
        clock.now = clock.now.plusSeconds(60);
        sendStatus.set(200); sendAnswer.set("{\"name\":\"projects/ouimoon-app/messages/2\"}");
        assertEquals(PushSender.Result.SENT, sender.send(PHONE, "Ouimoon", "x"));
        assertTrue(sender.deliveredSince(PHONE, "reminder", since));
        assertFalse(sender.deliveredSince(PHONE, "ride_offer", since), "a ride alert refused is never excused by a reminder");
        assertFalse(sender.deliveredSince(PHONE, "reminder", clock.instant().plusSeconds(1)), "nothing accepted after that");
        assertFalse(sender.deliveredSince(PHONE, "reminder", null));
        // Firebase out of reach (no answer at all): a passing error, nothing forgotten.
        var unreachable = new FcmPushSender(URI.create("http://127.0.0.1:9/token"), URI.create("http://127.0.0.1:9/send"), SERVICE, pem(), clock,
                Duration.ofSeconds(2));
        assertEquals(PushSender.Result.FAILED, unreachable.send(PHONE, "Ouimoon", "x"));
        assertEquals(PushSender.Result.FAILED, unreachable.alert(PHONE, new PushSender.Alert("Ouimoon", "Une course", "ride_offer", 60)));
    }

    @Test void aWrongServiceAccountIsRefusedAtStartWithoutSayingWhy() throws Exception {
        keys = rsa();
        assertThrows(IllegalArgumentException.class, () -> new FcmPushSender(URI.create("http://127.0.0.1:9/t"), URI.create("http://127.0.0.1:9/s"),
                "pirate@example.com", pem(), clock, Duration.ofSeconds(2)));
        var error = assertThrows(IllegalArgumentException.class, () -> new FcmPushSender(URI.create("http://127.0.0.1:9/t"),
                URI.create("http://127.0.0.1:9/s"), SERVICE, "pas une cle", clock, Duration.ofSeconds(2)));
        assertEquals("INVALID_PUSH_CONFIGURATION", error.getMessage());
        assertEquals("FcmPushSender[REDACTED]", sender().toString());
    }

    private FcmPushSender sender() throws Exception {
        if (keys == null) keys = rsa();
        server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        server.createContext("/token", exchange -> {
            tokenCalls.incrementAndGet();
            String form = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
            for (String pair : form.split("&")) if (pair.startsWith("assertion=")) assertions.add(URLDecoder.decode(pair.substring(10), StandardCharsets.UTF_8));
            byte[] answer = "{\"access_token\":\"jeton-acces-local\",\"expires_in\":3599,\"token_type\":\"Bearer\"}".getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(200, answer.length);
            exchange.getResponseBody().write(answer);
            exchange.close();
        });
        server.createContext("/send", exchange -> {
            bearers.add(exchange.getRequestHeaders().getFirst("Authorization"));
            sends.add(new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            byte[] answer = sendAnswer.get().getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(sendStatus.get(), answer.length);
            exchange.getResponseBody().write(answer);
            exchange.close();
        });
        server.start();
        String base = "http://127.0.0.1:" + server.getAddress().getPort();
        return new FcmPushSender(URI.create(base + "/token"), URI.create(base + "/send"), SERVICE, pem(), clock, Duration.ofSeconds(5));
    }

    private static KeyPair rsa() throws Exception {
        var generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        return generator.generateKeyPair();
    }

    private String pem() {
        return "-----BEGIN PRIVATE KEY-----\n" + Base64.getMimeEncoder(64, "\n".getBytes(StandardCharsets.US_ASCII))
                .encodeToString(keys.getPrivate().getEncoded()) + "\n-----END PRIVATE KEY-----\n";
    }

    private static final class MutableClock extends Clock {
        Instant now = Instant.parse("2026-12-05T10:00:00Z");
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    }
}
