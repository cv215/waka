package com.waka.identity.api;

import com.waka.finance.MoneyControls;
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

/** Founder, 16 December 2026: the controls of the money. FINANCE reads them; the super administrator decides. */
@RestController
public final class AdminMoneyControlsController {
    private final ObjectProvider<MoneyControls> controls;
    public AdminMoneyControlsController(ObjectProvider<MoneyControls> controls) { this.controls = controls; }

    @GetMapping(path = "/api/v1/admin/finance/controls", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MoneyControls.Controls> controls(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client, admin) -> service().controls(token, client, admin));
    }

    /** Body {}: a control now, started by the server within 30 seconds. */
    @PostMapping(path = "/api/v1/admin/finance/controls/runs", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MoneyControls.Controls> run(HttpServletRequest request) throws IOException {
        LoginRequestReader.body(request, Set.of());
        return call(request, (token, client, admin) -> service().ask(token, client, admin));
    }

    /** Body {lines: undo|keep, forgedXaf, lastAlarm, reasonCode}: the withdrawals open again after an alarm. Super administrator, audited. */
    @PostMapping(path = "/api/v1/admin/finance/controls/reopenings", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MoneyControls.Controls> reopen(HttpServletRequest request) throws IOException {
        var body = LoginRequestReader.body(request, Set.of("lines", "forgedXaf", "lastAlarm", "reasonCode"));
        return call(request, (token, client, admin) -> service().reopen(token, client, admin, body.get("lines"), body.get("forgedXaf"), body.get("lastAlarm"), body.get("reasonCode")));
    }

    /** Body {reasonCode}: a difference with the provider that was looked at. Super administrator, audited. */
    @PostMapping(path = "/api/v1/admin/finance/gaps/{gapId}/closings", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MoneyControls.Controls> close(@PathVariable String gapId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(gapId);
        String reason = LoginRequestReader.body(request, Set.of("reasonCode")).get("reasonCode");
        return call(request, (token, client, admin) -> service().closeGap(token, client, admin, id, reason));
    }

    private interface Call<T> { T apply(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> call(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> call.apply(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private MoneyControls service() {
        var service = controls.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
