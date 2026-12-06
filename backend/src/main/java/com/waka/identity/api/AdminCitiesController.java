package com.waka.identity.api;

import com.waka.identity.admin.AdminActiveByCity;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** Founder, 6 December 2026, STATISTICS: active clients and connected users city by city; counts only. */
@RestController
public final class AdminCitiesController {
    private final ObjectProvider<AdminActiveByCity> services;
    public AdminCitiesController(ObjectProvider<AdminActiveByCity> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/statistics/cities", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminActiveByCity.View> cities(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service.view(token, client, adminToken)));
        } finally {
            Arrays.fill(token, Character.MIN_VALUE);
            Arrays.fill(adminToken, Character.MIN_VALUE);
        }
    }
}
