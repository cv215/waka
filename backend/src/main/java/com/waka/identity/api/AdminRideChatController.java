package com.waka.identity.api;

import com.waka.identity.files.RideCallService;
import com.waka.identity.files.RideChatReview;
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
 * « Écran de lecture » (founder, 9 December 2026): ASSISTANCE reads the messages of the city ride a report is about.
 * Every reading is in the audit journal; 404 for a voyage report, an unknown report or one where the agent is a party.
 */
@RestController
public final class AdminRideChatController {
    private final ObjectProvider<RideChatReview> services;
    public AdminRideChatController(ObjectProvider<RideChatReview> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/incidents/{incidentId}/ride-messages", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<RideChatReview.ReviewMessage>> messages(@PathVariable String incidentId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().messages(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/incidents/{incidentId}/ride-calls", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<RideCallService.PastCall>> calls(@PathVariable String incidentId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().calls(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/incidents/{incidentId}/ride-messages/{messageId}/photo", produces = MediaType.IMAGE_JPEG_VALUE)
    public ResponseEntity<byte[]> photo(@PathVariable String incidentId, @PathVariable String messageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId), message = LoginRequestReader.uuid(messageId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            byte[] jpeg = AdminAccessController.invoke(() -> service().photo(token, client, adminToken, id, message)).jpeg();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.IMAGE_JPEG)
                    .header("X-Content-Type-Options", "nosniff")
                    .header("Content-Security-Policy", "default-src 'none'; sandbox").body(jpeg);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private RideChatReview service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
