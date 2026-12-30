package com.waka.identity.api;

import com.waka.identity.admin.StaffNotices;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K61. Founder, 16 December 2026: what waits in the person's own work, in the administration's bell and on the phones the
 * person chose. Any agent; each reads and changes only what is theirs: no route takes somebody else's account. Problem+json
 * errors, never kept by a cache.
 */
@RestController
public final class StaffNoticesController {
    private static final String ROOT = "/api/v1/admin/notices";
    private final ObjectProvider<StaffNotices> services;
    public StaffNoticesController(ObjectProvider<StaffNotices> services) { this.services = services; }

    /** The number on the bell, read often: {@code {count, urgent}}. */
    @GetMapping(path = ROOT + "/unread", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StaffNotices.Unread> unread(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return ok(with(request, (token, client, admin) -> service().unread(token, client, admin)));
    }

    /** The 100 latest, newest first, of the functions held now. */
    @GetMapping(path = ROOT, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StaffNotices.Page> list(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return ok(with(request, (token, client, admin) -> service().list(token, client, admin)));
    }

    /** Exactly {@code {"asOf"}}, the moment the list was given: everything up to it was seen. 204. */
    @PostMapping(path = ROOT + "/read", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> read(HttpServletRequest request) throws IOException {
        Instant asOf = instant(LoginRequestReader.body(request, Set.of("asOf")).get("asOf"));
        with(request, (token, client, admin) -> { service().read(token, client, admin, asOf); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    @GetMapping(path = ROOT + "/settings", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StaffNotices.Settings> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return ok(with(request, (token, client, admin) -> service().settings(token, client, admin)));
    }

    /** Exactly {@code {"state": "on" | "off"}}; 404 for a subject of somebody else's work, 400 for an urgent one. */
    @PutMapping(path = ROOT + "/subjects/{code}", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StaffNotices.Settings> choose(@PathVariable String code, HttpServletRequest request) throws IOException {
        String state = LoginRequestReader.body(request, Set.of("state")).get("state");
        if (!Set.of("on", "off").contains(state) || !code.matches("[a-z]{3,16}")) throw LoginRequestReader.invalid();
        return ok(with(request, (token, client, admin) -> service().choose(token, client, admin, code, "on".equals(state))));
    }

    /**
     * Exactly {@code {"token", "confirm": "yes" | "no"}}: this browser's subscription, for the person signed in; with
     * {@code yes}, one notification at once. 503 when this server cannot notify phones.
     */
    @PostMapping(path = ROOT + "/devices", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StaffNotices.Registered> register(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.googleBody(request, Set.of("token", "confirm"));
        String confirm = body.get("confirm"), userAgent = request.getHeader("User-Agent");
        if (!Set.of("yes", "no").contains(confirm)) throw LoginRequestReader.invalid();
        return ok(with(request, (token, client, admin) -> service().register(token, client, admin, body.get("token"), userAgent, "yes".equals(confirm))));
    }

    /** 204; somebody else's phone, or one already removed, is 404. */
    @DeleteMapping(path = ROOT + "/devices/{id}")
    public ResponseEntity<Void> forget(@PathVariable String id, HttpServletRequest request) throws IOException {
        LoginRequestReader.emptyBody(request);
        UUID device = LoginRequestReader.uuid(id);
        with(request, (token, client, admin) -> { service().forget(token, client, admin, device); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    private interface Call<T> { T run(char[] token, String client, char[] adminToken); }

    private static <T> T with(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            Supplier<T> action = () -> call.run(token, client, adminToken);
            return AdminAccessController.invoke(action);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }

    private static Instant instant(String value) {
        if (value == null || value.length() > 40) throw LoginRequestReader.invalid();
        Instant read;
        try { read = Instant.parse(value); } catch (DateTimeParseException wrong) { throw LoginRequestReader.invalid(); }
        if (read.isBefore(Instant.parse("2026-01-01T00:00:00Z")) || read.isAfter(Instant.parse("2100-01-01T00:00:00Z"))) throw LoginRequestReader.invalid();
        return read;
    }

    private StaffNotices service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
