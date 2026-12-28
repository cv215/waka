package com.waka.identity.api;

import com.waka.identity.admin.AdminLiveRides;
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

/** Current operations only. No account, ride identifier, location or date can be requested. */
@RestController
public final class AdminLiveRidesController {
    private final ObjectProvider<AdminLiveRides> services;
    public AdminLiveRidesController(ObjectProvider<AdminLiveRides> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/live-rides", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminLiveRides.View> live(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            char[] adminToken = AdminAccessController.adminToken(request);
            try {
                String client = MeRequestReader.client(request);
                var service = services.getIfAvailable();
                if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
                return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                        .body(AdminAccessController.invoke(() -> service.view(token, client, adminToken)));
            } finally { Arrays.fill(adminToken, '\0'); }
        } finally { Arrays.fill(token, '\0'); }
    }
}
