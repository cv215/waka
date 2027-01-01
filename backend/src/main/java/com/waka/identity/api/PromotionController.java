package com.waka.identity.api;

import com.waka.finance.PromotionException;
import com.waka.finance.PromotionService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Arrays;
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
 * K43: launch offers. The administration (PROMOTIONS) lists, creates, pauses, resumes and ends them, and a second person
 * (PROMOTION_APPROVAL) accepts or refuses those that wait; a client reads the offers he may use and types a code. The
 * discount itself is decided by the server when a driver accepts the ride.
 */
@RestController
public final class PromotionController {
    private static final Set<String> DRAFT = Set.of("promotionId", "kind", "code", "label", "discountKind", "discountValue",
            "maxDiscountXaf", "ridesPerClient", "maxUses", "budgetXaf", "startsAt", "endsAt");
    private final ObjectProvider<PromotionService> services;
    public PromotionController(ObjectProvider<PromotionService> services) { this.services = services; }

    // ---- Administration ----

    @GetMapping(path = "/api/v1/admin/promotions", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PromotionService.PromotionView>> list(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return admin(request, (token, client, adminToken) -> service().list(token, client, adminToken));
    }

    /**
     * Every field is text: promotionId (chosen by the page, a repeat creates nothing), kind code|first_rides|referred, code (""
     * but for a code), label, discountKind percent|amount, discountValue, maxDiscountXaf, ridesPerClient, maxUses ("" for no
     * limit), budgetXaf, startsAt ("" for now) and endsAt as ISO instants.
     */
    @PostMapping(path = "/api/v1/admin/promotions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PromotionService.PromotionView> create(HttpServletRequest request) throws IOException {
        Map<String, String> b = LoginRequestReader.body(request, DRAFT);
        var draft = new PromotionService.Draft(LoginRequestReader.uuid(b.get("promotionId")), b.get("kind"), blank(b.get("code")),
                b.get("label"), b.get("discountKind"), number(b.get("discountValue"), 6), number(b.get("maxDiscountXaf"), 6),
                number(b.get("ridesPerClient"), 2), b.get("maxUses").isEmpty() ? null : number(b.get("maxUses"), 7),
                number(b.get("budgetXaf"), 9), b.get("startsAt").isEmpty() ? null : time(b.get("startsAt")), time(b.get("endsAt")));
        return admin(request, (token, client, adminToken) -> service().create(token, client, adminToken, draft));
    }

    /** Body {action: pause|resume|end}. */
    @PostMapping(path = "/api/v1/admin/promotions/{promotionId}/changes", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PromotionService.PromotionView> change(@PathVariable String promotionId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(promotionId);
        String action = LoginRequestReader.body(request, Set.of("action")).get("action");
        return admin(request, (token, client, adminToken) -> service().change(token, client, adminToken, id, action));
    }

    /** Body {decision: accept|refuse}: the second person's answer to an offer that waits (PROMOTION_APPROVAL). */
    @PostMapping(path = "/api/v1/admin/promotions/{promotionId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PromotionService.PromotionView> decide(@PathVariable String promotionId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(promotionId);
        String decision = LoginRequestReader.body(request, Set.of("decision")).get("decision");
        if (!Set.of("accept", "refuse").contains(decision)) throw LoginRequestReader.invalid();
        return admin(request, (token, client, adminToken) -> service().decide(token, client, adminToken, id, "accept".equals(decision)));
    }

    // ---- Client ----

    /** {@code ?filleuls}: this app knows the offer of those who gave their sponsor's code (K117). */
    @GetMapping(path = "/api/v1/me/offers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PromotionService.OfferView>> offers(HttpServletRequest request) throws IOException {
        boolean referred = MeRequestReader.asked(request, Set.of("filleuls")).contains("filleuls");
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().offers(token, client, referred)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Body {code}. 201 when the code is new for this account, 200 when it was already there. */
    @PostMapping(path = "/api/v1/me/offer-codes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PromotionService.OfferView> claim(HttpServletRequest request) throws IOException {
        String code = LoginRequestReader.body(request, Set.of("code")).get("code");
        if (code.length() > 24) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var claim = invoke(() -> service().claim(token, client, code));
            return ResponseEntity.status(claim.created() ? HttpStatus.CREATED : HttpStatus.OK).cacheControl(CacheControl.noStore()).body(claim.offer());
        } finally { Arrays.fill(token, '\0'); }
    }

    // ---- Helpers ----

    private static String blank(String value) { return value.isEmpty() ? null : value; }
    private static int number(String value, int digits) {
        if (value == null || !value.matches("[1-9][0-9]{0," + (digits - 1) + "}")) throw LoginRequestReader.invalid();
        return Integer.parseInt(value);
    }
    private static Instant time(String value) {
        if (value == null || value.length() > 40) throw LoginRequestReader.invalid();
        try { return Instant.parse(value); } catch (DateTimeParseException wrong) { throw LoginRequestReader.invalid(); }
    }

    private interface Call<T> { T apply(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> admin(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> call.apply(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private PromotionService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (PromotionException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case CODE_NOT_RECOGNIZED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case TOO_MANY_ATTEMPTS -> HttpStatus.TOO_MANY_REQUESTS;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            throw new ProfileHttpException(status, error.code().name());
        }
    }
}
