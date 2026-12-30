package com.waka.identity.api;

import com.waka.identity.admin.ActivityNotificationsAdmin;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 13 December 2026: the setting of the notifications that make clients open Ouimoon (SETTINGS only, K106) and
 * their counts by kind (STATISTICS). Problem+json errors, never kept by a cache; without the function, 403
 * ACTION_NOT_ALLOWED.
 */
@RestController
public final class AdminActivityNotificationsController {
    private static final String SETTINGS = "/api/v1/admin/settings/activity-notifications";
    private static final List<String> FIELDS = List.of("perDay", "startHour", "endHour", "weeklyRidesMin");
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<ActivityNotificationsAdmin> services;
    public AdminActivityNotificationsController(ObjectProvider<ActivityNotificationsAdmin> services) { this.services = services; }

    /** The setting, with its bounds; {@code updatedAt} and {@code updatedBy} null until a change. */
    @GetMapping(path = SETTINGS, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ActivityNotificationsAdmin.SettingsView> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().settings(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Exactly {@code {"perDay", "startHour", "endHour", "weeklyRidesMin"}}, whole numbers, and an Idempotency-Key; 200
     * with the setting as GET gives it. 422 SETTING_OUT_OF_RANGE (after the rights: 403 first); 409
     * IDEMPOTENCY_KEY_REUSED for the same key with other values; 400 for anything else.
     */
    @PutMapping(path = SETTINGS, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ActivityNotificationsAdmin.SettingsView> change(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, Long> values = read(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = AdminAccessController.invoke(() -> service().change(token, client, adminToken, key, values.get("perDay"),
                    values.get("startHour"), values.get("endHour"), values.get("weeklyRidesMin")));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(outcome.settings());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Sent, opened and turned off, by kind, over 7 and 30 days. */
    @GetMapping(path = "/api/v1/admin/statistics/activity-notifications", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ActivityNotificationsAdmin.MetricsView> metrics(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().metrics(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Each value: null when present but not a whole number (a fraction, a string, true, null: 422); a number too long is
     * read as out of range. A missing or repeated field, another field, an object or an array is 400.
     */
    private static Map<String, Long> read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(513);
        try {
            if (bytes.length > 512) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            Map<String, Long> values = new HashMap<>();
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!FIELDS.contains(name) || values.containsKey(name) || value == JsonToken.START_OBJECT || value == JsonToken.START_ARRAY) {
                        throw LoginRequestReader.invalid();
                    }
                    Long number = null;
                    if (value == JsonToken.VALUE_NUMBER_INT) {
                        String text = parser.getText();
                        number = text.matches("-?[0-9]{1,15}") ? Long.parseLong(text) : Long.MAX_VALUE;
                    }
                    values.put(name, number);
                }
                if (values.size() != FIELDS.size() || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return values;
            } catch (JacksonException | IllegalArgumentException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private ActivityNotificationsAdmin service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
