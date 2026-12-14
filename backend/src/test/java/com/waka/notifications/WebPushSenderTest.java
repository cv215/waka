package com.waka.notifications;

import java.net.URI;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.interfaces.ECPrivateKey;
import java.security.interfaces.ECPublicKey;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.Base64;
import java.util.Map;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Standard Web Push (founder, 13 December 2026, « Site + Android »): the encryption is checked against the example of
 * RFC 8291 (Appendix A), byte for byte; the signature for the push services against RFC 8292; a token can only name a
 * known push service (security point: the server never calls an address a person chose).
 */
class WebPushSenderTest {
    private static final Base64.Decoder D = Base64.getUrlDecoder();
    private static final Base64.Encoder E = Base64.getUrlEncoder().withoutPadding();

    /** RFC 8291, Appendix A: the same keys, salt and secret give exactly the RFC's message. */
    @Test void theEncryptionGivesExactlyTheExampleOfRfc8291() throws Exception {
        byte[] plaintext = "When I grow up, I want to be a watermelon".getBytes(StandardCharsets.UTF_8);
        KeyPair sender = new KeyPair(WebPushSender.publicKey(D.decode("BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8")),
                WebPushSender.privateKey(D.decode("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")));
        var browser = new WebPushSender.Subscription(URI.create("https://fcm.googleapis.com/fcm/send/exemple"),
                D.decode("BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"), D.decode("BTBZMqHH6r4Tts7J_aSIgg"));
        byte[] body = WebPushSender.encrypt(plaintext, browser, sender, D.decode("DGv6ra1nlYgDCS1FRnbzlw"));
        assertEquals("DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN",
                E.encodeToString(body));
    }

    /** A browser with its own keys reads exactly what was sent; nobody else can. */
    @Test void onlyTheBrowserReadsTheMessage() throws Exception {
        var random = new SecureRandom();
        KeyPair browserKeys = WebPushSender.generate(random);
        byte[] auth = new byte[16];
        random.nextBytes(auth);
        var subscription = new WebPushSender.Subscription(URI.create("https://web.push.apple.com/QGuQyavXutnMH_exemple"),
                WebPushSender.raw((ECPublicKey) browserKeys.getPublic()), auth);
        var message = new PushSender.Message("Des chauffeurs près de toi", "4 chauffeurs sont en ligne près de ton dernier départ.", "activity",
                Map.of("type", "drivers_nearby", "id", "1f0c9b2e-5d1a-4f7e-9c33-0a8d2b6e4f10"), "ouimoon_activite", 3600, false);
        byte[] body = WebPushSender.encrypt(WebPushSender.payload(message), subscription, WebPushSender.generate(random), new byte[16]);
        JsonNode read = new JsonMapper().readTree(decrypt(body, browserKeys, auth));
        assertEquals("Des chauffeurs près de toi", read.get("title").asString());
        assertEquals("drivers_nearby", read.get("type").asString());
        assertEquals("activity", read.get("kind").asString());
        byte[] otherAuth = auth.clone();
        otherAuth[0] ^= 1;
        assertThrows(Exception.class, () -> decrypt(body, browserKeys, otherAuth), "another secret cannot open it");
        assertFalse(new String(body, StandardCharsets.ISO_8859_1).contains("chauffeurs"), "the push service sees no text");
    }

    /** RFC 8292: a short JWT for the push service's origin, signed ES256 (64 bytes), that the public key verifies. */
    @Test void theSignatureNamesThePushServiceAndOuimoonAndIsShortLived() throws Exception {
        var random = new SecureRandom();
        KeyPair vapid = WebPushSender.generate(random);
        Clock clock = Clock.fixed(Instant.parse("2026-12-13T10:00:00Z"), ZoneOffset.UTC);
        var sender = new WebPushSender(vapid, "https://ouimoon.com", clock, random);
        String jwt = sender.jwt(URI.create("https://fcm.googleapis.com/fcm/send/abc:def"));
        String[] parts = jwt.split("\\.");
        assertEquals(3, parts.length);
        JsonNode header = new JsonMapper().readTree(D.decode(parts[0])), claims = new JsonMapper().readTree(D.decode(parts[1]));
        assertEquals("ES256", header.get("alg").asString());
        assertEquals("https://fcm.googleapis.com", claims.get("aud").asString());
        assertEquals("https://ouimoon.com", claims.get("sub").asString());
        assertEquals(Instant.parse("2026-12-13T22:00:00Z").getEpochSecond(), claims.get("exp").asLong(), "12 hours, under the 24 allowed");
        byte[] signature = D.decode(parts[2]);
        assertEquals(64, signature.length);
        Signature verify = Signature.getInstance("SHA256withECDSAinP1363Format");
        verify.initVerify(vapid.getPublic());
        verify.update((parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII));
        assertTrue(verify.verify(signature));
        assertEquals(87, sender.publicKey().length());
        assertEquals(65, D.decode(sender.publicKey()).length);
    }

    /** Security: a token only ever names a known push service, over https on 443, with a real key. */
    /**
     * Security review of 13 December 2026: only « gone » forgets a browser; a refusal of one subscription is neither an
     * outage (which would hold back everyone's notifications) nor a reason to forget it (a fault of ours would wipe them all).
     */
    @Test void whatThePushServiceAnswersMeans() {
        for (int status : new int[] { 200, 201, 202 }) assertEquals(PushSender.Result.SENT, WebPushSender.outcome(status));
        for (int status : new int[] { 404, 410 }) assertEquals(PushSender.Result.GONE, WebPushSender.outcome(status));
        for (int status : new int[] { 301, 302, 400, 401, 403, 413 }) assertEquals(PushSender.Result.REFUSED, WebPushSender.outcome(status), "" + status);
        for (int status : new int[] { 429, 500, 502, 503, 0, 204 }) assertEquals(PushSender.Result.FAILED, WebPushSender.outcome(status), "" + status);
    }

    /**
     * Founder, 13 December 2026 (« l'app ne crash pas »): a push service that is slow, unreachable or broken never throws
     * into the round; its answer only says whether to try again later (failed) or forget the browser (gone).
     */
    @Test void aSlowBrokenOrUnreachablePushServiceNeverBreaksTheSending() throws Exception {
        var random = new SecureRandom();
        KeyPair browserKeys = WebPushSender.generate(random);
        byte[] auth = new byte[16];
        random.nextBytes(auth);
        String token = WebPushSender.token("https://fcm.googleapis.com/fcm/send/dXk2ZmJhc2U6QVBBOTFiSHFM",
                WebPushSender.raw((ECPublicKey) browserKeys.getPublic()), auth);
        var message = new PushSender.Message("Ouimoon", "Une course ?", "ride_wish", Map.of(), "ouimoon_activite", 600, false);
        Clock clock = Clock.fixed(Instant.parse("2026-12-14T09:00:00Z"), ZoneOffset.UTC);
        KeyPair vapid = WebPushSender.generate(random);
        java.util.function.Function<Answer, WebPushSender> sender = answer -> new WebPushSender(vapid, "https://ouimoon.com", clock, random,
                new FakeHttp(answer), java.time.Duration.ofSeconds(10));
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.status(503)).deliver(token, message), "service down");
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.status(500)).deliver(token, message));
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.status(429)).deliver(token, message), "too many: later");
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.failing(new java.net.http.HttpTimeoutException("slow"))).deliver(token, message),
                "too slow: given up after the deadline");
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.failing(new java.net.ConnectException("refused"))).deliver(token, message));
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.failing(new IllegalStateException("broken client"))).deliver(token, message));
        assertEquals(PushSender.Result.GONE, sender.apply(Answer.status(410)).deliver(token, message), "expired: forgotten");
        assertEquals(PushSender.Result.GONE, sender.apply(Answer.status(404)).deliver(token, message));
        assertEquals(PushSender.Result.SENT, sender.apply(Answer.status(201)).deliver(token, message));
        assertEquals(PushSender.Result.GONE, sender.apply(Answer.status(201)).deliver("wp1.abimé", message), "an unreadable token");
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.status(201)).deliver(token, null));
        Thread.currentThread().interrupt(); // a server stopping in the middle of a round
        assertEquals(PushSender.Result.FAILED, sender.apply(Answer.failing(new InterruptedException())).deliver(token, message));
        assertTrue(Thread.interrupted(), "the stop is passed on");
    }

    /**
     * Founder, 14 December 2026 (« Oui, corrige-les »): expired or unknown (404, 410) is forgotten at once; a passing
     * error (429, 5xx, too slow, unreachable) forgets nothing; and only a notification the push service accepted proves
     * that it works, which a subscription it keeps refusing needs before being forgotten.
     */
    @Test void onlyAnAcceptedNotificationProvesThatThePushServiceWorks() throws Exception {
        var random = new SecureRandom();
        KeyPair browserKeys = WebPushSender.generate(random);
        byte[] auth = new byte[16];
        random.nextBytes(auth);
        String token = WebPushSender.token("https://updates.push.services.mozilla.com/wpush/v2/gAAAAABexemple",
                WebPushSender.raw((ECPublicKey) browserKeys.getPublic()), auth);
        var message = new PushSender.Message("Ouimoon", "Une course ?", "ride_wish", Map.of(), "ouimoon_activite", 600, false);
        var now = new java.util.concurrent.atomic.AtomicReference<>(Instant.parse("2026-12-14T09:00:00Z"));
        Clock clock = new Clock() {
            @Override public java.time.ZoneId getZone() { return ZoneOffset.UTC; }
            @Override public Clock withZone(java.time.ZoneId zone) { return this; }
            @Override public Instant instant() { return now.get(); }
        };
        var answer = new java.util.concurrent.atomic.AtomicReference<>(Answer.status(503));
        var sender = new WebPushSender(WebPushSender.generate(random), "https://ouimoon.com", clock, random, new FakeHttp(answer::get),
                java.time.Duration.ofSeconds(10));
        Instant since = now.get();
        for (Answer passing : new Answer[] { Answer.status(503), Answer.status(500), Answer.status(429),
                Answer.failing(new java.net.http.HttpTimeoutException("slow")), Answer.failing(new java.net.ConnectException("refused")) }) {
            answer.set(passing);
            assertEquals(PushSender.Result.FAILED, sender.deliver(token, message), "a passing error forgets nothing");
        }
        answer.set(Answer.status(403));
        assertEquals(PushSender.Result.REFUSED, sender.deliver(token, message), "refused for this subscription only");
        answer.set(Answer.status(410));
        assertEquals(PushSender.Result.GONE, sender.deliver(token, message), "expired: forgotten at once");
        assertFalse(sender.deliveredSince(token, "ride_wish", since), "nothing accepted: no proof that the push service works");
        now.set(now.get().plusSeconds(60));
        answer.set(Answer.status(201));
        assertEquals(PushSender.Result.SENT, sender.deliver(token, message));
        assertTrue(sender.deliveredSince(token, "ride_wish", since));
        assertFalse(sender.deliveredSince(token, "ride_offer", since), "a ride alert refused is never excused by an activity notification");
        assertFalse(sender.deliveredSince(token, null, since));
        assertFalse(sender.deliveredSince(token, "ride_wish", now.get().plusSeconds(1)), "nothing accepted after that");
        assertFalse(sender.deliveredSince(token, "ride_wish", null));
        String apple = WebPushSender.token("https://web.push.apple.com/QGuQyavXutnMH_exemple", WebPushSender.raw((ECPublicKey) browserKeys.getPublic()), auth);
        assertFalse(sender.deliveredSince(apple, "ride_wish", since), "Mozilla accepting its own proves nothing about Apple");
        assertFalse(sender.deliveredSince("wp1.abimé", "ride_wish", since), "an unreadable token proves nothing");
        String appleElsewhere = WebPushSender.token("https://api.push.apple.com/3/autre", WebPushSender.raw((ECPublicKey) browserKeys.getPublic()), auth);
        assertEquals(PushSender.Result.SENT, sender.deliver(apple, message));
        assertTrue(sender.deliveredSince(appleElsewhere, "ride_wish", since), "Apple's hosts are one service");
        var router = new PushRouter(null, sender);
        assertTrue(router.deliveredSince(token, "ride_wish", since), "the router asks the website's sender");
        assertFalse(router.deliveredSince("eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-etoa-0123456789", "ride_wish", since), "no Firebase: no proof");
    }

    private record Answer(int status, Exception failure) {
        static Answer status(int status) { return new Answer(status, null); }
        static Answer failing(Exception failure) { return new Answer(0, failure); }
    }

    /** A push service played here: an answer, or a failure as the real client would throw it. */
    private static final class FakeHttp extends java.net.http.HttpClient {
        private final java.util.function.Supplier<Answer> answers;
        FakeHttp(Answer answer) { this(() -> answer); }
        FakeHttp(java.util.function.Supplier<Answer> answers) { this.answers = answers; }
        @Override public java.util.Optional<java.net.CookieHandler> cookieHandler() { return java.util.Optional.empty(); }
        @Override public java.util.Optional<java.time.Duration> connectTimeout() { return java.util.Optional.empty(); }
        @Override public Redirect followRedirects() { return Redirect.NEVER; }
        @Override public java.util.Optional<java.net.ProxySelector> proxy() { return java.util.Optional.empty(); }
        @Override public javax.net.ssl.SSLContext sslContext() { return null; }
        @Override public javax.net.ssl.SSLParameters sslParameters() { return null; }
        @Override public java.util.Optional<java.net.Authenticator> authenticator() { return java.util.Optional.empty(); }
        @Override public Version version() { return Version.HTTP_2; }
        @Override public java.util.Optional<java.util.concurrent.Executor> executor() { return java.util.Optional.empty(); }
        @Override @SuppressWarnings("unchecked")
        public <T> java.net.http.HttpResponse<T> send(java.net.http.HttpRequest request, java.net.http.HttpResponse.BodyHandler<T> handler)
                throws java.io.IOException, InterruptedException {
            Answer answer = answers.get();
            if (answer.failure() instanceof java.io.IOException io) throw io;
            if (answer.failure() instanceof InterruptedException stop) throw stop;
            if (answer.failure() instanceof RuntimeException broken) throw broken;
            int status = answer.status();
            return (java.net.http.HttpResponse<T>) java.lang.reflect.Proxy.newProxyInstance(getClass().getClassLoader(),
                    new Class<?>[] { java.net.http.HttpResponse.class }, (proxy, method, args) -> method.getName().equals("statusCode") ? status : null);
        }
        @Override public <T> java.util.concurrent.CompletableFuture<java.net.http.HttpResponse<T>> sendAsync(java.net.http.HttpRequest request,
                java.net.http.HttpResponse.BodyHandler<T> handler) { throw new UnsupportedOperationException(); }
        @Override public <T> java.util.concurrent.CompletableFuture<java.net.http.HttpResponse<T>> sendAsync(java.net.http.HttpRequest request,
                java.net.http.HttpResponse.BodyHandler<T> handler, java.net.http.HttpResponse.PushPromiseHandler<T> push) {
            throw new UnsupportedOperationException();
        }
    }

    @Test void aTokenCanOnlyNameAKnownPushService() throws Exception {
        var random = new SecureRandom();
        byte[] key = WebPushSender.raw((ECPublicKey) WebPushSender.generate(random).getPublic()), auth = new byte[16];
        for (String good : new String[] { "https://fcm.googleapis.com/fcm/send/eJ2kP9xQ:APA91b", "https://updates.push.services.mozilla.com/wpush/v2/gAAAA",
                "https://web.push.apple.com/QGuQyavXutnMH", "https://wns2-par02p.notify.windows.com/w/?token=BQYAAAB" }) {
            assertNotNull(WebPushSender.parse(WebPushSender.token(good, key, auth)), good);
        }
        for (String bad : new String[] { "http://fcm.googleapis.com/fcm/send/x", "https://fcm.googleapis.com:8443/fcm/send/x", "https://ouimoon.com/api/v1/admin",
                "https://127.0.0.1/x", "https://169.254.169.254/latest/meta-data", "https://fcm.googleapis.com.exemple.cm/x", "https://user@fcm.googleapis.com/x",
                "https://evilpush.apple.com.exemple.cm/x", "https://notify.windows.com/x", "https://fcm.googleapis.com", "https://fcm.googleapis.com/x#y" }) {
            assertNull(WebPushSender.parse(WebPushSender.token(bad, key, auth)), bad);
        }
        String endpoint = "https://fcm.googleapis.com/fcm/send/x";
        byte[] offCurve = key.clone();
        offCurve[64] ^= 1;
        assertNull(WebPushSender.parse(WebPushSender.token(endpoint, offCurve, auth)), "a point off the curve");
        assertNull(WebPushSender.parse(WebPushSender.token(endpoint, key, new byte[15])), "a secret of the wrong size");
        assertNull(WebPushSender.parse(WebPushSender.token(endpoint, Arrays.copyOf(key, 33), auth)), "a compressed key");
        assertNull(WebPushSender.parse("wp1." + E.encodeToString(endpoint.getBytes(StandardCharsets.UTF_8)) + ".abc"), "missing part");
        assertNull(WebPushSender.parse("eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001"), "an Android token is not a subscription");
        String token = WebPushSender.token(endpoint, key, auth);
        assertTrue(NotificationService.DEVICE_TOKEN.matcher(token).matches(), "it travels through the same route as a phone's token");
    }

    /** RFC 8291 seen from the browser: decrypts one aes128gcm record. */
    private static byte[] decrypt(byte[] body, KeyPair browser, byte[] auth) throws Exception {
        ByteBuffer in = ByteBuffer.wrap(body);
        byte[] salt = new byte[16];
        in.get(salt);
        in.getInt();
        byte[] senderKey = new byte[in.get()];
        in.get(senderKey);
        byte[] sealed = new byte[in.remaining()];
        in.get(sealed);
        KeyAgreement agreement = KeyAgreement.getInstance("ECDH");
        agreement.init((ECPrivateKey) browser.getPrivate());
        agreement.doPhase(WebPushSender.publicKey(senderKey), true);
        byte[] shared = agreement.generateSecret();
        byte[] mine = WebPushSender.raw((ECPublicKey) browser.getPublic());
        byte[] info = ByteBuffer.allocate(14 + 65 + 65).put("WebPush: info".getBytes(StandardCharsets.US_ASCII)).put((byte) 0).put(mine).put(senderKey).array();
        byte[] ikm = WebPushSender.hkdf(auth, shared, info, 32);
        byte[] cek = WebPushSender.hkdf(salt, ikm, "Content-Encoding: aes128gcm\0".getBytes(StandardCharsets.US_ASCII), 16);
        byte[] nonce = WebPushSender.hkdf(salt, ikm, "Content-Encoding: nonce\0".getBytes(StandardCharsets.US_ASCII), 12);
        Cipher aes = Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.DECRYPT_MODE, new SecretKeySpec(cek, "AES"), new GCMParameterSpec(128, nonce));
        byte[] record = aes.doFinal(sealed);
        assertEquals(2, record[record.length - 1], "a single, last record");
        return Arrays.copyOf(record, record.length - 1);
    }
}
