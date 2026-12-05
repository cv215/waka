package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.notifications.NotificationService;
import com.waka.notifications.NotificationService.NotificationException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import java.util.function.Supplier;
import org.springframework.beans.factory.annotation.Autowired;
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
 * K45: the account's reminder switches, the phones that accepted notifications, and the one-click unsubscribe link of
 * the reminder e-mails (RFC 8058: a mail program POSTs it; a person opening the link sees one button, so that a link
 * checker following it does nothing).
 */
@RestController
public final class NotificationController {
    private static final String PAGE_SECURITY = "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'";
    private final ObjectProvider<NotificationService> services;
    private final AddressLimiter unsubscribing;
    private final Clock clock;

    @Autowired
    public NotificationController(ObjectProvider<NotificationService> services) {
        // Generous: the one-click requests come from the mail services' shared servers (Gmail, Yahoo), and the link's
        // secret (256 bits) cannot be guessed anyway. The limit only keeps a flood away.
        this(services, new AddressLimiter(600, Duration.ofMinutes(15), 20_000, Duration.ofDays(1), Clock.systemUTC()), Clock.systemUTC());
    }

    NotificationController(ObjectProvider<NotificationService> services, AddressLimiter unsubscribing, Clock clock) {
        this.services = services;
        this.unsubscribing = unsubscribing;
        this.clock = clock;
    }

    @GetMapping(path = "/api/v1/me/notification-preferences", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<NotificationService.Preferences> preferences(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return signedIn(request, (token, client) -> service().preferences(token, client));
    }

    /** Body {pushReminders, emailReminders}, each "true", "false", or "" to leave it as it is. */
    @PostMapping(path = "/api/v1/me/notification-preferences", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<NotificationService.Preferences> change(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.body(request, Set.of("pushReminders", "emailReminders"));
        Boolean push = choice(body.get("pushReminders")), email = choice(body.get("emailReminders"));
        return signedIn(request, (token, client) -> service().change(token, client, push, email));
    }

    /** Body {token, platform: android|web}: this phone accepted notifications. 204. */
    @PostMapping(path = "/api/v1/me/push-devices", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> register(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.googleBody(request, Set.of("token", "platform"));
        signedIn(request, (token, client) -> { service().registerDevice(token, client, body.get("token"), body.get("platform")); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /** Body {token}: signing out on this phone. 204. */
    @PostMapping(path = "/api/v1/me/push-devices/forget", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> forget(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.googleBody(request, Set.of("token"));
        signedIn(request, (token, client) -> { service().forgetDevice(token, client, body.get("token")); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /** The page behind the e-mail link: one button, nothing changes until it is pressed. */
    @GetMapping(path = "/api/v1/public/unsubscribe/{secret}", produces = MediaType.TEXT_HTML_VALUE)
    public ResponseEntity<String> page(@PathVariable String secret, HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        if (!NotificationService.UNSUBSCRIBE.matcher(secret).matches()) return html(HttpStatus.NOT_FOUND,
                "Lien incomplet", "Ce lien n’est pas complet. Ouvre-le depuis l’e-mail reçu, ou change ce choix dans l’application : Compte, Notifications.", null);
        return html(HttpStatus.OK, "Ne plus recevoir les rappels par e-mail ?",
                "Tu ne recevras plus les rappels de Ouimoon par e-mail. Les messages importants (codes, sécurité du compte) continuent.", secret);
    }

    /** The mail program's one-click POST (body List-Unsubscribe=One-Click), or the page's button. */
    @PostMapping(path = "/api/v1/public/unsubscribe/{secret}", produces = MediaType.TEXT_HTML_VALUE)
    public ResponseEntity<String> unsubscribe(@PathVariable String secret, HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null || request.getInputStream().readNBytes(201).length > 200) throw LoginRequestReader.invalid();
        if (!unsubscribing.allow(request)) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        if (!NotificationService.UNSUBSCRIBE.matcher(secret).matches()) throw LoginRequestReader.invalid();
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        service.unsubscribe(secret, Instant.now(clock));
        return html(HttpStatus.OK, "C’est fait", "Tu ne recevras plus les rappels de Ouimoon par e-mail. Tu peux les remettre à tout moment dans l’application : Compte, Notifications.", null);
    }

    // ---- Helpers ----

    private static Boolean choice(String value) {
        return switch (value) {
            case "true" -> Boolean.TRUE;
            case "false" -> Boolean.FALSE;
            case "" -> null;
            default -> throw LoginRequestReader.invalid();
        };
    }

    /** A tiny page: fixed texts only (the secret was checked against its pattern), no script, its own security policy. */
    private static ResponseEntity<String> html(HttpStatus status, String title, String text, String secret) {
        String form = secret == null ? "" : "<form method=\"post\" action=\"/api/v1/public/unsubscribe/" + secret + "\">"
                + "<button type=\"submit\">Ne plus recevoir les rappels</button></form>";
        String page = "<!doctype html><html lang=\"fr\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
                + "<meta name=\"robots\" content=\"noindex\"><title>Ouimoon</title><style>"
                + "body{margin:0;font-family:Arial,Helvetica,sans-serif;background:#fff;color:#000}main{max-width:440px;margin:0 auto;padding:48px 16px}"
                + "h1{font-size:24px;line-height:1.2;margin:0 0 12px}p{font-size:16px;line-height:1.5;margin:0 0 24px}"
                + "button{width:100%;min-height:52px;border:0;border-radius:12px;background:#000;color:#fff;font-size:16px;font-weight:bold;cursor:pointer}"
                + "@media (prefers-color-scheme:dark){body{background:#000;color:#fff}button{background:#fff;color:#000}}</style></head>"
                + "<body><main><p><strong>ouimoon</strong></p><h1>" + title + "</h1><p>" + text + "</p>" + form + "</main></body></html>";
        return ResponseEntity.status(status).cacheControl(CacheControl.noStore())
                .header("Content-Security-Policy", PAGE_SECURITY).header("X-Content-Type-Options", "nosniff")
                .header("Referrer-Policy", "no-referrer").contentType(new MediaType("text", "html", java.nio.charset.StandardCharsets.UTF_8)).body(page);
    }

    private interface Call<T> { T apply(char[] token, String client); }
    private <T> ResponseEntity<T> signedIn(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    private NotificationService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (NotificationException error) {
            throw new ProfileHttpException(HttpStatus.BAD_REQUEST, error.code().name());
        }
    }
}
