package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.DriverWithdrawals;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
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
 * Founder, 13 December 2026: withdrawing an approved driver is asked with a reason and decided by the chief examiner, the
 * deputy or the super administrator.
 * <ul>
 *   <li>{@code GET /api/v1/admin/driver-withdrawals}: the requests waiting, then the latest decided.</li>
 *   <li>{@code POST /api/v1/admin/driver-withdrawals} {@code {applicationId,key,reasonCode,details}}: asks.</li>
 *   <li>{@code POST .../{id}/accept} {@code {}} and {@code POST .../{id}/refuse} {@code {"reason":...}}: decides.</li>
 *   <li>{@code GET /api/v1/admin/approved-drivers[?after=&account=]}: the approved drivers, a page at a time.</li>
 * </ul>
 */
@RestController
public final class DriverWithdrawalController {
    private static final String UUID_PATTERN = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
    private final ObjectProvider<DriverWithdrawals> services;
    public DriverWithdrawalController(ObjectProvider<DriverWithdrawals> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/driver-withdrawals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<DriverWithdrawals.Withdrawal>> list(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        return authenticated(request, (token, client, admin) -> service().list(token, client, admin));
    }

    @PostMapping(path = "/api/v1/admin/driver-withdrawals", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverWithdrawals.Withdrawal> request(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.textBody(request, Set.of("applicationId", "key", "reasonCode", "details"));
        UUID application = uuid(body.get("applicationId")), key = uuid(body.get("key"));
        String reason = body.get("reasonCode"), details = body.get("details");
        return authenticated(request, (token, client, admin) -> service().request(token, client, admin, application, key, reason, details));
    }

    @PostMapping(path = "/api/v1/admin/driver-withdrawals/{id}/accept", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverWithdrawals.Withdrawal> accept(@PathVariable String id, HttpServletRequest request) throws IOException {
        UUID withdrawal = uuid(id);
        LoginRequestReader.body(request, Set.of());
        return authenticated(request, (token, client, admin) -> service().decide(token, client, admin, withdrawal, true, null));
    }

    @PostMapping(path = "/api/v1/admin/driver-withdrawals/{id}/refuse", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverWithdrawals.Withdrawal> refuse(@PathVariable String id, HttpServletRequest request) throws IOException {
        UUID withdrawal = uuid(id);
        String reason = LoginRequestReader.body(request, Set.of("reason")).get("reason");
        return authenticated(request, (token, client, admin) -> service().decide(token, client, admin, withdrawal, false, reason));
    }

    @GetMapping(path = "/api/v1/admin/approved-drivers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverWithdrawals.Page<DriverWithdrawals.ApprovedDriver>> approved(HttpServletRequest request) throws IOException {
        if (request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        Map<String, String> query = query(request.getQueryString(), Set.of("after", "account"));
        String after = query.get("after");
        UUID account = query.containsKey("account") ? uuid(query.get("account")) : null;
        return authenticated(request, (token, client, admin) -> service().approvedDrivers(token, client, admin, after, account));
    }

    /** Strict: only the names given, each once, plain values (cursors and identifiers need no escaping). */
    static Map<String, String> query(String raw, Set<String> allowed) {
        Map<String, String> fields = new HashMap<>();
        if (raw == null) return fields;
        if (raw.length() > 256) throw LoginRequestReader.invalid();
        for (String pair : raw.split("&", -1)) {
            int equal = pair.indexOf('=');
            if (equal <= 0) throw LoginRequestReader.invalid();
            String name = pair.substring(0, equal), value = pair.substring(equal + 1);
            if (!allowed.contains(name) || fields.containsKey(name) || !value.matches("[0-9a-f_-]{1,64}")) throw LoginRequestReader.invalid();
            fields.put(name, value);
        }
        return fields;
    }

    private interface Call<T> { T apply(char[] token, String client, char[] adminToken); }

    private static <T> ResponseEntity<T> authenticated(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = null;
        try {
            adminToken = AdminAccessController.adminToken(request);
            char[] admin = adminToken;
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client, admin)));
        } finally {
            Arrays.fill(token, '\0');
            if (adminToken != null) Arrays.fill(adminToken, '\0');
        }
    }

    private static UUID uuid(String value) {
        if (value == null || !value.matches(UUID_PATTERN)) throw LoginRequestReader.invalid();
        return UUID.fromString(value);
    }

    private DriverWithdrawals service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        }
    }
}
