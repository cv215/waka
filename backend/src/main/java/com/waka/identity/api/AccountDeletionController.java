package com.waka.identity.api;

import com.waka.identity.email.EmailException;
import com.waka.identity.session.AccountDeletionException;
import com.waka.identity.session.AccountDeletions;
import com.waka.identity.session.EmailAccounts;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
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
 * Deleting one's own account (simulation of 5 December 2026, blocker B2; Google Play asks for it in the app).
 * <ul>
 *   <li>{@code GET /api/v1/me/account-deletion}: 200 {creditXaf, earningsXaf, blocker, renounceNeeded, delayDays,
 *   withdrawFirstXaf}; blocker is null or what to finish first.</li>
 *   <li>{@code POST /api/v1/me/account-deletion-codes} {}: 202 {codeId}, a code sent to the account's address; 409
 *   {code} with the blocker, or NO_EMAIL; 429 TOO_MANY_ATTEMPTS; 503 without an e-mail service.</li>
 *   <li>{@code POST /api/v1/me/account-deletion-codes/{codeId}/verifications} {code, renounceXaf: the balance shown and
 *   given up, in digits, "0" when none}: 200
 *   {dueAt}, the account is closed and every session ends; 422 WRONG_CODE, wrong or expired code (401 stays for a
 *   session that no longer works); 409 {code} with the blocker, or RENOUNCE_REQUIRED when the balance is not the one
 *   given up (read it again).</li>
 * </ul>
 * Only the bearer's own account. Every answer carries Cache-Control: no-store.
 */
@RestController
public class AccountDeletionController {
    public record Check(long creditXaf, long earningsXaf, String blocker, boolean renounceNeeded, long delayDays, long withdrawFirstXaf) { }
    public record CodeStarted(UUID codeId) { }
    public record Closed(Instant dueAt) { }

    private final ObjectProvider<EmailAccounts> services;
    private final AddressLimiter limiter;

    @Autowired
    public AccountDeletionController(ObjectProvider<EmailAccounts> services) {
        this(services, new AddressLimiter(10, Duration.ofMinutes(15), 30, Duration.ofDays(1), Clock.systemUTC()));
    }

    AccountDeletionController(ObjectProvider<EmailAccounts> services, AddressLimiter limiter) {
        this.services = services;
        this.limiter = limiter;
    }

    @GetMapping(path = "/api/v1/me/account-deletion", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Check> check(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().deletionCheck(token, client));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Check(view.creditXaf(), view.earningsXaf(),
                    view.blocker() == null ? null : view.blocker().name(), view.renounceNeeded(), AccountDeletions.DELAY.toDays(),
                    AccountDeletions.WITHDRAW_FIRST_XAF));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/account-deletion-codes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<CodeStarted> start(HttpServletRequest request) throws IOException {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            LoginRequestReader.body(request, Set.of());
            if (!limiter.allow(request)) throw new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "TOO_MANY_ATTEMPTS");
            UUID id = invoke(() -> service().startDeletion(token, client));
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(new CodeStarted(id));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/account-deletion-codes/{codeId}/verifications", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Closed> confirm(@PathVariable String codeId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(codeId);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var input = LoginRequestReader.body(request, Set.of("code", "renounceXaf"));
            String renounce = input.get("renounceXaf");
            if (renounce == null || !renounce.matches("0|[1-9][0-9]{0,5}")) throw LoginRequestReader.invalid();
            long renounceXaf = Long.parseLong(renounce);
            String digits = input.remove("code");
            if (digits == null || !digits.matches("[0-9]{6}")) throw LoginRequestReader.invalid();
            char[] code = digits.toCharArray();
            try {
                var closing = invoke(() -> service().confirmDeletion(token, client, id, code, renounceXaf));
                return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Closed(closing.dueAt()));
            } finally { Arrays.fill(code, '\0'); }
        } finally { Arrays.fill(token, '\0'); }
    }

    private EmailAccounts service() {
        EmailAccounts service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (AccountDeletionException blocked) { throw new ProfileHttpException(HttpStatus.CONFLICT, blocked.blocker().name()); }
        catch (EmailException error) {
            throw switch (error.code()) {
                case NO_EMAIL -> new ProfileHttpException(HttpStatus.CONFLICT, "NO_EMAIL");
                case INVALID_CODE -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "WRONG_CODE");
                case RATE_LIMITED -> new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "TOO_MANY_ATTEMPTS");
                default -> EmailSignInController.status(error);
            };
        }
    }
}
