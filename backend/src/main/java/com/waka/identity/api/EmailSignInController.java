package com.waka.identity.api;

import com.waka.identity.email.EmailException;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.SessionGrant;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.json.JsonFactory;

/**
 * K41 (founder, 4 December 2026): accounts by e-mail address and password.
 * <ul>
 *   <li>{@code POST /api/v1/auth/email-accounts} {email, password, clientInstanceRef}: 200 session at once, the address
 *   not yet verified (founder, 4 December 2026: no code at sign-up); 409 the address already has an account; 422 weak
 *   password; 429 too many tries.</li>
 *   <li>{@code POST /api/v1/auth/email-signups} {email, password, clientInstanceRef}: 202 {signupId}, the same answer
 *   whether or not the address already has an account; 422 weak password.</li>
 *   <li>{@code POST /api/v1/auth/email-signups/{signupId}/verifications} {code, clientInstanceRef}: 200 session, as a
 *   Google sign-in; 401 wrong or expired code; 409 the address was taken meanwhile.</li>
 *   <li>{@code POST /api/v1/auth/email-sessions} {email, password, clientInstanceRef}: 200 session; 401 wrong address
 *   or password (never which one); 429 too many failures for this address.</li>
 *   <li>{@code POST /api/v1/auth/password-resets} {email, clientInstanceRef}: 202 {resetId}, the same answer for an
 *   unknown address.</li>
 *   <li>{@code POST /api/v1/auth/password-resets/{resetId}/verifications} {code, password, clientInstanceRef}: 200
 *   session; every other session of the account ends.</li>
 *   <li>{@code POST /api/v1/me/payout-number-codes} {phoneNumber}: 202 {codeId}; the code goes to the account's
 *   address. {@code POST /api/v1/me/payout-number-codes/{codeId}/verifications} {code}: 204.</li>
 * </ul>
 * 503 when no e-mail service is configured. Every 429 carries Retry-After in whole seconds. Every answer carries
 * Cache-Control: no-store. Security review of 6 December 2026: sign-ins and code confirmations are limited per device
 * and per network address like the code requests (M3), and the payout-number route checks the session before counting
 * any limit (M2). Second review L-4 (6 December 2026): a sign-in or a code confirmation that opens a session gives back
 * its count per network address, and a sign-in is counted per network address and e-mail address (600 per 15 minutes
 * per network address alone), so failures against one address never lock out the others behind a carrier address.
 */
@RestController
public class EmailSignInController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<EmailAccounts> services;
    private final CodeRequestLimiter signups, resets, payouts, signIns, signupChecks, resetChecks;

    @Autowired
    public EmailSignInController(ObjectProvider<EmailAccounts> services) {
        // Codes (simulation of 5 December 2026, E8): per device and, as a backstop, per network address, one family each
        // (see CodeRequestLimiter). Sign-ins and code confirmations (review M3): the same scheme with wider ceilings.
        // Second review L-4: a sign-in counts per network address and e-mail address, under a looser ceiling per network address.
        this(services, CodeRequestLimiter.standard("RATE_LIMITED"), CodeRequestLimiter.standard("RATE_LIMITED"),
                CodeRequestLimiter.standard("RATE_LIMITED"), CodeRequestLimiter.signInsPerAddress("RATE_LIMITED"),
                CodeRequestLimiter.signIns("RATE_LIMITED"), CodeRequestLimiter.signIns("RATE_LIMITED"));
    }

    EmailSignInController(ObjectProvider<EmailAccounts> services, CodeRequestLimiter signups, CodeRequestLimiter resets,
            CodeRequestLimiter payouts, CodeRequestLimiter signIns, CodeRequestLimiter signupChecks, CodeRequestLimiter resetChecks) {
        this.services = services;
        this.signups = signups;
        this.resets = resets;
        this.payouts = payouts;
        this.signIns = signIns;
        this.signupChecks = signupChecks;
        this.resetChecks = resetChecks;
    }

    public record SignupStarted(UUID signupId) { }
    public record ResetStarted(UUID resetId) { }
    public record CodeStarted(UUID codeId) { }

    @PostMapping(path = "/api/v1/auth/email-accounts", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public void register(HttpServletRequest request, HttpServletResponse response) throws IOException {
        var input = LoginRequestReader.emailBody(request, Set.of("email", "password", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        char[] password = secret(input, "password");
        try {
            signups.check(request, client);
            try (SessionGrant grant = invoke(() -> service().register(input.get("email"), password, client))) { write(response, grant); }
        } finally { Arrays.fill(password, '\0'); }
    }

    @PostMapping(path = "/api/v1/auth/email-signups", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SignupStarted> signup(HttpServletRequest request) throws IOException {
        var input = LoginRequestReader.emailBody(request, Set.of("email", "password", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        char[] password = secret(input, "password");
        try {
            signups.check(request, client);
            UUID id = invoke(() -> service().startSignup(input.get("email"), password, client, AddressLimiter.address(request)));
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new SignupStarted(id));
        } finally { Arrays.fill(password, '\0'); }
    }

    @PostMapping(path = "/api/v1/auth/email-signups/{signupId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public void confirmSignup(@PathVariable String signupId, HttpServletRequest request, HttpServletResponse response) throws IOException {
        UUID id = LoginRequestReader.uuid(signupId);
        var input = LoginRequestReader.emailBody(request, Set.of("code", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        char[] code = digits(input);
        try {
            var counted = signupChecks.check(request, client);
            try (SessionGrant grant = invoke(() -> service().confirmSignup(id, code, client))) {
                signupChecks.succeeded(counted);
                write(response, grant);
            }
        } finally { Arrays.fill(code, '\0'); }
    }

    @PostMapping(path = "/api/v1/auth/email-sessions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public void signIn(HttpServletRequest request, HttpServletResponse response) throws IOException {
        var input = LoginRequestReader.emailBody(request, Set.of("email", "password", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        char[] password = secret(input, "password");
        try {
            var counted = signIns.check(request, client, input.get("email"));
            try (SessionGrant grant = invoke(() -> service().signIn(input.get("email"), password, client))) {
                signIns.succeeded(counted);
                write(response, grant);
            }
        } finally { Arrays.fill(password, '\0'); }
    }

    @PostMapping(path = "/api/v1/auth/password-resets", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ResetStarted> reset(HttpServletRequest request) throws IOException {
        var input = LoginRequestReader.emailBody(request, Set.of("email", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        resets.check(request, client);
        UUID id = invoke(() -> service().startReset(input.get("email"), client, AddressLimiter.address(request)));
        return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new ResetStarted(id));
    }

    @PostMapping(path = "/api/v1/auth/password-resets/{resetId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public void confirmReset(@PathVariable String resetId, HttpServletRequest request, HttpServletResponse response) throws IOException {
        UUID id = LoginRequestReader.uuid(resetId);
        var input = LoginRequestReader.emailBody(request, Set.of("code", "password", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        char[] code = digits(input), password = secret(input, "password");
        try {
            var counted = resetChecks.check(request, client);
            try (SessionGrant grant = invoke(() -> service().confirmReset(id, code, password, client))) {
                resetChecks.succeeded(counted);
                write(response, grant);
            }
        } finally { Arrays.fill(code, '\0'); Arrays.fill(password, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/payout-number-codes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<CodeStarted> payoutNumber(HttpServletRequest request) throws IOException {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var input = LoginRequestReader.body(request, Set.of("phoneNumber"));
            // Review M2: the session first, so a made-up bearer uses no device or address budget.
            invoke(() -> { service().authenticate(token, client); return Boolean.TRUE; });
            payouts.check(request, client);
            UUID id = invoke(() -> service().startPayoutNumber(token, client, input.get("phoneNumber"), AddressLimiter.address(request)));
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new CodeStarted(id));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/payout-number-codes/{codeId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> confirmPayoutNumber(@PathVariable String codeId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(codeId);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var input = LoginRequestReader.body(request, Set.of("code"));
            char[] code = digits(input);
            try {
                invoke(() -> { service().confirmPayoutNumber(token, client, id, code); return Boolean.TRUE; });
            } finally { Arrays.fill(code, '\0'); }
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    // ---- Internals ----

    private EmailAccounts service() {
        EmailAccounts service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static char[] secret(Map<String, String> input, String name) {
        String value = input.remove(name);
        if (value == null || value.length() > 512) throw LoginRequestReader.invalid();
        return value.toCharArray();
    }

    private static char[] digits(Map<String, String> input) {
        String value = input.remove("code");
        if (value == null || !value.matches("[0-9]{6}")) throw LoginRequestReader.invalid();
        return value.toCharArray();
    }

    /** The same session answer as a Google or SMS sign-in; the token is written directly, then erased. */
    static void write(HttpServletResponse response, SessionGrant grant) throws IOException {
        char[] token = grant.token();
        try {
            response.setStatus(200);
            response.setContentType(MediaType.APPLICATION_JSON_VALUE);
            response.setCharacterEncoding("UTF-8");
            response.setHeader("Cache-Control", "no-store");
            try (var writer = JSON.createGenerator(response.getOutputStream())) {
                writer.writeStartObject();
                writer.writeStringProperty("sessionId", grant.sessionId().toString());
                writer.writeStringProperty("accountId", grant.accountId().toString());
                writer.writeStringProperty("tokenType", "Bearer");
                writer.writeName("token"); writer.writeString(token, 0, token.length);
                writer.writeStringProperty("absoluteExpiresAt", grant.absoluteExpiresAt().toString());
                writer.writeStringProperty("idleExpiresAt", grant.idleExpiresAt().toString());
                writer.writeEndObject();
            }
        } finally { Arrays.fill(token, '\0'); }
    }

    static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (EmailException error) { throw status(error); }
    }

    static ResponseStatusException status(EmailException error) {
        // A limit says when to try again (Retry-After), with the same problem code as before.
        if (error.code() == EmailException.Code.RATE_LIMITED) {
            return new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "RATE_LIMITED", error.retryAfterSeconds());
        }
        // K81: the withdrawal number waits after a change of address; an older app says when to try again.
        if (error.code() == EmailException.Code.PAYOUT_NUMBER_WAIT) {
            return new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "PAYOUT_NUMBER_WAIT", error.retryAfterSeconds());
        }
        // Founder, 19 December 2026: the app says the account is suspended, in French and in English.
        if (error.code() == EmailException.Code.ACCOUNT_SUSPENDED) return new ProfileHttpException(HttpStatus.FORBIDDEN, "ACCOUNT_SUSPENDED", 0);
        return new ResponseStatusException(switch (error.code()) {
            case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
            case WEAK_PASSWORD -> HttpStatus.UNPROCESSABLE_CONTENT;
            case INVALID_CODE, INVALID_CREDENTIALS -> HttpStatus.UNAUTHORIZED;
            case RATE_LIMITED -> HttpStatus.TOO_MANY_REQUESTS;
            case EMAIL_ALREADY_USED, PHONE_ALREADY_USED, NO_EMAIL -> HttpStatus.CONFLICT;
            case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            case ACCOUNT_SUSPENDED -> HttpStatus.FORBIDDEN;
            case WRONG_PROOF, EMAIL_UNCHANGED -> HttpStatus.UNPROCESSABLE_CONTENT;
            case PROOF_NEEDED, EMAIL_ALREADY_CONFIRMED, TEAM_ACCOUNT -> HttpStatus.CONFLICT;
            case PAYOUT_NUMBER_WAIT -> HttpStatus.TOO_MANY_REQUESTS;
        });
    }
}
