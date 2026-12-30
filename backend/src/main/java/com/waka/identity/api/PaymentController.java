package com.waka.identity.api;

import com.waka.finance.PaymentException;
import com.waka.finance.PaymentService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.util.Arrays;
import java.util.HashMap;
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
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/** R14 (K33): payments, the WAKA credit, withdrawals and the provider's signed notifications. Amounts of services are the server's. */
@RestController
public final class PaymentController {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_NOTIFICATION = 65536;
    private final ObjectProvider<PaymentService> services;
    private final AddressLimiter network = perNetwork(Clock.systemUTC());
    public PaymentController(ObjectProvider<PaymentService> services) { this.services = services; }

    /**
     * K75 (audit of 21 December 2026): the Mobile Money requests of one network address, 120 in ten minutes and 3 000 in a
     * day. Wide on purpose: Cameroon's operators put many phones behind one address; the account and the number have their
     * own limits ({@link PaymentService}).
     */
    static AddressLimiter perNetwork(Clock clock) {
        return new AddressLimiter(120, Duration.ofMinutes(10), 3_000, Duration.ofDays(1), clock);
    }

    /**
     * Body {purpose, targetId?, method, phone?, amountXaf?, replacesPaymentId?}; Idempotency-Key. {@code replacesPaymentId}
     * (K73): the payment of this service still waiting that the payer gives up with « Payer autrement ». 429
     * TOO_MANY_PAYMENT_REQUESTS with Retry-After (K75), the same whichever limit was reached.
     */
    @PostMapping(path = "/api/v1/payments", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.PaymentView> pay(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("purpose", "method"), Set.of("targetId", "phone", "amountXaf", "replacesPaymentId"));
        UUID target = body.containsKey("targetId") ? LoginRequestReader.uuid((String) body.get("targetId")) : null;
        Object given = body.get("replacesPaymentId");
        if (given != null && !(given instanceof String)) throw LoginRequestReader.invalid();
        UUID replaces = given == null ? null : LoginRequestReader.uuid((String) given);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().pay(token, client, key, (String) body.get("purpose"), target, (String) body.get("method"),
                    (String) body.get("phone"), (Integer) body.get("amountXaf"), replaces, () -> network.acquire(request)));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/payments/{paymentId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.PaymentView> payment(@PathVariable String paymentId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(paymentId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().read(token, client, id));
    }

    @GetMapping(path = "/api/v1/wallet", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WalletView> wallet(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().wallet(token, client));
    }

    /** What this account paid for a ride or a seat and nobody has received yet. Beside the wallet, as the answer below. */
    @GetMapping(path = "/api/v1/wallet/held", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.HeldView> held(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().held(token, client));
    }

    /** {state: open|soon}: whether the provider has activated the withdrawals. Beside the wallet, whose older copies of the app accept no new field. */
    @GetMapping(path = "/api/v1/wallet/withdrawal-opening", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WithdrawalOpening> withdrawalOpening(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().withdrawalOpening(token, client));
    }

    /** {minimumXaf} (K104): the smallest withdrawal, set by the founder. Beside the wallet for the same reason. */
    @GetMapping(path = "/api/v1/wallet/withdrawal-minimum", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WithdrawalMinimumView> withdrawalMinimum(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().withdrawalMinimum(token, client));
    }

    /** {pockets: {credit|earnings: {cm.mtn|cm.orange: {perMille, fixedXaf}}}} (K108): what a withdrawal costs today. */
    @GetMapping(path = "/api/v1/wallet/withdrawal-fees", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WithdrawalFeesView> withdrawalFees(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().withdrawalFees(token, client));
    }

    /**
     * Body {pocket: credit|earnings, totalXaf, method, phone}: only to the account's own verified number; Idempotency-Key.
     * {@code totalXaf} leaves the pocket, fee included (founder, 15 December 2026); the copies of the app installed before
     * send {@code amountXaf} instead, what the person receives. Exactly one of the two; the fee is always the server's.
     * {@code feeXaf}, with {@code totalXaf} only: the fee the person read. 409 WITHDRAWAL_FEE_CHANGED when it is higher now (K108).
     */
    @PostMapping(path = "/api/v1/withdrawals", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WithdrawalView> withdraw(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("pocket", "method", "phone"), Set.of("totalXaf", "amountXaf", "feeXaf"));
        if (body.containsKey("totalXaf") == body.containsKey("amountXaf")
                || body.containsKey("feeXaf") && !body.containsKey("totalXaf")) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            String pocket = (String) body.get("pocket"), method = (String) body.get("method"), phone = (String) body.get("phone");
            var view = invoke(() -> body.containsKey("totalXaf")
                    ? service().withdrawTotal(token, client, key, pocket, (Integer) body.get("totalXaf"), method, phone, (Integer) body.get("feeXaf"))
                    : service().withdraw(token, client, key, pocket, (Integer) body.get("amountXaf"), method, phone));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/withdrawals/{withdrawalId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PaymentService.WithdrawalView> withdrawal(@PathVariable String withdrawalId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(withdrawalId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().readWithdrawal(token, client, id));
    }

    /** From the provider, proved by its own header (Fapshi: x-wh-secret); no session. The body is only a reason to look the status up again. */
    @PostMapping(path = "/api/v1/payment-notifications")
    public ResponseEntity<Void> notification(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] body = request.getInputStream().readNBytes(MAX_NOTIFICATION + 1);
        if (body.length > MAX_NOTIFICATION) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);

        invoke(() -> { service().notification(body, request::getHeader); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    private interface Call<T> { T apply(char[] token, String client); }
    private <T> ResponseEntity<T> call(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    private static final Set<String> MONEY_FIELDS = Set.of("amountXaf", "totalXaf", "feeXaf");

    /** Exact fields: strings, and sums as plain positive integers of at most seven digits. */
    private static Map<String, Object> read(HttpServletRequest request, Set<String> required, Set<String> optional) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(1025);
        try {
            if (bytes.length > 1024) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!(required.contains(name) || optional.contains(name)) || fields.containsKey(name)) throw LoginRequestReader.invalid();
                    if (MONEY_FIELDS.contains(name)) {
                        if (value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[1-9][0-9]{0,6}")) throw LoginRequestReader.invalid();
                        fields.put(name, Integer.valueOf(parser.getText()));
                    } else if (value == JsonToken.VALUE_STRING && parser.getString().length() <= 64) {
                        fields.put(name, parser.getString());
                    } else {
                        throw LoginRequestReader.invalid();
                    }
                }
                if (!fields.keySet().containsAll(required) || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return fields;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private PaymentService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (PaymentException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case NOT_PAYABLE, INSUFFICIENT_CREDIT, CREDIT_LIMIT, WITHDRAWALS_PAUSED, WITHDRAWAL_FEE_CHANGED -> HttpStatus.CONFLICT;
                case PHONE_NOT_ACCOUNT, WITHDRAWAL_TOO_SMALL -> HttpStatus.UNPROCESSABLE_CONTENT;
                case NOT_AUTHENTIC -> HttpStatus.UNAUTHORIZED;
                // WITHDRAWALS_SOON as a 5xx: a page opened before 16 December 2026 does not know the code, and then says « momentanément
                // indisponible, réessaie plus tard » instead of an answer it could not check (founder's recording, 17 December 2026).
                case SERVICE_UNAVAILABLE, WITHDRAWALS_SOON -> HttpStatus.SERVICE_UNAVAILABLE;
                case TOO_MANY_PAYMENT_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
            };
            throw new ProfileHttpException(status, error.code() == PaymentException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name(),
                    error.retryAfterSeconds());
        }
    }
}
