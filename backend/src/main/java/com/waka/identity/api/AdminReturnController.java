package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.incident.LostItemReturns;
import com.waka.mobility.incident.ReturnException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K116: ASSISTANCE follows the paid returns, opens one from a « lost_item » report, answers in place of a driver it called, and
 * decides the money of one that went wrong. Every decision has its reason in the journal; 404 when the agent is one of the two.
 */
@RestController
public final class AdminReturnController {
    private final ObjectProvider<LostItemReturns> services;
    public AdminReturnController(ObjectProvider<LostItemReturns> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/returns", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<LostItemReturns.AdminReturn>> followed(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, phone, adminToken) -> service().followed(token, phone, adminToken));
    }

    /** Body {reasonCode}. The return already open for this trip is given back unchanged. */
    @PostMapping(path = "/api/v1/admin/incidents/{incidentId}/returns", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.AdminReturn> open(@PathVariable String incidentId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        Map<String, Object> body = ReturnController.read(request, Set.of("reasonCode"), Set.of());
        return call(request, (token, phone, adminToken) -> service().openFor(token, phone, adminToken, id, (String) body.get("reasonCode")));
    }

    /** Body {found, latitude?, longitude?, reasonCode}. */
    @PostMapping(path = "/api/v1/admin/returns/{returnId}/answers", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.AdminReturn> answer(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        Map<String, Object> body = ReturnController.read(request, Set.of("found", "reasonCode"), Set.of("latitude", "longitude"));
        boolean found = (Boolean) body.get("found");
        GeoPoint there = ReturnController.place(body, false);
        if (there != null && !found) throw LoginRequestReader.invalid();
        return call(request, (token, phone, adminToken) -> service().answerFor(token, phone, adminToken, id, found, there, (String) body.get("reasonCode")));
    }

    /** Body {outcome: driver|client, reasonCode}. */
    @PostMapping(path = "/api/v1/admin/returns/{returnId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.AdminReturn> decide(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        Map<String, Object> body = ReturnController.read(request, Set.of("outcome", "reasonCode"), Set.of());
        return call(request, (token, phone, adminToken) -> service().decide(token, phone, adminToken, id, (String) body.get("outcome"), (String) body.get("reasonCode")));
    }

    @FunctionalInterface private interface Asked<T> { T of(char[] token, String phone, char[] adminToken); }
    private <T> ResponseEntity<T> call(HttpServletRequest request, Asked<T> asked) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String phone = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> {
                try { return asked.of(token, phone, adminToken); }
                catch (ReturnException error) { throw ReturnController.refused(error); }
            }));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private LostItemReturns service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
