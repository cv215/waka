package com.waka.identity.api;

import com.waka.controls.AppService;
import com.waka.identity.admin.FounderControls;
import com.waka.identity.admin.FounderPrices;
import com.waka.identity.api.ExactBody.Type;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.DateTimeException;
import java.time.Instant;
import java.util.Arrays;
import java.util.Map;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K77 (founder, 21 December 2026: « une main mise total sur l'app »), CONTROLS only (K106). Exact bodies, an Idempotency-Key
 * for each change, answers never kept by a cache. 403 ACTION_NOT_ALLOWED without the function (before anything else); 409
 * IDEMPOTENCY_KEY_REUSED; 422 SETTING_OUT_OF_RANGE; 429 RATE_LIMITED with Retry-After beyond 40 changes in 24 hours.
 */
@RestController
public final class AdminControlsController {
    private static final String PATH = "/api/v1/admin/controls";
    private final ObjectProvider<FounderControls> controls;
    private final ObjectProvider<FounderPrices> prices;
    public AdminControlsController(ObjectProvider<FounderControls> controls, ObjectProvider<FounderPrices> prices) {
        this.controls = controls;
        this.prices = prices;
    }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> view(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return answer(request, (token, client, adminToken) -> controls().view(token, client, adminToken));
    }

    /** {@code {"paused": true | false}}. */
    @PutMapping(path = PATH + "/services/{service}", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> service(@PathVariable("service") String service, HttpServletRequest request) throws IOException {
        AppService which;
        try { which = AppService.parse(service); } catch (IllegalArgumentException unknown) { throw LoginRequestReader.invalid(); }
        UUID key = LoginRequestReader.key(request);
        boolean paused = ExactBody.read(request, 256, Map.of("paused", Type.BOOLEAN)).flag("paused");
        return answer(request, (token, client, adminToken) -> controls().service(token, client, adminToken, key, which, paused));
    }

    /** {@code {"active", "priceXaf": 500..20000, "trialDays": 1..90, "startsAt": instant | null}}; null: from now on. */
    @PutMapping(path = PATH + "/subscription", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> subscription(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        ExactBody body = ExactBody.read(request, 512, Map.of("active", Type.BOOLEAN, "priceXaf", Type.NUMBER, "trialDays", Type.NUMBER,
                "startsAt", Type.TEXT_OR_NULL));
        String start = body.text("startsAt");
        Instant startsAt;
        try { startsAt = start == null ? null : Instant.parse(start); } catch (DateTimeException malformed) { throw LoginRequestReader.invalid(); }
        return answer(request, (token, client, adminToken) -> controls().subscription(token, client, adminToken, key, body.flag("active"),
                body.number("priceXaf"), body.number("trialDays"), startsAt));
    }

    /** {@code app}: client or driver; {@code {"minimum", "latest"}}, the minimum never above the latest. */
    @PutMapping(path = PATH + "/android/{app}", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> android(@PathVariable("app") String app, HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        ExactBody body = ExactBody.read(request, 256, Map.of("minimum", Type.NUMBER, "latest", Type.NUMBER));
        return answer(request, (token, client, adminToken) -> controls().android(token, client, adminToken, key, app, body.number("minimum"),
                body.number("latest")));
    }

    /** {@code {"fr", "en": text | null, "audience", "tone", "shown", "push", "days"}}; three by notification in 24 hours at most. */
    @PostMapping(path = PATH + "/messages", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> announce(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        ExactBody body = ExactBody.read(request, 4_096, Map.of("fr", Type.TEXT, "en", Type.TEXT_OR_NULL, "audience", Type.TEXT, "tone", Type.TEXT,
                "shown", Type.BOOLEAN, "push", Type.BOOLEAN, "days", Type.NUMBER));
        return answer(request, (token, client, adminToken) -> controls().announce(token, client, adminToken, key, body.text("fr"), body.text("en"),
                body.text("audience"), body.text("tone"), body.flag("shown"), body.flag("push"), body.number("days")));
    }

    /** {@code {"withdrawn": true}}: off every screen; 404 when it is not one of the messages. */
    @PutMapping(path = PATH + "/messages/{id}", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderControls.ControlsView> withdraw(@PathVariable("id") String id, HttpServletRequest request) throws IOException {
        UUID message = LoginRequestReader.uuid(id), key = LoginRequestReader.key(request);
        if (!ExactBody.read(request, 256, Map.of("withdrawn", Type.BOOLEAN)).flag("withdrawn")) throw LoginRequestReader.invalid();
        return answer(request, (token, client, adminToken) -> controls().withdraw(token, client, adminToken, key, message));
    }

    @GetMapping(path = PATH + "/prices", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderPrices.PricesView> prices(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return answer(request, (token, client, adminToken) -> prices().view(token, client, adminToken));
    }

    /** What a change would sell, without selling it. 409 PRICES_CHANGED; 422 PRICES_OUT_OF_RANGE. */
    @PostMapping(path = PATH + "/prices/preview", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderPrices.Preview> preview(HttpServletRequest request) throws IOException {
        ExactBody body = percentages(request);
        return answer(request, (token, client, adminToken) -> prices().preview(token, client, adminToken, body.text("from"), body.number("seatPercent"),
                body.number("vipPercent")));
    }

    /** {@code {"from": the grid looked at, "seatPercent", "vipPercent"}}, whole percentages from -30 to 50. */
    @PutMapping(path = PATH + "/prices", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderPrices.PricesView> change(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        ExactBody body = percentages(request);
        return answer(request, (token, client, adminToken) -> prices().change(token, client, adminToken, key, body.text("from"),
                body.number("seatPercent"), body.number("vipPercent")));
    }

    /** {@code {"from": the grid looked at}}: the prices sold before the last change, on sale again. */
    @PutMapping(path = PATH + "/prices/previous", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderPrices.PricesView> restore(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        String from = ExactBody.read(request, 256, Map.of("from", Type.TEXT)).text("from");
        return answer(request, (token, client, adminToken) -> prices().restore(token, client, adminToken, key, from));
    }

    /** {@code {"from": the grid looked at}}: the prices of 21 December 2026, on sale again. */
    @PutMapping(path = PATH + "/prices/first", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderPrices.PricesView> first(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        String from = ExactBody.read(request, 256, Map.of("from", Type.TEXT)).text("from");
        return answer(request, (token, client, adminToken) -> prices().first(token, client, adminToken, key, from));
    }

    private static ExactBody percentages(HttpServletRequest request) throws IOException {
        return ExactBody.read(request, 256, Map.of("from", Type.TEXT, "seatPercent", Type.NUMBER, "vipPercent", Type.NUMBER));
    }

    private interface Asked<T> { T of(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> answer(HttpServletRequest request, Asked<T> asked) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> asked.of(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private FounderControls controls() { return ready(controls.getIfAvailable()); }
    private FounderPrices prices() { return ready(prices.getIfAvailable()); }
    private static <T> T ready(T service) {
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
