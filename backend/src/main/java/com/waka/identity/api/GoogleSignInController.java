package com.waka.identity.api;

import com.waka.identity.application.CameroonMobilePhoneFormat;
import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.otp.OtpException;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.util.Arrays;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.json.JsonFactory;

/**
 * Sign-in with Google, and linking a Google account or a number to the signed-in account.
 * <ul>
 *   <li>{@code POST /api/v1/auth/google-sessions} {idToken, clientInstanceRef}: the same session answer as an SMS sign-in.</li>
 *   <li>{@code GET /api/v1/me/sign-in-methods}: {phone, google, googleAvailable}.</li>
 *   <li>{@code POST /api/v1/me/google-links} {idToken}, or {idToken, password} for an account that has a password (K81): 204 ;
 *   409 if this Google account opens another account, 422 if this account already has a Google account, 422 WRONG_PROOF for a
 *   wrong password, 503 PROOF_NEEDED when it is missing, 429 after too many wrong ones.</li>
 *   <li>{@code POST /api/v1/me/phone-links} {challengeId, phoneNumber, code} with Idempotency-Key: 204 ; 409 if the
 *   number opens another account, 422 if this account already has another number.</li>
 * </ul>
 */
@RestController
public class GoogleSignInController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<GoogleSignInService> services;

    public GoogleSignInController(ObjectProvider<GoogleSignInService> services) { this.services = services; }

    @PostMapping(path = "/api/v1/auth/google-sessions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public void signIn(HttpServletRequest request, HttpServletResponse response) throws IOException {
        var input = LoginRequestReader.googleBody(request, Set.of("idToken", "clientInstanceRef"));
        String client = LoginRequestReader.client(input.get("clientInstanceRef"));
        try (var grant = invoke(() -> service().signIn(input.get("idToken"), client))) {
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
    }

    /** K41: {@code phone} is now the withdrawal number; {@code email} and {@code password} tell what the account has. */
    public record Methods(boolean phone, boolean google, boolean googleAvailable, boolean email, boolean password) { }

    @GetMapping(path = "/api/v1/me/sign-in-methods", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Methods> methods(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var methods = invoke(() -> service().methods(token, client));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Methods(methods.phone(), methods.google(), service().available(),
                    methods.email(), methods.password()));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/me/google-links", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> linkGoogle(HttpServletRequest request) throws IOException {
        char[] token = MeRequestReader.bearer(request), password = null;
        try {
            String client = MeRequestReader.client(request);
            var input = LoginRequestReader.linkBody(request);
            String secret = input.remove("password");
            if (secret != null && (secret.isEmpty() || secret.length() > 512)) throw LoginRequestReader.invalid();
            password = secret == null ? null : secret.toCharArray();
            char[] given = password;
            invoke(() -> { service().linkGoogle(token, client, given, input.get("idToken")); return Boolean.TRUE; });
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally {
            Arrays.fill(token, '\0');
            if (password != null) Arrays.fill(password, '\0');
        }
    }

    @PostMapping(path = "/api/v1/me/phone-links", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> linkPhone(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var input = LoginRequestReader.body(request, Set.of("challengeId", "phoneNumber", "code"));
            UUID challenge = LoginRequestReader.uuid(input.get("challengeId"));
            String phone;
            try { phone = CameroonMobilePhoneFormat.normalize(input.get("phoneNumber")); }
            catch (IllegalArgumentException invalid) { throw LoginRequestReader.invalid(); }
            String supplied = input.remove("code");
            if (!supplied.matches("[0-9]{6}")) throw LoginRequestReader.invalid();
            char[] code = supplied.toCharArray();
            try {
                invoke(() -> { service().linkPhone(token, client, challenge, key, phone, code); return Boolean.TRUE; });
            } finally { Arrays.fill(code, '\0'); }
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    private GoogleSignInService service() {
        GoogleSignInService service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (GoogleSignInService.Unavailable unavailable) { throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE); }
        catch (GoogleSignInService.Refused refused) { throw new ResponseStatusException(HttpStatus.UNAUTHORIZED); }
        catch (com.waka.identity.email.EmailException error) {
            throw switch (error.code()) {
                case WRONG_PROOF -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "WRONG_PROOF");
                // Only an app installed before leaves the password out. It reads a 503 as « Service momentanément indisponible.
                // Réessaie plus tard. »; any other status would tell it something false about one of the two accounts.
                case PROOF_NEEDED -> new ProfileHttpException(HttpStatus.SERVICE_UNAVAILABLE, "PROOF_NEEDED");
                default -> EmailSignInController.status(error);
            };
        }
        catch (OtpException error) {
            throw new ResponseStatusException(switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
                case RATE_LIMITED, BUDGET_EXHAUSTED -> HttpStatus.TOO_MANY_REQUESTS;
                case VERIFICATION_INVALID -> HttpStatus.UNAUTHORIZED;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            });
        } catch (SessionException error) {
            throw new ResponseStatusException(switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
                // 409: the Google account or the number already opens another account. 422: this one already has its own.
                case GOOGLE_ALREADY_USED, PHONE_ALREADY_USED -> HttpStatus.CONFLICT;
                case ALREADY_LINKED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
                default -> HttpStatus.UNAUTHORIZED;
            });
        } catch (IllegalArgumentException invalid) {
            throw LoginRequestReader.invalid();
        }
    }
}
