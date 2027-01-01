package com.waka.notifications;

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
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Against a stand-in for WhatsApp on this computer: no message leaves, nothing is paid. */
class WhatsAppCloudSenderTest {
    private static final String TOKEN = "EAAG" + "x".repeat(40);
    private final List<String> received = new ArrayList<>();
    private final AtomicInteger answer = new AtomicInteger(200);
    private HttpServer meta;
    private WhatsAppCloudSender sender;

    @BeforeEach void open() throws Exception {
        meta = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        meta.createContext("/", exchange -> {
            received.add(exchange.getRequestMethod() + " " + exchange.getRequestURI() + " " + exchange.getRequestHeaders().getFirst("Authorization") + " "
                    + exchange.getRequestHeaders().getFirst("Content-Type") + " " + new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            if (answer.get() == 302) exchange.getResponseHeaders().set("Location", "/ailleurs");
            exchange.sendResponseHeaders(answer.get(), -1);
            exchange.close();
        });
        meta.start();
        sender = new WhatsAppCloudSender(URI.create("http://127.0.0.1:" + meta.getAddress().getPort() + "/v23.0/123456789/messages"), TOKEN.toCharArray(),
                WhatsAppCloudSender.TEMPLATE, Duration.ofSeconds(2));
    }
    @AfterEach void close() { meta.stop(0); }

    @Test void theAcceptedTemplateLeavesAndNothingAboutTheRide() {
        assertTrue(sender.askArrival("+237650000000"));
        assertEquals(List.of("POST /v23.0/123456789/messages Bearer " + TOKEN + " application/json {\"messaging_product\":\"whatsapp\",\"recipient_type\":\"individual\","
                + "\"to\":\"237650000000\",\"type\":\"template\",\"template\":{\"name\":\"course_bien_arrive\",\"language\":{\"code\":\"fr\"}}}"), received);
    }

    @Test void aRefusalIsNeverTakenForASuccessNorFollowedElsewhere() {
        for (int status : new int[] {400, 401, 429, 500, 302}) {
            received.clear();
            answer.set(status);
            assertFalse(sender.askArrival("+237650000000"), "answer " + status);
            assertEquals(1, received.size(), "asked once: each message is paid");
        }
    }

    /** The answer begins and never ends: the whole exchange has its two seconds, no more. */
    @Test void anAnswerThatNeverEndsHoldsNobody() {
        meta.removeContext("/");
        meta.createContext("/", exchange -> {
            exchange.getRequestBody().readAllBytes();
            exchange.sendResponseHeaders(200, 50);
            exchange.getResponseBody().write('{');
            exchange.getResponseBody().flush();
        });
        assertTimeoutPreemptively(Duration.ofSeconds(6), () -> assertFalse(sender.askArrival("+237650000000")));
    }

    @Test void aSilentOrClosedServiceDoesNotStopTheServer() {
        meta.stop(0);
        assertFalse(sender.askArrival("+237650000000"));
    }

    @Test void onlyAWholeInternationalNumberLeaves() {
        for (String bad : new String[] {null, "", "650000000", "237650000000", "+0650000000", "+2376500000001234", "+237 650000000", "+237650000000\",\"x\":\"1"}) {
            assertFalse(sender.askArrival(bad), String.valueOf(bad));
        }
        assertEquals(List.of(), received);
        assertFalse(WhatsAppSender.NONE.askArrival("+237650000000"), "without an account nothing is written");
    }

    @Test void aWrongSettingIsRefusedWithoutBeingRepeated() {
        for (Runnable wrong : List.<Runnable>of(() -> new WhatsAppCloudSender("12/../34", TOKEN.toCharArray(), "course_bien_arrive"),
                () -> new WhatsAppCloudSender(null, TOKEN.toCharArray(), "course_bien_arrive"),
                () -> new WhatsAppCloudSender("123456789", "court".toCharArray(), "course_bien_arrive"),
                () -> new WhatsAppCloudSender("123456789", (TOKEN + "\r\nX: 1").toCharArray(), "course_bien_arrive"),
                () -> new WhatsAppCloudSender("123456789", TOKEN.toCharArray(), "Course bien arrivé"))) {
            assertEquals("INVALID_WHATSAPP_CONFIGURATION", assertThrows(IllegalArgumentException.class, wrong::run).getMessage());
        }
        assertEquals("WhatsAppCloudSender[REDACTED]", sender.toString());
    }
}
