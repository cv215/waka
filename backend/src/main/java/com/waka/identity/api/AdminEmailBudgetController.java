package com.waka.identity.api;

import com.waka.identity.admin.EmailBudgetAdmin;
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
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K48 (founder, 6 December 2026), EMAIL_BUDGET: the service's e-mail budget, its raise for a chosen time and its early
 * end. Problem+json errors, never kept by a cache; without the function, 403 ACTION_NOT_ALLOWED.
 */
@RestController
public final class AdminEmailBudgetController {
    private static final String PATH = "/api/v1/admin/email-budget";
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<EmailBudgetAdmin> services;
    public AdminEmailBudgetController(ObjectProvider<EmailBudgetAdmin> services) { this.services = services; }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<EmailBudgetAdmin.BudgetView> budget(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().view(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Exactly {@code {"perDay": <whole number>, "duration": "24h" | "7d" | "30d"}} and an Idempotency-Key. 201 for a new
     * raise, 200 for the same request sent again; 422 BUDGET_OUT_OF_RANGE for a perDay that is not a whole number from
     * 1 001 to 10 000 (after the rights: 403 first); 400 for anything else. Review 5 (L1): 429 RATE_LIMITED with
     * Retry-After past 5 raises by the same member in 24 hours, or when the founder's notice cannot be reserved.
     */
    @PostMapping(path = PATH + "/raises", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<EmailBudgetAdmin.BudgetView> raise(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Object[] body = read(request);
        // Not a whole number (null): the same answer as a number out of range, given by the service after the rights are
        // checked (review 5: a caller without the function gets 403, whatever the number).
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = AdminAccessController.invoke(() -> service().raise(token, client, adminToken, key, (Long) body[0], (String) body[1]));
            return ResponseEntity.status(outcome.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED)
                    .cacheControl(CacheControl.noStore()).body(outcome.budget());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 204 whether a raise was in force or not; no Idempotency-Key, no body. */
    @DeleteMapping(path = PATH + "/raises/current")
    public ResponseEntity<Void> end(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            AdminAccessController.invoke(() -> { service().end(token, client, adminToken); return Boolean.TRUE; });
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * {perDay, duration}: perDay is null when it is present but not a whole number (422); a number too long for a long is
     * read as out of range. A missing or repeated field, another field, or a duration that is not one of the three is 400.
     */
    private static Object[] read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(257);
        try {
            if (bytes.length > 256) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            Long perDay = null;
            String duration = null;
            boolean seenDay = false;
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if ("perDay".equals(name) && !seenDay) {
                        seenDay = true;
                        if (value == JsonToken.START_OBJECT || value == JsonToken.START_ARRAY) throw LoginRequestReader.invalid();
                        if (value == JsonToken.VALUE_NUMBER_INT) {
                            String text = parser.getText();
                            perDay = text.matches("-?[0-9]{1,15}") ? Long.parseLong(text) : Long.MAX_VALUE;
                        }
                    } else if ("duration".equals(name) && duration == null && value == JsonToken.VALUE_STRING
                            && EmailBudgetAdmin.Length.parse(parser.getString()) != null) {
                        duration = parser.getString();
                    } else {
                        throw LoginRequestReader.invalid();
                    }
                }
                if (!seenDay || duration == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return new Object[] { perDay, duration };
            } catch (JacksonException | IllegalArgumentException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private EmailBudgetAdmin service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
