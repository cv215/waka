package com.waka.identity.api;

import com.waka.identity.admin.PlatformSettingsAdmin;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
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
 * K49 (founder, 6 December 2026), SETTINGS only (K106): the payment-dispute window of a city ride, 1 to 4 whole hours.
 * Problem+json errors, never kept by a cache; without the function, 403 ACTION_NOT_ALLOWED. K104 (28 December 2026): the
 * smallest withdrawal, by the same rules.
 */
@RestController
public final class AdminSettingsController {
    private static final String PATH = "/api/v1/admin/settings/payment-dispute-window", MINIMUM = "/api/v1/admin/settings/withdrawal-minimum";
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<PlatformSettingsAdmin> services;
    public AdminSettingsController(ObjectProvider<PlatformSettingsAdmin> services) { this.services = services; }

    /** {@code {"hours", "minHours", "maxHours", "updatedAt", "updatedBy"}}: the last two both null until a change. */
    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlatformSettingsAdmin.WindowView> window(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().disputeWindow(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Exactly {@code {"hours": <whole number>}} and an Idempotency-Key; 200 with the window as GET gives it, a new change
     * or the same one sent again. 422 WINDOW_OUT_OF_RANGE for hours that are not a whole number from 1 to 4 (after the
     * rights: 403 first); 409 IDEMPOTENCY_KEY_REUSED for the same key with another value; 400 for anything else.
     */
    @PutMapping(path = PATH, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlatformSettingsAdmin.WindowView> change(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Long[] hours = read(request, "hours");
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = AdminAccessController.invoke(() -> service().changeDisputeWindow(token, client, adminToken, key, hours[0]));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(outcome.window());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** {@code {"minimumXaf", "lowestXaf", "highestXaf", "stepXaf", "updatedAt", "updatedBy"}}: the last two both null until a change. */
    @GetMapping(path = MINIMUM, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlatformSettingsAdmin.MinimumView> minimum(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().withdrawalMinimum(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Exactly {@code {"minimumXaf": <whole number>}} and an Idempotency-Key; 422 SETTING_OUT_OF_RANGE, the rest as above. */
    @PutMapping(path = MINIMUM, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlatformSettingsAdmin.MinimumView> changeMinimum(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Long[] xaf = read(request, "minimumXaf");
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().changeWithdrawalMinimum(token, client, adminToken, key, xaf[0])));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * {field}: null when it is present but not a whole number (a fraction, a string, true, null: 422); a number too long
     * for a long is read as out of range. A missing or repeated field, another field, an object or an array is 400.
     */
    private static Long[] read(HttpServletRequest request, String field) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(257);
        try {
            if (bytes.length > 256) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            Long number = null;
            boolean seen = false;
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!field.equals(name) || seen || value == JsonToken.START_OBJECT || value == JsonToken.START_ARRAY) {
                        throw LoginRequestReader.invalid();
                    }
                    seen = true;
                    if (value == JsonToken.VALUE_NUMBER_INT) {
                        String text = parser.getText();
                        number = text.matches("-?[0-9]{1,15}") ? Long.parseLong(text) : Long.MAX_VALUE;
                    }
                }
                if (!seen || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return new Long[] { number };
            } catch (JacksonException | IllegalArgumentException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private PlatformSettingsAdmin service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
