package com.waka.identity.api;

import com.waka.identity.admin.AccountSuspensions;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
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
 * Founder, 19 December 2026 (« Les 4 corrections »), ASSISTANCE: the sheet of one account, suspending it and lifting the
 * suspension. Both proofs on every route; problem+json errors, never kept by a cache. The body of a decision is exactly
 * {@code {"reason": "..."}} (1 to 300 characters) with an Idempotency-Key.
 */
@RestController
public final class AdminAccountsController {
    private static final String PATH = "/api/v1/admin/accounts/{accountId}";
    private final ObjectProvider<AccountSuspensions> services;
    public AdminAccountsController(ObjectProvider<AccountSuspensions> services) { this.services = services; }

    /** 200 the sheet; 404 RESOURCE_NOT_FOUND for an unknown account, or one out of the agent's reach. */
    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AccountSuspensions.AccountSheet> sheet(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().sheet(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 200 the sheet, suspended (the same key and body again: the same suspension). */
    @PostMapping(path = PATH + "/suspensions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AccountSuspensions.AccountSheet> suspend(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        return decide(accountId, request, true);
    }

    /** 200 the sheet, active again. */
    @PostMapping(path = PATH + "/suspension-lifts", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AccountSuspensions.AccountSheet> lift(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        return decide(accountId, request, false);
    }

    private ResponseEntity<AccountSuspensions.AccountSheet> decide(String accountId, HttpServletRequest request, boolean suspend) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        UUID key = LoginRequestReader.key(request);
        String reason = LoginRequestReader.textBody(request, Set.of("reason")).get("reason");
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> suspend ? service().suspend(token, client, adminToken, id, key, reason)
                    : service().lift(token, client, adminToken, id, key, reason)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private AccountSuspensions service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
}
