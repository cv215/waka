package com.waka.notifications;

import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.AlgorithmParameters;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.interfaces.ECPrivateKey;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.ECPrivateKeySpec;
import java.security.spec.ECPublicKeySpec;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Base64;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 13 December 2026 (« Site + Android »): notifications on the website through standard Web Push, without any
 * third-party script on the site. The browser subscribes with the server's public key (VAPID, RFC 8292) and gives an
 * address at its own push service (Google for Chrome, Mozilla for Firefox, Apple for an iPhone home-screen app,
 * Microsoft for Edge); the server encrypts each message for that browser only (RFC 8291, aes128gcm), so the push service
 * carries it without being able to read it, and signs its request with its private key.
 * <ul>
 *   <li>A subscription travels as one token, {@code wp1.<endpoint>.<p256dh>.<auth>} in Base64url, through the same route
 *   and the same encrypted storage as an Android phone's token.</li>
 *   <li>Only the push services' own addresses are ever called (https, port 443, known hosts): a token cannot make the
 *   server call anywhere else.</li>
 *   <li>A 404 or 410 means the browser is gone (unsubscribed, permission removed); anything else is a failure tried again
 *   another time. Never throws; neither a key nor a token reaches a log or an exception message.</li>
 * </ul>
 */
public final class WebPushSender implements PushSender {
    public static final String PREFIX = "wp1.";
    private static final Base64.Encoder B64 = Base64.getUrlEncoder().withoutPadding();
    private static final Base64.Decoder D64 = Base64.getUrlDecoder();
    private static final JsonFactory JSON = new JsonFactory();
    private static final int RECORD_SIZE = 4096;
    /** The push services of the browsers in use (exact hosts, or a domain and its subdomains for those that shard). */
    private static final Set<String> HOSTS = Set.of("fcm.googleapis.com", "updates.push.services.mozilla.com", "push.services.mozilla.com",
            "web.push.apple.com");
    private static final Set<String> DOMAINS = Set.of(".push.apple.com", ".notify.windows.com");
    static final ECParameterSpec P256;
    private static final BigInteger P = new BigInteger("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff", 16);
    private static final BigInteger B = new BigInteger("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b", 16);
    static {
        try {
            AlgorithmParameters parameters = AlgorithmParameters.getInstance("EC");
            parameters.init(new ECGenParameterSpec("secp256r1"));
            P256 = parameters.getParameterSpec(ECParameterSpec.class);
        } catch (Exception impossible) {
            throw new ExceptionInInitializerError("WEB_PUSH_CURVE");
        }
    }

    /** A browser's subscription: its push service address and its two keys (65 and 16 bytes). */
    public record Subscription(URI endpoint, byte[] p256dh, byte[] auth) {
        @Override public String toString() { return "Subscription[REDACTED]"; }
    }

    private final KeyPair vapid;
    private final byte[] vapidPublic;
    private final String subject;
    private final HttpClient http;
    private final Clock clock;
    private final SecureRandom random;
    private final Duration deadline;
    /**
     * The last time each push service (Google, Mozilla, Apple, Microsoft...) accepted one of this server's notifications
     * of each kind (founder, 14 December 2026): a refusal by Apple is never excused by Chrome receiving its own, nor a
     * refused ride alert by a reminder going through. At most one entry per known service and kind written in the code.
     */
    private final java.util.concurrent.ConcurrentHashMap<String, Instant> lastDelivered = new java.util.concurrent.ConcurrentHashMap<>();

    /**
     * @param vapid the server's key pair (P-256), made once and kept encrypted ({@link WebPushKeys})
     * @param subject who sends, for the push services: the public site, for example https://ouimoon.com
     */
    public WebPushSender(KeyPair vapid, String subject, Clock clock, SecureRandom random) {
        this(vapid, subject, clock, random, HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(10))
                .followRedirects(HttpClient.Redirect.NEVER).build(), Duration.ofSeconds(10));
    }

    WebPushSender(KeyPair vapid, String subject, Clock clock, SecureRandom random, HttpClient http, Duration deadline) {
        this.vapid = Objects.requireNonNull(vapid);
        if (!(vapid.getPublic() instanceof ECPublicKey pub) || !(vapid.getPrivate() instanceof ECPrivateKey)) throw new IllegalArgumentException("WEB_PUSH_KEY");
        this.vapidPublic = raw(pub);
        if (subject == null || !subject.matches("https://[a-z0-9.-]{3,60}")) throw new IllegalArgumentException("WEB_PUSH_SUBJECT");
        this.subject = subject;
        this.clock = Objects.requireNonNull(clock);
        this.random = Objects.requireNonNull(random);
        this.http = Objects.requireNonNull(http);
        this.deadline = Objects.requireNonNull(deadline);
    }

    /** The public key the website subscribes with (65 bytes, uncompressed point, Base64url). */
    public String publicKey() { return B64.encodeToString(vapidPublic); }

    @Override
    public Result send(String deviceToken, String title, String body) {
        return deliver(deviceToken, new Message(title, body, "reminder", Map.of(), null, 86_400, false));
    }

    @Override
    public Result alert(String deviceToken, Alert alert) {
        if (alert == null) return Result.FAILED;
        if (CALL_AGAIN.equals(alert.kind())) return Result.SENT;
        return deliver(deviceToken, new Message(alert.title(), alert.body(), alert.kind(), Map.of(), null, alert.ttlSeconds(), true));
    }

    @Override
    public Result deliver(String deviceToken, Message message) {
        if (deviceToken == null || message == null) return Result.FAILED;
        try {
            Subscription subscription = parse(deviceToken);
            if (subscription == null) return Result.GONE; // unreadable: it can never be reached
            byte[] body = encrypt(payload(message), subscription, generate(random), salt());
            HttpRequest request = HttpRequest.newBuilder(subscription.endpoint()).timeout(deadline)
                    .header("Content-Type", "application/octet-stream")
                    .header("Content-Encoding", "aes128gcm")
                    .header("TTL", Integer.toString(Math.max(0, Math.min(message.ttlSeconds(), 2_419_200))))
                    .header("Urgency", message.urgent() ? "high" : "normal")
                    .header("Authorization", "vapid t=" + jwt(subscription.endpoint()) + ", k=" + publicKey())
                    .POST(HttpRequest.BodyPublishers.ofByteArray(body)).build();
            Result result = outcome(http.send(request, HttpResponse.BodyHandlers.discarding()).statusCode());
            if (result == Result.SENT) lastDelivered.put(service(subscription.endpoint()) + "|" + message.kind(), clock.instant());
            return result;
        } catch (Exception unavailable) {
            if (unavailable instanceof InterruptedException) Thread.currentThread().interrupt();
            return Result.FAILED;
        }
    }

    @Override
    public boolean deliveredSince(String deviceToken, String kind, Instant since) {
        Subscription subscription = since == null || kind == null ? null : parse(deviceToken);
        Instant last = subscription == null ? null : lastDelivered.get(service(subscription.endpoint()) + "|" + kind);
        return last != null && !last.isBefore(since);
    }

    /** The push service of a subscription: its host, or the shared domain of the services spread over many hosts. */
    static String service(URI endpoint) {
        String host = endpoint.getHost().toLowerCase(Locale.ROOT);
        for (String domain : DOMAINS) if (host.endsWith(domain)) return domain;
        return host;
    }

    /**
     * What the push service's answer means. Security review of 13 December 2026: any refusal of this one subscription (a
     * redirect, 400, 401, 403, 413) is not an outage of the push service; too many requests (429) and its own errors are.
     */
    static Result outcome(int status) {
        if (status == 200 || status == 201 || status == 202) return Result.SENT;
        if (status == 404 || status == 410) return Result.GONE;
        if (status >= 300 && status < 500 && status != 429) return Result.REFUSED;
        return Result.FAILED;
    }

    // ---- The subscription ----

    /** The token for a browser's subscription (what the website sends to the server). */
    public static String token(String endpoint, byte[] p256dh, byte[] auth) {
        return PREFIX + B64.encodeToString(endpoint.getBytes(StandardCharsets.UTF_8)) + "." + B64.encodeToString(p256dh) + "." + B64.encodeToString(auth);
    }

    /** The subscription a token carries, or null when it is not a valid one (unknown host, wrong key, malformed). */
    public static Subscription parse(String token) {
        if (token == null || token.length() > 4096 || !token.startsWith(PREFIX)) return null;
        String[] parts = token.substring(PREFIX.length()).split("\\.", -1);
        if (parts.length != 3) return null;
        try {
            for (String part : parts) if (!part.matches("[A-Za-z0-9_-]{1,2800}")) return null;
            String address = new String(D64.decode(parts[0]), StandardCharsets.UTF_8);
            byte[] key = D64.decode(parts[1]), auth = D64.decode(parts[2]);
            if (address.length() > 1024 || key.length != 65 || key[0] != 4 || auth.length != 16) return null;
            URI endpoint = new URI(address);
            if (!allowed(endpoint)) return null;
            publicKey(key); // a point on the curve, or refused
            return new Subscription(endpoint, key, auth);
        } catch (Exception malformed) {
            return null;
        }
    }

    static boolean allowed(URI endpoint) {
        if (!"https".equals(endpoint.getScheme()) || endpoint.getRawUserInfo() != null || endpoint.getRawFragment() != null) return false;
        if (endpoint.getPort() != -1 && endpoint.getPort() != 443) return false;
        String host = endpoint.getHost();
        if (host == null || endpoint.getRawPath() == null || endpoint.getRawPath().length() < 2) return false;
        host = host.toLowerCase(Locale.ROOT);
        if (!host.matches("[a-z0-9.-]{3,253}")) return false;
        if (HOSTS.contains(host)) return true;
        for (String domain : DOMAINS) if (host.endsWith(domain) && host.length() > domain.length()) return true;
        return false;
    }

    // ---- RFC 8291: the message, encrypted for this browser only ----

    static byte[] payload(Message message) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(out)) {
            json.writeStartObject();
            json.writeStringProperty("title", message.title());
            json.writeStringProperty("body", message.body());
            json.writeStringProperty("kind", message.kind());
            for (var entry : message.data().entrySet()) json.writeStringProperty(entry.getKey(), entry.getValue());
            json.writeEndObject();
        }
        return out.toByteArray();
    }

    /** One aes128gcm record: salt, record size, the server's one-time public key, then the ciphertext. */
    static byte[] encrypt(byte[] plaintext, Subscription to, KeyPair once, byte[] salt) throws Exception {
        if (plaintext.length > RECORD_SIZE - 17 - 86) throw new IllegalArgumentException("WEB_PUSH_TOO_LONG");
        ECPublicKey browser = publicKey(to.p256dh());
        KeyAgreement agreement = KeyAgreement.getInstance("ECDH");
        agreement.init(once.getPrivate());
        agreement.doPhase(browser, true);
        byte[] shared = agreement.generateSecret();
        byte[] senderPublic = raw((ECPublicKey) once.getPublic());
        byte[] keyInfo = concat("WebPush: info".getBytes(StandardCharsets.US_ASCII), new byte[] { 0 }, to.p256dh(), senderPublic);
        byte[] ikm = hkdf(to.auth(), shared, keyInfo, 32);
        byte[] cek = hkdf(salt, ikm, concat("Content-Encoding: aes128gcm".getBytes(StandardCharsets.US_ASCII), new byte[] { 0 }), 16);
        byte[] nonce = hkdf(salt, ikm, concat("Content-Encoding: nonce".getBytes(StandardCharsets.US_ASCII), new byte[] { 0 }), 12);
        Arrays.fill(shared, (byte) 0);
        Arrays.fill(ikm, (byte) 0);
        Cipher aes = Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(cek, "AES"), new GCMParameterSpec(128, nonce));
        byte[] record = concat(plaintext, new byte[] { 2 }); // the last (and only) record
        byte[] sealed = aes.doFinal(record);
        Arrays.fill(cek, (byte) 0);
        ByteBuffer header = ByteBuffer.allocate(16 + 4 + 1 + senderPublic.length);
        header.put(salt).putInt(RECORD_SIZE).put((byte) senderPublic.length).put(senderPublic);
        return concat(header.array(), sealed);
    }

    /** HKDF-SHA-256 (RFC 5869), one block (at most 32 bytes). */
    static byte[] hkdf(byte[] salt, byte[] ikm, byte[] info, int length) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(salt, "HmacSHA256"));
        byte[] prk = mac.doFinal(ikm);
        mac.init(new SecretKeySpec(prk, "HmacSHA256"));
        mac.update(info);
        byte[] okm = mac.doFinal(new byte[] { 1 });
        Arrays.fill(prk, (byte) 0);
        return Arrays.copyOf(okm, length);
    }

    // ---- RFC 8292: the server's signature for the push service ----

    String jwt(URI endpoint) throws Exception {
        String audience = "https://" + endpoint.getHost().toLowerCase(Locale.ROOT);
        long now = clock.instant().getEpochSecond();
        ByteArrayOutputStream claims = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(claims)) {
            json.writeStartObject();
            json.writeStringProperty("aud", audience);
            json.writeNumberProperty("exp", now + 12 * 3600);
            json.writeStringProperty("sub", subject);
            json.writeEndObject();
        }
        String unsigned = B64.encodeToString("{\"typ\":\"JWT\",\"alg\":\"ES256\"}".getBytes(StandardCharsets.US_ASCII)) + "."
                + B64.encodeToString(claims.toByteArray());
        Signature signature = Signature.getInstance("SHA256withECDSAinP1363Format");
        signature.initSign(vapid.getPrivate());
        signature.update(unsigned.getBytes(StandardCharsets.US_ASCII));
        return unsigned + "." + B64.encodeToString(signature.sign());
    }

    // ---- Keys ----

    static KeyPair generate(SecureRandom random) throws Exception {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"), random);
        return generator.generateKeyPair();
    }

    /** A P-256 public key from its 65 uncompressed bytes; refused when the point is not on the curve. */
    static ECPublicKey publicKey(byte[] raw) throws Exception {
        if (raw == null || raw.length != 65 || raw[0] != 4) throw new IllegalArgumentException("WEB_PUSH_POINT");
        BigInteger x = new BigInteger(1, Arrays.copyOfRange(raw, 1, 33)), y = new BigInteger(1, Arrays.copyOfRange(raw, 33, 65));
        if (x.compareTo(P) >= 0 || y.compareTo(P) >= 0) throw new IllegalArgumentException("WEB_PUSH_POINT");
        BigInteger left = y.multiply(y).mod(P);
        BigInteger right = x.pow(3).subtract(x.multiply(BigInteger.valueOf(3))).add(B).mod(P);
        if (!left.equals(right)) throw new IllegalArgumentException("WEB_PUSH_POINT");
        return (ECPublicKey) KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(new ECPoint(x, y), P256));
    }

    static ECPrivateKey privateKey(byte[] scalar) throws Exception {
        return (ECPrivateKey) KeyFactory.getInstance("EC").generatePrivate(new ECPrivateKeySpec(new BigInteger(1, scalar), P256));
    }

    static byte[] raw(ECPublicKey key) {
        byte[] out = new byte[65];
        out[0] = 4;
        fixed(key.getW().getAffineX(), out, 1);
        fixed(key.getW().getAffineY(), out, 33);
        return out;
    }

    /** The private scalar, 32 bytes. */
    static byte[] scalar(ECPrivateKey key) {
        byte[] out = new byte[32];
        fixed(key.getS(), out, 0);
        return out;
    }

    private static void fixed(BigInteger value, byte[] out, int at) {
        byte[] bytes = value.toByteArray();
        int length = Math.min(bytes.length, 32);
        System.arraycopy(bytes, bytes.length - length, out, at + 32 - length, length);
    }

    private byte[] salt() {
        byte[] salt = new byte[16];
        random.nextBytes(salt);
        return salt;
    }

    private static byte[] concat(byte[]... parts) {
        int length = 0;
        for (byte[] part : parts) length += part.length;
        byte[] out = new byte[length];
        int at = 0;
        for (byte[] part : parts) { System.arraycopy(part, 0, out, at, part.length); at += part.length; }
        return out;
    }

    @Override public String toString() { return "WebPushSender[REDACTED]"; }
}
