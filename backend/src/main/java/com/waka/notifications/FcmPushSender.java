package com.waka.notifications;

import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.PKCS8EncodedKeySpec;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Firebase Cloud Messaging, HTTP v1 API (contract of firebase.google.com/docs/cloud-messaging/send/v1-api, read on
 * 5 December 2026): a service account signs a short JWT (RS256), exchanged at oauth2.googleapis.com for an access token
 * of the scope firebase.messaging, then POST /v1/projects/{project}/messages:send with {message:{token, notification}}.
 * The service account file stays on the server (WAKA_FCM_SERVICE_ACCOUNT_FILE), never in Git; neither the key, the
 * access token nor a phone's token ever reaches a log or an exception message. A 404 (UNREGISTERED) or a 400 about the
 * token means the phone is gone.
 */
public final class FcmPushSender implements PushSender {
    public static final URI GOOGLE_TOKEN = URI.create("https://oauth2.googleapis.com/token");
    private static final String SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
    private static final JsonFactory JSON = new JsonFactory();
    private final HttpClient http;
    private final URI tokenEndpoint, sendEndpoint;
    private final String clientEmail;
    private final PrivateKey key;
    private final Clock clock;
    /**
     * The last time Firebase accepted one of this server's notifications of each kind (founder, 14 December 2026): a
     * refused ride alert is never excused by a reminder going through. At most one entry per kind written in the code.
     */
    private final java.util.concurrent.ConcurrentHashMap<String, Instant> lastDelivered = new java.util.concurrent.ConcurrentHashMap<>();
    private final Duration deadline;
    private String accessToken;
    private Instant accessUntil = Instant.EPOCH;

    /** Reads a Google service account file (JSON with project_id, client_email, private_key). */
    public static FcmPushSender fromServiceAccountFile(Path file) throws Exception {
        return fromServiceAccountJson(Files.readAllBytes(file));
    }

    /** The same JSON, given whole (the server's secrets file carries it in Base64 on one line). The bytes are wiped. */
    public static FcmPushSender fromServiceAccountJson(byte[] raw) throws Exception {
        try {
            if (raw.length > 20_000) throw new IllegalArgumentException("INVALID_PUSH_CONFIGURATION");
            Map<String, String> fields = flat(raw);
            if (!"service_account".equals(fields.get("type"))) throw new IllegalArgumentException("INVALID_PUSH_CONFIGURATION");
            String project = fields.get("project_id");
            if (project == null || !project.matches("[a-z][a-z0-9-]{4,40}")) throw new IllegalArgumentException("INVALID_PUSH_CONFIGURATION");
            return new FcmPushSender(GOOGLE_TOKEN, URI.create("https://fcm.googleapis.com/v1/projects/" + project + "/messages:send"),
                    fields.get("client_email"), fields.get("private_key"), Clock.systemUTC(), Duration.ofSeconds(10));
        } finally { Arrays.fill(raw, (byte) 0); }
    }

    FcmPushSender(URI tokenEndpoint, URI sendEndpoint, String clientEmail, String privateKeyPem, Clock clock, Duration deadline) throws Exception {
        if (clientEmail == null || !clientEmail.matches("[a-z0-9-]{1,60}@[a-z0-9.-]{1,100}\\.iam\\.gserviceaccount\\.com")
                || privateKeyPem == null || !privateKeyPem.contains("BEGIN PRIVATE KEY")) {
            throw new IllegalArgumentException("INVALID_PUSH_CONFIGURATION");
        }
        byte[] der = Base64.getMimeDecoder().decode(privateKeyPem.replace("-----BEGIN PRIVATE KEY-----", "").replace("-----END PRIVATE KEY-----", ""));
        try { key = KeyFactory.getInstance("RSA").generatePrivate(new PKCS8EncodedKeySpec(der)); }
        finally { Arrays.fill(der, (byte) 0); }
        this.tokenEndpoint = tokenEndpoint;
        this.sendEndpoint = sendEndpoint;
        this.clientEmail = clientEmail;
        this.clock = clock;
        this.deadline = deadline;
        this.http = HttpClient.newBuilder().connectTimeout(deadline).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    @Override
    public Result send(String deviceToken, String title, String body) {
        if (deviceToken == null || title == null || body == null) return Result.FAILED;
        return post("reminder", () -> message(deviceToken, title, body));
    }

    /** An urgent alert: high priority (wakes the phone) and dropped when it is no longer worth showing. */
    @Override
    public Result alert(String deviceToken, Alert alert) {
        if (deviceToken == null || alert == null) return Result.FAILED;
        String kind = CALL_AGAIN.equals(alert.kind()) ? "ride_call" : alert.kind();
        return post(kind, () -> message(deviceToken, alert.title(), alert.body(), kind, "HIGH", alert.ttlSeconds(), Map.of(), PushSender.channelOf(kind)));
    }

    /** Founder, 13 December 2026: an activity notification, normal priority, in its own Android channel. */
    @Override
    public Result deliver(String deviceToken, Message message) {
        if (deviceToken == null || message == null) return Result.FAILED;
        return post(message.kind(), () -> message(deviceToken, message.title(), message.body(), message.kind(), message.urgent() ? "HIGH" : "NORMAL",
                message.ttlSeconds(), message.data(), message.channel()));
    }

    private interface Body { byte[] bytes() throws Exception; }

    /** Several sends at once (an urgent ride alert never waits behind a reminder); only the access token is shared. */
    private Result post(String kind, Body body) {
        try {
            String bearer = access();
            if (bearer == null) return Result.FAILED;
            HttpRequest request = HttpRequest.newBuilder(sendEndpoint).timeout(deadline)
                    .header("Content-Type", "application/json; charset=UTF-8")
                    .header("Authorization", "Bearer " + bearer)
                    .POST(HttpRequest.BodyPublishers.ofByteArray(body.bytes())).build();
            HttpResponse<byte[]> response = http.send(request, HttpResponse.BodyHandlers.ofByteArray());
            int status = response.statusCode();
            if (status == 200) { lastDelivered.put(kind, clock.instant()); return Result.SENT; }
            String answer = status == 404 || status == 400 || status == 403 ? new String(response.body(), StandardCharsets.UTF_8) : "";
            // Founder, 14 December 2026: a phone's token made for another Firebase project is refused for this phone only;
            // it is forgotten only if refused again and again while other phones receive theirs (PushSender.REFUSED).
            if (status == 403 && answer.contains("SENDER_ID_MISMATCH")) return Result.REFUSED;
            if (status == 401 || status == 403) { forget(); return Result.FAILED; }
            // Gone only when Google says so about the phone: a 404 for a wrong project or a disabled API must never
            // erase every phone.
            if (status == 404) return answer.contains("UNREGISTERED") ? Result.GONE : Result.FAILED;
            if (status == 400) {
                // INVALID_ARGUMENT about the token itself (founder, 14 December 2026), never about the rest of the message.
                return answer.contains("registration token") || answer.contains("UNREGISTERED") || answer.contains("\"message.token\"")
                        ? Result.GONE : Result.FAILED;
            }
            return Result.FAILED;
        } catch (Exception unavailable) {
            if (unavailable instanceof InterruptedException) Thread.currentThread().interrupt();
            return Result.FAILED;
        }
    }

    @Override
    public boolean deliveredSince(String deviceToken, String kind, Instant since) {
        Instant last = since == null || kind == null ? null : lastDelivered.get(kind);
        return last != null && !last.isBefore(since);
    }

    /** A cached access token, renewed five minutes before it ends. */
    private synchronized void forget() { accessToken = null; }

    private synchronized String access() throws Exception {
        Instant now = clock.instant();
        if (accessToken != null && now.isBefore(accessUntil)) return accessToken;
        String form = "grant_type=" + URLEncoder.encode("urn:ietf:params:oauth:grant-type:jwt-bearer", StandardCharsets.UTF_8)
                + "&assertion=" + jwt(now);
        HttpRequest request = HttpRequest.newBuilder(tokenEndpoint).timeout(deadline)
                .header("Content-Type", "application/x-www-form-urlencoded")
                .POST(HttpRequest.BodyPublishers.ofString(form)).build();
        HttpResponse<byte[]> response = http.send(request, HttpResponse.BodyHandlers.ofByteArray());
        if (response.statusCode() != 200) return null;
        byte[] answer = response.body();
        try {
            Map<String, String> fields = flat(answer);
            String token = fields.get("access_token");
            if (token == null || token.length() > 4096) return null;
            long seconds;
            try { seconds = Long.parseLong(fields.getOrDefault("expires_in", "3600")); } catch (NumberFormatException odd) { seconds = 3600; }
            accessToken = token;
            accessUntil = now.plusSeconds(Math.max(60, Math.min(seconds, 3600)) - 300);
            return token;
        } finally { Arrays.fill(answer, (byte) 0); }
    }

    private String jwt(Instant now) throws Exception {
        Base64.Encoder url = Base64.getUrlEncoder().withoutPadding();
        String header = url.encodeToString("{\"alg\":\"RS256\",\"typ\":\"JWT\"}".getBytes(StandardCharsets.UTF_8));
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(out)) {
            json.writeStartObject();
            json.writeStringProperty("iss", clientEmail);
            json.writeStringProperty("scope", SCOPE);
            json.writeStringProperty("aud", GOOGLE_TOKEN.toString());
            json.writeNumberProperty("iat", now.getEpochSecond());
            json.writeNumberProperty("exp", now.getEpochSecond() + 3600);
            json.writeEndObject();
        }
        String claims = url.encodeToString(out.toByteArray());
        Signature signature = Signature.getInstance("SHA256withRSA");
        signature.initSign(key);
        signature.update((header + "." + claims).getBytes(StandardCharsets.US_ASCII));
        return header + "." + claims + "." + url.encodeToString(signature.sign());
    }

    static byte[] message(String deviceToken, String title, String body) throws Exception {
        return message(deviceToken, title, body, "reminder", "NORMAL", 86_400, Map.of(), PushSender.SILENT_CHANNEL);
    }

    static byte[] message(String deviceToken, String title, String body, String kind, String priority, int ttlSeconds) throws Exception {
        return message(deviceToken, title, body, kind, priority, ttlSeconds, Map.of(), null);
    }

    static byte[] message(String deviceToken, String title, String body, String kind, String priority, int ttlSeconds,
            Map<String, String> data, String channel) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(out)) {
            json.writeStartObject();
            json.writeName("message");
            json.writeStartObject();
            json.writeStringProperty("token", deviceToken);
            json.writeName("notification");
            json.writeStartObject();
            json.writeStringProperty("title", title);
            json.writeStringProperty("body", body);
            json.writeEndObject();
            json.writeName("data");
            json.writeStartObject();
            json.writeStringProperty("kind", kind);
            for (var entry : data.entrySet()) json.writeStringProperty(entry.getKey(), entry.getValue());
            json.writeEndObject();
            json.writeName("android");
            json.writeStartObject();
            json.writeStringProperty("priority", priority);
            json.writeStringProperty("ttl", ttlSeconds + "s");
            if (channel != null) {
                json.writeName("notification");
                json.writeStartObject();
                json.writeStringProperty("channel_id", channel);
                // « Appel manqué » takes the place of the call that was ringing on the same phone.
                if (kind.equals("ride_call") || kind.equals("missed_call")) json.writeStringProperty("tag", "ride_call");
                else if (PushSender.REPLACED.contains(kind)) json.writeStringProperty("tag", kind);
                json.writeEndObject();
            }
            json.writeEndObject();
            json.writeEndObject();
            json.writeEndObject();
        }
        return out.toByteArray();
    }

    /** The text and number fields of a flat JSON object (nested values are skipped). */
    static Map<String, String> flat(byte[] json) throws Exception {
        Map<String, String> fields = new HashMap<>();
        try (JsonParser parser = JSON.createParser(json)) {
            if (parser.nextToken() != JsonToken.START_OBJECT) throw new IllegalArgumentException("INVALID_JSON");
            while (parser.nextToken() == JsonToken.PROPERTY_NAME) {
                String name = parser.getString();
                JsonToken value = parser.nextToken();
                if (value == JsonToken.VALUE_STRING || value == JsonToken.VALUE_NUMBER_INT) fields.put(name, parser.getText());
                else parser.skipChildren();
            }
        }
        return fields;
    }

    @Override public String toString() { return "FcmPushSender[REDACTED]"; }
}
