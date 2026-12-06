package com.waka.identity.api;

import com.waka.identity.files.MediaLibrary;
import com.waka.identity.files.MediaSanitizer;
import com.waka.operations.api.ApiExceptionHandler;
import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.autoconfigure.ImportAutoConfiguration;
import org.springframework.boot.autoconfigure.context.PropertyPlaceholderAutoConfiguration;
import org.springframework.boot.http.converter.autoconfigure.HttpMessageConvertersAutoConfiguration;
import org.springframework.boot.jackson.autoconfigure.JacksonAutoConfiguration;
import org.springframework.boot.servlet.autoconfigure.HttpEncodingAutoConfiguration;
import org.springframework.boot.servlet.autoconfigure.MultipartAutoConfiguration;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.tomcat.autoconfigure.servlet.TomcatServletWebServerAutoConfiguration;
import org.springframework.boot.webmvc.autoconfigure.DispatcherServletAutoConfiguration;
import org.springframework.boot.webmvc.autoconfigure.WebMvcAutoConfiguration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;
import org.springframework.core.env.Environment;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

/**
 * E6 on a real Tomcat with the application's own multipart limits (application.properties): MockMvc skips them. A file
 * of exactly 10 MiB reaches the library; one byte more is refused by Spring before any controller, with the library's
 * own code. The name part is read as UTF-8, and the JSON is written by the application's converter.
 */
@SpringBootTest(classes = AdminMediaUploadLimitTest.Web.class, webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
class AdminMediaUploadLimitTest {
    static final MediaLibrary LIBRARY = mock(MediaLibrary.class);
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private final AtomicInteger received = new AtomicInteger(-1);
    private final AtomicReference<String> name = new AtomicReference<>();
    @Autowired Environment environment;

    @Configuration(proxyBeanMethods = false)
    @ImportAutoConfiguration({ PropertyPlaceholderAutoConfiguration.class, TomcatServletWebServerAutoConfiguration.class,
            DispatcherServletAutoConfiguration.class, WebMvcAutoConfiguration.class, MultipartAutoConfiguration.class,
            HttpEncodingAutoConfiguration.class, JacksonAutoConfiguration.class, HttpMessageConvertersAutoConfiguration.class })
    @Import({ AdminMediaController.class, ApiExceptionHandler.class })
    static class Web {
        @Bean MediaLibrary mediaLibrary() { return LIBRARY; }
    }

    @BeforeEach void answerWithAPdf() {
        reset(LIBRARY);
        when(LIBRARY.upload(any(), any(), any(), any(), any(), any(), any(), any())).thenAnswer(call -> {
            name.set(call.getArgument(4));
            received.set(((byte[]) call.getArgument(5)).length);
            return new MediaLibrary.Upload(new MediaLibrary.MediaView(UUID.randomUUID(), call.getArgument(4), "application/pdf",
                    received.get(), null, null, "Fondateur", Instant.parse("2026-12-06T08:00:00Z"), true), true);
        });
    }

    @Test void exactlyTenMebibytesReachTheLibraryWithTheNameReadAsUtf8() throws Exception {
        HttpResponse<String> response = send("Affiche été : Douala", new byte[MediaSanitizer.MAX_BYTES]);
        assertEquals(201, response.statusCode(), response.body());
        assertEquals(MediaSanitizer.MAX_BYTES, received.get(), "10 485 760 bytes, all of them");
        assertEquals("Affiche été : Douala", name.get());
        JsonNode item = JSON.readTree(response.body());
        assertEquals("2026-12-06T08:00:00Z", item.get("uploadedAt").asString(), "an ISO instant ending in Z, as the administration reads it");
        assertTrue(item.has("width") && item.get("width").isNull(), "a PDF's dimensions are present and null");
        assertTrue(item.has("height") && item.get("height").isNull());
        assertEquals("no-store", response.headers().firstValue("Cache-Control").orElse(null));
    }

    @Test void oneByteMoreIsRefusedBeforeTheControllerWithTheLibrarysCode() throws Exception {
        HttpResponse<String> response = send("Affiche", new byte[MediaSanitizer.MAX_BYTES + 1]);
        assertEquals(413, response.statusCode(), response.body());
        assertTrue(response.headers().firstValue("Content-Type").orElse("").startsWith("application/problem+json"));
        assertEquals("MEDIA_TOO_LARGE", JSON.readTree(response.body()).get("code").asString());
        assertEquals("no-store", response.headers().firstValue("Cache-Control").orElse(null));
        verifyNoInteractions(LIBRARY);
    }

    /** A multipart request as a browser or the administration sends it: the text part without a charset of its own. */
    private HttpResponse<String> send(String fileName, byte[] bytes) throws Exception {
        String boundary = "ouimoon" + UUID.randomUUID().toString().replace("-", "");
        var body = new ByteArrayOutputStream();
        body.writeBytes(("--" + boundary + "\r\nContent-Disposition: form-data; name=\"name\"\r\n\r\n").getBytes(StandardCharsets.UTF_8));
        body.writeBytes(fileName.getBytes(StandardCharsets.UTF_8));
        body.writeBytes(("\r\n--" + boundary + "\r\nContent-Disposition: form-data; name=\"file\"; filename=\"plan.pdf\"\r\n"
                + "Content-Type: application/pdf\r\n\r\n").getBytes(StandardCharsets.UTF_8));
        body.writeBytes(bytes);
        body.writeBytes(("\r\n--" + boundary + "--\r\n").getBytes(StandardCharsets.UTF_8));
        HttpRequest request = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + environment.getProperty("local.server.port") + "/api/v1/admin/media"))
                .timeout(Duration.ofSeconds(30))
                .header("Content-Type", "multipart/form-data; boundary=" + boundary)
                .header("Idempotency-Key", UUID.randomUUID().toString())
                .header("Authorization", "Bearer " + "A".repeat(43)).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", "B".repeat(43))
                .POST(HttpRequest.BodyPublishers.ofByteArray(body.toByteArray())).build();
        try (HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build()) {
            return http.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        }
    }
}
