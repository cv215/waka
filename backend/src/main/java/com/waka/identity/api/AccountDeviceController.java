package com.waka.identity.api;

import com.waka.identity.admin.AccountDevices;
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
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * The kind of device each account opens Ouimoon on (founder, 18 December 2026, « Oui, le type seulement » and « Totaux +
 * recherche »). The phone sends one kind of the list; the administration reads counts (STATISTICS) and, for the super
 * administrator only, the kinds of one account found by its address, sent in the body, never in the address of the page.
 */
@RestController
public final class AccountDeviceController {
    private final ObjectProvider<AccountDevices> services;
    public AccountDeviceController(ObjectProvider<AccountDevices> services) { this.services = services; }

    /** Exactly {kind}: one of {@link AccountDevices#KINDS}. 204, whether written or not. */
    @PutMapping(path = "/api/v1/me/device", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> report(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("kind"));
        String kind = body.get("kind");
        if (!AccountDevices.known(kind)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            AccountDevices service = service();
            try { service.report(token, client, kind); }
            catch (SessionException error) {
                throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                        ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
            }
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/statistics/devices", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AccountDevices.Totals> totals(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            AccountDevices service = service();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service.totals(token, client, adminToken)));
        } finally {
            Arrays.fill(token, Character.MIN_VALUE);
            Arrays.fill(adminToken, Character.MIN_VALUE);
        }
    }

    /** Exactly {email}. */
    @PostMapping(path = "/api/v1/admin/devices/search", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AccountDevices.Found> search(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        Map<String, String> body = LoginRequestReader.emailBody(request, Set.of("email"));
        String email = body.get("email");
        if (email == null || email.isBlank() || email.length() > 254) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            AccountDevices service = service();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service.search(token, client, adminToken, email)));
        } finally {
            Arrays.fill(token, Character.MIN_VALUE);
            Arrays.fill(adminToken, Character.MIN_VALUE);
        }
    }

    private AccountDevices service() {
        AccountDevices service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
