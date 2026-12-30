package com.waka.identity.api;

import com.waka.identity.admin.StatisticsBaselines;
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
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Founder, 13 December 2026, STATISTICS_RESET: {@code {"category":"RIDES","action":"reset"}} counts a category again from
 * now; {@code "action":"restore"} gives its full figures back. Nothing is deleted; both are written to the journal.
 */
@RestController
public final class StatisticsResetController {
    private final ObjectProvider<StatisticsBaselines> services;
    public StatisticsResetController(ObjectProvider<StatisticsBaselines> services) { this.services = services; }

    @PostMapping(path = "/api/v1/admin/statistics/baselines", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<StatisticsBaselines.Baseline> change(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.body(request, Set.of("category", "action"));
        String category = body.get("category"), action = body.get("action");
        if (category == null || !category.matches("[A-Z]{3,16}") || !Set.of("reset", "restore").contains(action)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = null;
        try {
            adminToken = AdminAccessController.adminToken(request);
            char[] admin = adminToken;
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> "reset".equals(action)
                    ? service().reset(token, client, admin, category)
                    : service().restore(token, client, admin, category)));
        } finally {
            Arrays.fill(token, '\0');
            if (adminToken != null) Arrays.fill(adminToken, '\0');
        }
    }

    private StatisticsBaselines service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
