package com.waka.identity.email;

import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Arrays;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Cloudflare Email Service (founder, 4 December 2026: the Workers Paid plan, at least 5 $ a month, 3 000 e-mails
 * included, then 0.35 $ per 1 000). Contract read on 4 December 2026 on developers.cloudflare.com:
 * POST https://api.cloudflare.com/client/v4/accounts/{account_id}/email/sending/send with a Bearer API token
 * ("Email Sending: Edit") and {from, to[], subject, text, html}; 200 with "success": true when accepted.
 * The token and the account id come from the server's private environment, never from Git.
 *
 * <p>The sender's display name ("Ouimoon &lt;codes@ouimoon.com&gt;") is tried first; if Cloudflare refuses that form
 * of "from" as an invalid request, the bare address is used once. Nothing about the key, the address or the answer
 * ever reaches a log or an exception message.
 */
public final class CloudflareEmailSender implements EmailSender {
    private static final JsonFactory JSON = new JsonFactory();
    private final HttpClient http;
    private final URI endpoint;
    private final char[] token;
    private final String from, bareFrom;
    private final Duration deadline;

    public CloudflareEmailSender(String accountId, char[] apiToken, String from) {
        this(URI.create("https://api.cloudflare.com/client/v4/accounts/" + checkedAccount(accountId) + "/email/sending/send"),
                apiToken, from, Duration.ofSeconds(10));
    }

    CloudflareEmailSender(URI endpoint, char[] apiToken, String from, Duration deadline) {
        if (apiToken == null || apiToken.length < 20 || apiToken.length > 200 || !new String(apiToken).matches("[A-Za-z0-9_.-]+")) {
            throw new IllegalArgumentException("INVALID_EMAIL_CONFIGURATION");
        }
        String sender = from == null ? "Ouimoon <codes@ouimoon.com>" : from.strip();
        String bare = sender.contains("<") ? sender.substring(sender.indexOf('<') + 1, sender.indexOf('>')) : sender;
        try { EmailAddress.normalize(bare); }
        catch (RuntimeException invalid) { throw new IllegalArgumentException("INVALID_EMAIL_CONFIGURATION"); }
        if (!sender.matches("[A-Za-z0-9 ]{0,40} ?<?[a-z0-9@._-]+>?")) throw new IllegalArgumentException("INVALID_EMAIL_CONFIGURATION");
        this.endpoint = endpoint;
        this.token = apiToken.clone();
        this.from = sender;
        this.bareFrom = bare;
        this.deadline = deadline;
        this.http = HttpClient.newBuilder().connectTimeout(deadline).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    private static String checkedAccount(String accountId) {
        if (accountId == null || !accountId.strip().matches("[0-9a-f]{32}")) throw new IllegalArgumentException("INVALID_EMAIL_CONFIGURATION");
        return accountId.strip();
    }

    @Override
    public void send(Message message) throws Exception { sendForId(message); }

    /** As {@link #send}, and the Message-ID Cloudflare gives back in {@code result.message_id} (null when absent or odd). */
    @Override
    public String sendForId(Message message) throws Exception {
        String[] id = new String[1];
        int status = post(message, from, id);
        if (status == 400 && !from.equals(bareFrom)) status = post(message, bareFrom, id);
        if (status != 200) throw new IllegalStateException("EMAIL_NOT_SENT");
        return id[0] != null && id[0].matches(Message.MESSAGE_ID) ? id[0] : null;
    }

    /** The HTTP status, or 200 only when the answer says "success": true; {@code id[0]} receives the Message-ID. */
    private int post(Message message, String sender, String[] id) throws Exception {
        byte[] body = body(message, sender);
        try {
            HttpRequest request = HttpRequest.newBuilder(endpoint).timeout(deadline)
                    .header("Content-Type", "application/json")
                    .header("Authorization", "Bearer " + new String(token))
                    .POST(HttpRequest.BodyPublishers.ofByteArray(body)).build();
            HttpResponse<byte[]> response = http.send(request, HttpResponse.BodyHandlers.ofByteArray());
            byte[] answer = response.body();
            try {
                if (response.statusCode() != 200) return response.statusCode();
                return successful(answer, id) ? 200 : 502;
            } finally { if (answer != null) Arrays.fill(answer, (byte) 0); }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    static byte[] body(Message message, String sender) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (var json = JSON.createGenerator(out)) {
            json.writeStartObject();
            json.writeStringProperty("from", sender);
            json.writeName("to"); json.writeStartArray(); json.writeString(message.to()); json.writeEndArray();
            json.writeStringProperty("subject", message.subject());
            json.writeStringProperty("text", message.text());
            json.writeStringProperty("html", html(message.text()));
            if (!message.headers().isEmpty()) {
                json.writeName("headers");
                json.writeStartObject();
                for (var header : new java.util.TreeMap<>(message.headers()).entrySet()) json.writeStringProperty(header.getKey(), header.getValue());
                json.writeEndObject();
            }
            json.writeEndObject();
        }
        return out.toByteArray();
    }

    /** Plain text made safe for HTML: escaped, paragraphs kept, the 6-digit code shown large, a lone https link clickable. */
    static String html(String text) {
        String escaped = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&#39;");
        StringBuilder html = new StringBuilder("<div style=\"font-family:Arial,Helvetica,sans-serif;font-size:16px;line-height:1.5;color:#000\">");
        for (String paragraph : escaped.split("\n\n")) {
            if (paragraph.matches("[0-9]{6}")) {
                html.append("<p style=\"font-size:32px;font-weight:bold;letter-spacing:6px\">").append(paragraph).append("</p>");
            } else if (paragraph.matches("https://[A-Za-z0-9./_-]{1,400}")) {
                // A link of Ouimoon alone on its paragraph (the site, the unsubscribe page): made clickable.
                html.append("<p><a href=\"").append(paragraph).append("\" style=\"color:#000\">").append(paragraph).append("</a></p>");
            } else {
                html.append("<p>").append(paragraph.replace("\n", "<br>")).append("</p>");
            }
        }
        return html.append("</div>").toString();
    }

    static boolean successful(byte[] answer, String[] id) throws Exception {
        boolean success = false;
        try (JsonParser parser = JSON.createParser(answer)) {
            if (parser.nextToken() != JsonToken.START_OBJECT) return false;
            while (parser.nextToken() == JsonToken.PROPERTY_NAME) {
                String name = parser.getString();
                JsonToken value = parser.nextToken();
                if ("success".equals(name)) success = value == JsonToken.VALUE_TRUE;
                else if ("result".equals(name) && value == JsonToken.START_OBJECT) {
                    while (parser.nextToken() == JsonToken.PROPERTY_NAME) {
                        String field = parser.getString();
                        JsonToken inner = parser.nextToken();
                        if ("message_id".equals(field) && inner == JsonToken.VALUE_STRING && parser.getString().length() <= 260) {
                            id[0] = parser.getString();
                        } else parser.skipChildren();
                    }
                } else parser.skipChildren();
            }
            return success;
        }
    }

    @Override public String toString() { return "CloudflareEmailSender[REDACTED]"; }
}
