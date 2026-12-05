package com.waka.identity.email;

import com.sun.net.httpserver.HttpServer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;

/** K41: Cloudflare Email Service is played on 127.0.0.1; nothing leaves this computer and no real key is used. */
class CloudflareEmailSenderTest {
    private static final JsonMapper JSON = new JsonMapper();
    private static final char[] LOCAL_KEY = "cle_locale_de_verification_0123456789".toCharArray();
    private HttpServer server;
    private final List<String> bodies = new ArrayList<>();
    private final List<String> authorizations = new ArrayList<>();

    @AfterEach void stop() { if (server != null) server.stop(0); }

    /** K45: reminders carry the one-click unsubscribe pair; nothing else can be added as a header. */
    @Test void aReminderCarriesTheOneClickUnsubscribeHeadersAndAClickableLink() throws Exception {
        var sender = sender(200, "{\"result\":{},\"success\":true,\"errors\":[]}", 200);
        String link = "https://ouimoon.com/api/v1/public/unsubscribe/Q2hhbXBzLUVseXNlZXMtZGUtWWFvdW5kZS0wMTIzNDU";
        sender.send(new EmailSender.Message("paul.etoa@gmail.com", "Ta prochaine course avec Ouimoon", "Bonjour\n\n" + link,
                java.util.Map.of("List-Unsubscribe", "<" + link + ">", "List-Unsubscribe-Post", "List-Unsubscribe=One-Click")));
        var body = JSON.readTree(bodies.getFirst());
        assertEquals("<" + link + ">", body.get("headers").get("List-Unsubscribe").asString());
        assertEquals("List-Unsubscribe=One-Click", body.get("headers").get("List-Unsubscribe-Post").asString());
        assertTrue(body.get("html").asString().contains("<a href=\"" + link + "\""));
        sender.send(message());
        assertNull(JSON.readTree(bodies.get(1)).get("headers"), "a code e-mail carries no extra header");
        for (var bad : java.util.List.of(java.util.Map.of("Bcc", "x@y.cm"), java.util.Map.of("List-Unsubscribe", "<http://ouimoon.com/x>"),
                java.util.Map.of("List-Unsubscribe", "<https://ouimoon.com/x>\r\nBcc: x@y.cm"), java.util.Map.of("List-Unsubscribe-Post", "oui"))) {
            assertThrows(IllegalArgumentException.class, () -> new EmailSender.Message("paul.etoa@gmail.com", "S", "T", bad));
        }
    }

    @Test void sendsOneMessageWithTheKeyInTheHeaderOnly() throws Exception {
        var sender = sender(200, "{\"result\":{\"delivered\":[\"paul.etoa@gmail.com\"]},\"success\":true,\"errors\":[]}", 200);
        sender.send(new EmailSender.Message("paul.etoa@gmail.com", "Ton code Ouimoon : 123456", "Voici ton code :\n\n123456\n\n<b>fin</b>"));
        assertEquals(1, bodies.size());
        var body = JSON.readTree(bodies.getFirst());
        assertEquals("Ouimoon <codes@ouimoon.com>", body.get("from").asString());
        assertEquals("paul.etoa@gmail.com", body.get("to").get(0).asString());
        assertEquals("Ton code Ouimoon : 123456", body.get("subject").asString());
        String html = body.get("html").asString();
        assertTrue(html.contains("font-size:32px"), "the code is shown large");
        assertTrue(html.contains("&lt;b&gt;fin&lt;/b&gt;"), "text is escaped, never interpreted");
        assertFalse(bodies.getFirst().contains(new String(LOCAL_KEY)), "the key is never in the body");
        assertEquals("Bearer " + new String(LOCAL_KEY), authorizations.getFirst());
        assertFalse(sender.toString().contains("cle_locale"));
    }

    @Test void refusedOrUnclearAnswersAreFailures() throws Exception {
        for (int status : new int[] { 401, 403, 409, 429, 500 }) {
            bodies.clear();
            var sender = sender(status, "{\"success\":false}", status);
            var error = assertThrows(IllegalStateException.class, () -> sender.send(message()));
            assertEquals("EMAIL_NOT_SENT", error.getMessage());
            assertFalse(error.getMessage().contains("paul"));
            stop();
        }
        var unclear = sender(200, "{\"success\":false,\"errors\":[{\"code\":1}]}", 200);
        assertThrows(IllegalStateException.class, () -> unclear.send(message()));
        stop();
        var broken = sender(200, "pas du json", 200);
        assertThrows(Exception.class, () -> broken.send(message()));
    }

    @Test void aRefusedDisplayNameIsRetriedOnceWithTheBareAddress() throws Exception {
        var sender = sender(400, "{\"success\":true}", 200);
        sender.send(message());
        assertEquals(2, bodies.size());
        assertEquals("codes@ouimoon.com", JSON.readTree(bodies.get(1)).get("from").asString());
    }

    @Test void badConfigurationIsRefusedAtStart() {
        assertThrows(IllegalArgumentException.class, () -> new CloudflareEmailSender("pas-un-compte", LOCAL_KEY, null));
        assertThrows(IllegalArgumentException.class, () -> new CloudflareEmailSender("0123456789abcdef0123456789abcdef", "court".toCharArray(), null));
        assertThrows(IllegalArgumentException.class, () -> new CloudflareEmailSender("0123456789abcdef0123456789abcdef",
                "cle avec espace et assez longue".toCharArray(), null));
        assertThrows(IllegalArgumentException.class, () -> new CloudflareEmailSender("0123456789abcdef0123456789abcdef", LOCAL_KEY,
                "Ouimoon <codes@ouimoon.com>\r\nBcc: x@y.com"));
        assertDoesNotThrow(() -> new CloudflareEmailSender("0123456789abcdef0123456789abcdef", LOCAL_KEY, "codes@ouimoon.com"));
    }

    private static EmailSender.Message message() { return new EmailSender.Message("paul.etoa@gmail.com", "Sujet", "Texte"); }

    /** The first request answers {@code first}, the following ones {@code then}. */
    private CloudflareEmailSender sender(int first, String answer, int then) throws Exception {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        var calls = new AtomicInteger();
        server.createContext("/send", exchange -> {
            bodies.add(new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            authorizations.add(exchange.getRequestHeaders().getFirst("Authorization"));
            byte[] out = answer.getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(calls.getAndIncrement() == 0 ? first : then, out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
        return new CloudflareEmailSender(URI.create("http://127.0.0.1:" + server.getAddress().getPort() + "/send"), LOCAL_KEY,
                null, Duration.ofSeconds(5));
    }
}
