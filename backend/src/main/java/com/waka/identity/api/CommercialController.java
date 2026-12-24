package com.waka.identity.api;

import com.waka.identity.admin.Commercials;
import com.waka.identity.session.SessionException;
import com.waka.referrals.ReferralException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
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
 * K92 (founder, 24 December 2026): « Comment as-tu connu Ouimoon ? » and the commercial's code, for the signed-in person's own
 * account only; the commercials and their counts, for the team. Never kept by a cache.
 */
@RestController
public final class CommercialController {
    private static final String ADMIN = "/api/v1/admin/commercials";
    private final ObjectProvider<Commercials> services;
    public CommercialController(ObjectProvider<Commercials> services) { this.services = services; }

    // ---- The person ----

    @GetMapping(path = "/api/v1/me/welcome", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.WelcomeView> welcome(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return person(request, HttpStatus.OK, (token, client) -> service().welcome(token, client));
    }

    /** Body {source}; the first answer stays. */
    @PostMapping(path = "/api/v1/me/welcome", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.WelcomeView> answer(HttpServletRequest request) throws IOException {
        String source = LoginRequestReader.body(request, Set.of("source")).get("source");
        if (!Commercials.SOURCES.contains(source)) throw LoginRequestReader.invalid();
        return person(request, HttpStatus.OK, (token, client) -> service().answer(token, client, source));
    }

    /** Body {code}: whose code it is, « Paul E. ». Changes nothing. */
    @PostMapping(path = "/api/v1/me/commercial/lookups", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.CommercialName> look(HttpServletRequest request) throws IOException {
        String code = code(request);
        return person(request, HttpStatus.OK, (token, client) -> service().look(token, client, code));
    }

    /** Body {code}: kept for good. The same code again: the same answer, {@code created} false. */
    @PostMapping(path = "/api/v1/me/commercial", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.LinkView> attach(HttpServletRequest request) throws IOException {
        String code = code(request);
        return person(request, HttpStatus.OK, (token, client) -> service().attach(token, client, code));
    }

    // ---- The team ----

    /** {@code month}: 2026-12. */
    @GetMapping(path = ADMIN + "/months/{month}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.MonthView> month(@PathVariable String month, HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return team(request, (token, client, adminToken) -> service().month(token, client, adminToken, month));
    }

    /** Body {commercialId, name, city}; the founder only. */
    @PostMapping(path = ADMIN, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.CommercialView> create(HttpServletRequest request) throws IOException {
        Map<String, String> b = LoginRequestReader.body(request, Set.of("commercialId", "name", "city"));
        UUID id = LoginRequestReader.uuid(b.get("commercialId"));
        return team(request, (token, client, adminToken) -> service().create(token, client, adminToken, id, b.get("name"), b.get("city")));
    }

    /** Body {action: stop|resume}; the founder only. */
    @PostMapping(path = ADMIN + "/{commercialId}/changes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.CommercialView> change(@PathVariable String commercialId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(commercialId);
        String action = LoginRequestReader.body(request, Set.of("action")).get("action");
        if (!Set.of("stop", "resume").contains(action)) throw LoginRequestReader.invalid();
        return team(request, (token, client, adminToken) -> service().change(token, client, adminToken, id, "resume".equals(action)));
    }

    /** The drivers' names: the founder and the deputy. */
    @GetMapping(path = ADMIN + "/{commercialId}/drivers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Commercials.DriversView> drivers(@PathVariable String commercialId, HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        UUID id = LoginRequestReader.uuid(commercialId);
        return team(request, (token, client, adminToken) -> service().drivers(token, client, adminToken, id));
    }

    // ---- Helpers ----

    private static String code(HttpServletRequest request) throws IOException {
        String code = LoginRequestReader.body(request, Set.of("code")).get("code");
        if (!Commercials.CODE.matcher(code).matches()) throw LoginRequestReader.invalid();
        return code;
    }
    private interface PersonCall<T> { T apply(char[] token, String client); }
    private interface TeamCall<T> { T apply(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> person(HttpServletRequest request, HttpStatus status, PersonCall<T> call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.status(status).cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }
    private static <T> ResponseEntity<T> team(HttpServletRequest request, TeamCall<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> call.apply(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private Commercials service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (com.waka.identity.admin.AdminException unreadable) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        } catch (ReferralException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case CODE_NOT_RECOGNIZED, SELF_REFERRAL, MUTUAL_REFERRAL, WINDOW_CLOSED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case TOO_MANY_ATTEMPTS -> HttpStatus.TOO_MANY_REQUESTS;
                case REFERRER_ALREADY_SET -> HttpStatus.CONFLICT;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            throw new ProfileHttpException(status, error.code().name());
        }
    }
}
