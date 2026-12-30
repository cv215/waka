package com.waka.identity.api;

import com.waka.identity.admin.PersistentAdminService;
import jakarta.servlet.http.Cookie;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseCookie;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Trusted devices of the administration (founder, 4 December 2026: « faut me laisser connecté depuis mes appareils de
 * confiance sur le compte admin »).
 * <ul>
 *   <li>{@code POST /api/v1/admin/trusted-devices}: right after a full sign-in, trusts this browser; the token goes
 *   into an HttpOnly, Secure, SameSite=Strict cookie limited to these routes, never into the page.</li>
 *   <li>{@code POST /api/v1/admin/trusted-devices/resumptions} {clientInstanceRef}: from that cookie, a new sign-in
 *   session and administrative session, and the cookie's next token.</li>
 *   <li>{@code POST /api/v1/admin/trusted-devices/current/revocations}: « Se déconnecter »; the cookie is erased.</li>
 *   <li>{@code GET /api/v1/admin/trusted-devices} and {@code POST .../{deviceId}/revocations}: the agent's own devices.</li>
 * </ul>
 * The cookie routes accept only the administration's own origins (the cookie is never sent by another site anyway), never
 * the app's web origin, which the shared list holds too (review 7, L5): those of {@code WAKA_ADMIN_ORIGINS}, or without it
 * the shared list's {@code https://admin.} and local ones.
 */
@RestController
public final class AdminTrustedDeviceController {
    static final String COOKIE = "__Secure-ouimoon_admin_device";
    static final String PATH = "/api/v1/admin/trusted-devices";
    public record DeviceView(UUID deviceId, String label, Instant createdAt, Instant lastUsedAt, Instant expiresAt, boolean current) { }
    public record ClientView(String sessionId, String accountId, String tokenType, String token, Instant absoluteExpiresAt,
            Instant idleExpiresAt) {
        @Override public String toString() { return "ClientView[REDACTED]"; }
    }
    public record ResumptionView(ClientView session, AdminAccessController.AdminSessionView admin) {
        @Override public String toString() { return "ResumptionView[REDACTED]"; }
    }

    private final ObjectProvider<PersistentAdminService> services;
    private final List<String> origins;
    private final AddressLimiter limiter;

    @Autowired
    public AdminTrustedDeviceController(ObjectProvider<PersistentAdminService> services,
            @Value("${waka.admin-web.allowed-origins:}") String origins, @Value("${waka.admin-web.admin-origins:}") String administration) {
        this(services, origins, administration, new AddressLimiter(30, Duration.ofMinutes(15), 300, Duration.ofDays(1), Clock.systemUTC()));
    }

    AdminTrustedDeviceController(ObjectProvider<PersistentAdminService> services, String origins, String administration,
            AddressLimiter limiter) {
        this.services = services;
        this.origins = com.waka.operations.api.AdminWebCorsConfiguration.administration(origins, administration);
        this.limiter = limiter;
    }

    @PostMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> trust(HttpServletRequest request) throws IOException {
        LoginRequestReader.emptyBody(request);
        origin(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        char[] device = null;
        try {
            String client = MeRequestReader.client(request);
            device = AdminAccessController.invoke(() -> service().trustDevice(token, client, adminToken, request.getHeader("User-Agent")));
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore())
                    .header(HttpHeaders.SET_COOKIE, cookie(device).toString()).build();
        } finally {
            Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0');
            if (device != null) Arrays.fill(device, '\0');
        }
    }

    @PostMapping(path = PATH + "/resumptions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ResumptionView> resume(HttpServletRequest request, HttpServletResponse response) throws IOException {
        origin(request);
        String client = LoginRequestReader.client(LoginRequestReader.body(request, Set.of("clientInstanceRef")).get("clientInstanceRef"));
        if (!limiter.allow(request)) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        char[] device = deviceCookie(request);
        // No cookie: nothing to resume (the page then shows the sign-in).
        if (device == null) throw new ProfileHttpException(HttpStatus.UNAUTHORIZED, "INVALID_ADMIN_SESSION");
        char[] presented = device;
        try (var resumed = AdminAccessController.invoke(() -> service().resume(presented, client))) {
            char[] clientToken = resumed.client().token(), adminToken = resumed.admin().token(), next = resumed.deviceToken();
            try {
                var grant = resumed.client();
                var context = resumed.admin().context();
                var body = new ResumptionView(
                        new ClientView(grant.sessionId().toString(), grant.accountId().toString(), "Bearer", new String(clientToken),
                                grant.absoluteExpiresAt(), grant.idleExpiresAt()),
                        new AdminAccessController.AdminSessionView(new String(adminToken), context.adminSessionId(), context.functions(),
                                context.idleExpiresAt(), context.absoluteExpiresAt(), context.serverTime()));
                return ResponseEntity.ok().cacheControl(CacheControl.noStore()).header(HttpHeaders.SET_COOKIE, cookie(next).toString()).body(body);
            } finally { Arrays.fill(clientToken, '\0'); Arrays.fill(adminToken, '\0'); Arrays.fill(next, '\0'); }
        } catch (ResponseStatusException refused) {
            // A refused or expired device: the browser forgets its cookie, the agent signs in fully. A busy server
            // (503) keeps it, so a short outage does not sign the agent out.
            if (refused.getStatusCode().value() == 401) response.addHeader(HttpHeaders.SET_COOKIE, erased().toString());
            throw refused;
        } finally { Arrays.fill(device, '\0'); }
    }

    @PostMapping(path = PATH + "/current/revocations")
    public ResponseEntity<Void> forget(HttpServletRequest request) throws IOException {
        LoginRequestReader.emptyBody(request);
        origin(request);
        char[] device = deviceCookie(request);
        if (device != null) {
            try { AdminAccessController.invoke(() -> { service().forgetDevice(device); return Boolean.TRUE; }); }
            finally { Arrays.fill(device, '\0'); }
        }
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).header(HttpHeaders.SET_COOKIE, erased().toString()).build();
    }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<DeviceView>> list(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        char[] device = deviceCookie(request);
        try {
            String client = MeRequestReader.client(request);
            var devices = AdminAccessController.invoke(() -> service().devices(token, client, adminToken, device));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(devices.stream()
                    .map(d -> new DeviceView(d.deviceId(), d.label(), d.createdAt(), d.lastUsedAt(), d.expiresAt(), d.current())).toList());
        } finally {
            Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0');
            if (device != null) Arrays.fill(device, '\0');
        }
    }

    @PostMapping(path = PATH + "/{deviceId}/revocations")
    public ResponseEntity<Void> untrust(@PathVariable String deviceId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(deviceId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            AdminAccessController.invoke(() -> { service().untrustDevice(token, client, adminToken, id); return Boolean.TRUE; });
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Only the administration's own pages: a request from any other origin, or with none, is refused. */
    private void origin(HttpServletRequest request) {
        String origin = request.getHeader("Origin");
        if (origin == null || !origins.contains(origin)) throw new ProfileHttpException(HttpStatus.FORBIDDEN, "ORIGIN_REFUSED");
    }

    static char[] deviceCookie(HttpServletRequest request) {
        Cookie[] cookies = request.getCookies();
        if (cookies == null) return null;
        char[] found = null;
        for (Cookie cookie : cookies) {
            if (!COOKIE.equals(cookie.getName())) continue;
            // Two cookies of that name: neither is trusted.
            if (found != null) { Arrays.fill(found, '\0'); return null; }
            String value = cookie.getValue();
            if (value == null || !value.matches("[A-Za-z0-9_-]{43}")) return null;
            found = value.toCharArray();
        }
        return found;
    }

    static ResponseCookie cookie(char[] token) {
        return ResponseCookie.from(COOKIE, new String(token)).httpOnly(true).secure(true).sameSite("Strict").path(PATH)
                .maxAge(PersistentAdminService.DEVICE_ABSOLUTE).build();
    }

    static ResponseCookie erased() {
        return ResponseCookie.from(COOKIE, "").httpOnly(true).secure(true).sameSite("Strict").path(PATH).maxAge(0).build();
    }

    private PersistentAdminService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
