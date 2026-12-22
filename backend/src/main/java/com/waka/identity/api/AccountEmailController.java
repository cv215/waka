package com.waka.identity.api;

import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.email.EmailException;
import com.waka.identity.session.EmailAccounts;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Instant;
import java.util.Arrays;
import java.util.Locale;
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
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K81 (22 December 2026): an address typed wrong at sign-up is seen, confirmed and changed by the person.
 * <ul>
 *   <li>{@code GET /api/v1/me/email}: 200 {email, confirmed, changeable, proof, payoutNumberFrom}, the bearer's own account
 *   only; {@code proof} is "password", "google" or null; {@code payoutNumberFrom} is null, or when the withdrawal number may
 *   change again.</li>
 *   <li>{@code POST /api/v1/me/email-confirmations} {}: 202 {codeId}, a code sent to the account's address; 409 NO_EMAIL or
 *   EMAIL_ALREADY_CONFIRMED. {@code POST .../{codeId}/verifications} {code}: 204.</li>
 *   <li>{@code POST /api/v1/me/email-changes} {email, password} or {email, idToken}: 202 {codeId}, a code sent to the new
 *   address, the same answer when it already has an account; 422 WRONG_PROOF or EMAIL_UNCHANGED; 409 PROOF_NEEDED, NO_EMAIL
 *   or TEAM_ACCOUNT. {@code POST .../{codeId}/verifications} {code}: 204, this session stays open and the others end; 409
 *   EMAIL_ALREADY_USED or TEAM_ACCOUNT when that came up since.</li>
 * </ul>
 * 422 WRONG_CODE for a wrong, expired or used code: a 401 is only for a session that no longer works, so a wrong password
 * never signs anyone out. 429 RATE_LIMITED with Retry-After; 503 without an e-mail service. Every answer carries
 * Cache-Control: no-store. The session is checked before any limit is counted.
 */
@RestController
public class AccountEmailController {
    public record OwnEmail(String email, boolean confirmed, boolean changeable, String proof, Instant payoutNumberFrom) {
        @Override public String toString() { return "OwnEmail[REDACTED]"; }
    }
    public record CodeStarted(UUID codeId) { }

    private final ObjectProvider<EmailAccounts> services;
    private final ObjectProvider<GoogleSignInService> google;
    private final CodeRequestLimiter confirmations, changes, checks;

    @Autowired
    public AccountEmailController(ObjectProvider<EmailAccounts> services, ObjectProvider<GoogleSignInService> google) {
        this(services, google, CodeRequestLimiter.standard("RATE_LIMITED"), CodeRequestLimiter.standard("RATE_LIMITED"),
                CodeRequestLimiter.signIns("RATE_LIMITED"));
    }

    AccountEmailController(ObjectProvider<EmailAccounts> services, ObjectProvider<GoogleSignInService> google, CodeRequestLimiter confirmations,
            CodeRequestLimiter changes, CodeRequestLimiter checks) {
        this.services = services;
        this.google = google;
        this.confirmations = confirmations;
        this.changes = changes;
        this.checks = checks;
    }

    @GetMapping(path = "/api/v1/me/email", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<OwnEmail> own(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var own = invoke(() -> service().ownAddress(token, client));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new OwnEmail(own.email(), own.confirmed(), own.changeable(),
                    own.proof() == null ? null : own.proof().name().toLowerCase(Locale.ROOT), own.payoutNumberFrom()));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/email-confirmations", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<CodeStarted> startConfirmation(HttpServletRequest request) throws IOException {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            LoginRequestReader.body(request, Set.of());
            signedIn(token, client);
            confirmations.check(request, client);
            UUID id = invoke(() -> service().startAddressConfirmation(token, client, AddressLimiter.address(request)));
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new CodeStarted(id));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/email-confirmations/{codeId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> confirm(@PathVariable String codeId, HttpServletRequest request) throws IOException {
        return verify(codeId, request, (token, client, id, code) -> service().confirmAddress(token, client, id, code));
    }

    @PostMapping(path = "/api/v1/me/email-changes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<CodeStarted> startChange(HttpServletRequest request) throws IOException {
        char[] token = MeRequestReader.bearer(request), password = null;
        try {
            String client = MeRequestReader.client(request);
            Map<String, String> input = LoginRequestReader.proofBody(request);
            String email = input.get("email"), secret = input.remove("password"), idToken = input.remove("idToken");
            // One proof, not both: the account decides which one it takes.
            if ((secret == null) == (idToken == null) || email.length() > 320 || secret != null && (secret.isEmpty() || secret.length() > 512)) {
                throw LoginRequestReader.invalid();
            }
            password = secret == null ? null : secret.toCharArray();
            char[] given = password;
            signedIn(token, client);
            changes.check(request, client);
            String network = AddressLimiter.address(request);
            UUID id = invoke(() -> given != null ? service().startAddressChange(token, client, email, given, network)
                    : googleService().startAddressChange(token, client, email, idToken, network));
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new CodeStarted(id));
        } finally {
            Arrays.fill(token, '\0');
            if (password != null) Arrays.fill(password, '\0');
        }
    }

    @PostMapping(path = "/api/v1/me/email-changes/{codeId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> confirmChange(@PathVariable String codeId, HttpServletRequest request) throws IOException {
        return verify(codeId, request, (token, client, id, code) -> service().confirmAddressChange(token, client, id, code));
    }

    // ---- Internals ----

    private interface Verification { void run(char[] token, String client, UUID id, char[] code); }

    private ResponseEntity<Void> verify(String codeId, HttpServletRequest request, Verification verification) throws IOException {
        UUID id = LoginRequestReader.uuid(codeId);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            String digits = LoginRequestReader.body(request, Set.of("code")).remove("code");
            if (!digits.matches("[0-9]{6}")) throw LoginRequestReader.invalid();
            char[] code = digits.toCharArray();
            try {
                signedIn(token, client);
                var counted = checks.check(request, client);
                invoke(() -> { verification.run(token, client, id, code); return Boolean.TRUE; });
                checks.succeeded(counted);
            } finally { Arrays.fill(code, '\0'); }
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The session first: a made-up bearer uses no device or address budget. */
    private void signedIn(char[] token, String client) {
        invoke(() -> { service().authenticate(token, client); return Boolean.TRUE; });
    }

    private EmailAccounts service() {
        EmailAccounts service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private GoogleSignInService googleService() {
        GoogleSignInService service = google.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (GoogleSignInService.Unavailable unavailable) { throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE); }
        catch (GoogleSignInService.Refused refused) { throw new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "WRONG_PROOF"); }
        catch (EmailException error) {
            throw switch (error.code()) {
                case INVALID_CODE -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "WRONG_CODE");
                case WRONG_PROOF, EMAIL_UNCHANGED -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, error.code().name());
                case NO_EMAIL, PROOF_NEEDED, EMAIL_ALREADY_CONFIRMED, EMAIL_ALREADY_USED, TEAM_ACCOUNT ->
                        new ProfileHttpException(HttpStatus.CONFLICT, error.code().name());
                default -> EmailSignInController.status(error);
            };
        }
    }
}
