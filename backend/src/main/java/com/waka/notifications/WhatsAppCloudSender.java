package com.waka.notifications;

import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Arrays;
import tools.jackson.core.json.JsonFactory;

/**
 * WhatsApp's own service, « Cloud API » (read on 1 January 2027 on developers.facebook.com): POST
 * https://graph.facebook.com/{version}/{phone-number-id}/messages with a Bearer token and {messaging_product, recipient_type,
 * to, type: "template", template: {name, language: {code}}}; 200 when accepted. Every message is paid by Ouimoon, so this
 * sender exists only once its three settings are in the server's private environment, never in Git, and {@link
 * com.waka.mobility.ride.SilentArrivals} counts what leaves. The template has no variable: nothing about the ride, the
 * driver or the person goes to WhatsApp, only the number. Neither the key, the number nor the answer ever reaches a log.
 */
public final class WhatsAppCloudSender implements WhatsAppSender {
    /** The template to have accepted by WhatsApp, in French, category « utility ». */
    public static final String TEMPLATE = "course_bien_arrive", LANGUAGE = "fr", VERSION = "v23.0";
    private static final JsonFactory JSON = new JsonFactory();
    private final HttpClient http;
    private final URI endpoint;
    private final char[] token;
    private final String template;
    private final Duration deadline;

    public WhatsAppCloudSender(String phoneNumberId, char[] token, String template) {
        this(URI.create("https://graph.facebook.com/" + VERSION + "/" + checkedId(phoneNumberId) + "/messages"), token, template, Duration.ofSeconds(8));
    }

    WhatsAppCloudSender(URI endpoint, char[] token, String template, Duration deadline) {
        if (token == null || token.length < 20 || token.length > 1000 || !new String(token).matches("[A-Za-z0-9_.|-]+")
                || template == null || !template.matches("[a-z0-9_]{1,80}")) throw new IllegalArgumentException("INVALID_WHATSAPP_CONFIGURATION");
        this.endpoint = endpoint;
        this.token = token.clone();
        this.template = template;
        this.deadline = deadline;
        this.http = HttpClient.newBuilder().connectTimeout(deadline).followRedirects(HttpClient.Redirect.NEVER).build();
    }
    private static String checkedId(String id) {
        if (id == null || !id.strip().matches("[0-9]{5,25}")) throw new IllegalArgumentException("INVALID_WHATSAPP_CONFIGURATION");
        return id.strip();
    }

    @Override public boolean askArrival(String number) {
        if (number == null || !number.matches("\\+[1-9][0-9]{7,14}")) return false;
        byte[] body = null;
        try {
            body = body(number.substring(1), template);
            HttpRequest request = HttpRequest.newBuilder(endpoint).timeout(deadline).header("Content-Type", "application/json")
                    .header("Authorization", "Bearer " + new String(token)).POST(HttpRequest.BodyPublishers.ofByteArray(body)).build();
            // The whole exchange in that time, not only its beginning: an answer that never ends holds nobody.
            var answer = http.sendAsync(request, HttpResponse.BodyHandlers.discarding());
            try { return answer.get(deadline.toMillis(), java.util.concurrent.TimeUnit.MILLISECONDS).statusCode() == 200; }
            finally { answer.cancel(true); }
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
            return false;
        } catch (Exception unavailable) {
            return false;
        } finally { if (body != null) Arrays.fill(body, (byte) 0); }
    }

    static byte[] body(String digits, String template) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(out)) {
            json.writeStartObject();
            json.writeStringProperty("messaging_product", "whatsapp");
            json.writeStringProperty("recipient_type", "individual");
            json.writeStringProperty("to", digits);
            json.writeStringProperty("type", "template");
            json.writeName("template");
            json.writeStartObject();
            json.writeStringProperty("name", template);
            json.writeName("language");
            json.writeStartObject();
            json.writeStringProperty("code", LANGUAGE);
            json.writeEndObject();
            json.writeEndObject();
            json.writeEndObject();
        }
        return out.toByteArray();
    }
    @Override public String toString() { return "WhatsAppCloudSender[REDACTED]"; }
}
