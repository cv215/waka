package com.waka.identity.api;

import com.waka.identity.admin.AdminStatistics;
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

/** E6 (founder, 5 December 2026), STATISTICS: aggregate counts only, over 7, 30 or 90 days of Douala, today included. */
@RestController
public final class AdminStatisticsController {
    private final ObjectProvider<AdminStatistics> services;
    public AdminStatisticsController(ObjectProvider<AdminStatistics> services) { this.services = services; }

    /** Exactly {@code ?days=7}, {@code ?days=30} or {@code ?days=90}; anything else is 400. */
    @GetMapping(path = "/api/v1/admin/statistics", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminStatistics.StatisticsView> statistics(HttpServletRequest request) throws IOException {
        String query = request.getQueryString();
        int days = switch (query == null ? "" : query) {
            case "days=7" -> 7;
            case "days=30" -> 30;
            case "days=90" -> 90;
            default -> throw LoginRequestReader.invalid();
        };
        // The query is this route's only input (emptyGet would refuse it): no body, no other encoding.
        if (request.getHeader("Content-Encoding") != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().statistics(token, client, adminToken, days)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private AdminStatistics service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
