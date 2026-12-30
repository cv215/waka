package com.waka.identity.api;

import com.waka.identity.admin.CameroonCities;
import com.waka.identity.admin.ConnectionZones;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Connections by town (founder, 7 December 2026). The phone sends the town it is in, never its point; the administration
 * reads counts only, under CONNECTION_ZONES, each reading in the audit journal.
 */
@RestController
public final class ConnectionZoneController {
    private final ObjectProvider<ConnectionZones> services;
    public ConnectionZoneController(ObjectProvider<ConnectionZones> services) { this.services = services; }

    /** Exactly {city}: a code of the towns of Cameroon, or AUTRE. 204, whether written or not. */
    @PutMapping(path = "/api/v1/me/connection-zone", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> report(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("city"));
        String city = body.get("city");
        if (city == null || !city.matches("[A-Z]{2,16}") || !CameroonCities.reportable(city)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            ConnectionZones service = service();
            try { service.report(token, client, city); }
            catch (SessionException error) {
                throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                        ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
            }
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/statistics/zones", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ConnectionZones.View> zones(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            ConnectionZones service = service();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service.view(token, client, adminToken)));
        } finally {
            Arrays.fill(token, Character.MIN_VALUE);
            Arrays.fill(adminToken, Character.MIN_VALUE);
        }
    }

    private ConnectionZones service() {
        ConnectionZones service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
