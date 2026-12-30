package com.waka.identity.api;

import com.waka.identity.admin.IncidentContexts;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K82 (audit of 21 December 2026): whom a report is about, and the « Urgence » alerts. ASSISTANCE only. Routes of their own:
 * an administration page left open keeps reading the queue it knows.
 */
@RestController
public final class AdminIncidentContextController {
    private final ObjectProvider<IncidentContexts> services;
    public AdminIncidentContextController(ObjectProvider<IncidentContexts> services) { this.services = services; }

    /** 200 the alerts not closed for good: which reports of the queue they are, and when. */
    @GetMapping(path = "/api/v1/admin/emergency-alerts", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<IncidentContexts.AlertLine>> alerts(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().alerts(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 200 the trip and the two accounts; 404 RESOURCE_NOT_FOUND for a report out of the agent's reach. */
    @GetMapping(path = "/api/v1/admin/incidents/{incidentId}/context", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<IncidentContexts.Context> context(@PathVariable String incidentId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().context(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 200 the « Non » of the report's client in 30 days; 404 as the context. A route of its own: an open page keeps the context it knows. */
    @GetMapping(path = "/api/v1/admin/incidents/{incidentId}/arrival-answers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<IncidentContexts.ArrivalAnswers> arrivalAnswers(@PathVariable String incidentId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().arrivalAnswers(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private IncidentContexts service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
}
