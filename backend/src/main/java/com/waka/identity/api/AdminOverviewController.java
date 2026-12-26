package com.waka.identity.api;

import com.waka.identity.admin.AdminOverview;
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

/** K103 (founder, 26 December 2026): the figures at the top of the administration, each part for who may read it. */
@RestController
public final class AdminOverviewController {
    private final ObjectProvider<AdminOverview> services;
    public AdminOverviewController(ObjectProvider<AdminOverview> services) { this.services = services; }

    /** Exactly {@code ?period=7d}, {@code ?period=30d} or {@code ?period=1y}; anything else is 400. */
    @GetMapping(path = "/api/v1/admin/overview", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminOverview.View> overview(HttpServletRequest request) throws IOException {
        String query = request.getQueryString();
        AdminOverview.Period period = switch (query == null ? "" : query) {
            case "period=7d" -> AdminOverview.Period.WEEK;
            case "period=30d" -> AdminOverview.Period.MONTH;
            case "period=1y" -> AdminOverview.Period.YEAR;
            default -> throw LoginRequestReader.invalid();
        };
        // The query is this route's only input (emptyGet would refuse it): no body, no other encoding.
        if (request.getHeader("Content-Encoding") != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().overview(token, client, adminToken, period)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private AdminOverview service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
