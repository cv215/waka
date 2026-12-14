package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.notifications.ActivityNotifications;
import com.waka.notifications.NotificationService;
import com.waka.notifications.WebPushSender;
import com.waka.notifications.NotificationService.NotificationException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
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
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K45: the account's reminder switches, the phones that accepted notifications, and the one-click unsubscribe link of
 * the reminder e-mails (RFC 8058: a mail program POSTs it; a person opening the link sees one button, so that a link
 * checker following it does nothing).
 *
 * <p>Founder, 13 December 2026 (notifications that make clients open Ouimoon): the language of the texts, the intercity
 * routes looked for (two towns of Ouimoon's list), the notifications opened, and the website's public Web Push key.
 */
@RestController
public final class NotificationController {
    private static final String PAGE_SECURITY = "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'";
    private final ObjectProvider<NotificationService> services;
    private final ObjectProvider<ActivityNotifications> activities;
    private final ObjectProvider<WebPushSender> webPush;
    private final AddressLimiter unsubscribing;
    private final AddressLimiter reporting;
    private final Clock clock;

    @Autowired
    public NotificationController(ObjectProvider<NotificationService> services, ObjectProvider<ActivityNotifications> activities,
            ObjectProvider<WebPushSender> webPush) {
        // Generous: the one-click requests come from the mail services' shared servers (Gmail, Yahoo), and the link's
        // secret (256 bits) cannot be guessed anyway. The limit only keeps a flood away.
        this(services, activities, webPush, new AddressLimiter(600, Duration.ofMinutes(15), 20_000, Duration.ofDays(1), Clock.systemUTC()),
                // What the app reports (language, routes, opened): a few a day per person; shared mobile addresses keep room.
                new AddressLimiter(300, Duration.ofMinutes(15), 5_000, Duration.ofDays(1), Clock.systemUTC()), Clock.systemUTC());
    }

    NotificationController(ObjectProvider<NotificationService> services, AddressLimiter unsubscribing, Clock clock) {
        this(services, null, null, unsubscribing, new AddressLimiter(300, Duration.ofMinutes(15), 5_000, Duration.ofDays(1), clock), clock);
    }

    NotificationController(ObjectProvider<NotificationService> services, ObjectProvider<ActivityNotifications> activities,
            ObjectProvider<WebPushSender> webPush, AddressLimiter unsubscribing, AddressLimiter reporting, Clock clock) {
        this.services = services;
        this.activities = activities;
        this.webPush = webPush;
        this.unsubscribing = unsubscribing;
        this.reporting = reporting;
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
        // Never held back by the shared limit of the reports (second security review, 13 December 2026): behind a shared
        // address (a mobile network), others' reports must not stop anyone from turning the notifications off. Switching
        // again and again counts once a day in the founder's counts (register activity_optout_day, kept two days).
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

    /** Body {language: fr|en}: the language of the texts on this account's phones. 204. */
    @PutMapping(path = "/api/v1/me/notification-language", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> language(HttpServletRequest request) throws IOException {
        limit(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("language"));
        signedIn(request, (token, client) -> { service().changeLanguage(token, client, body.get("language")); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /** Body {from, to}: two town codes of Ouimoon's list, an intercity route looked for in the app. 204. */
    @PostMapping(path = "/api/v1/me/voyage-interests", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> route(HttpServletRequest request) throws IOException {
        limit(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("from", "to"));
        signedIn(request, (token, client) -> { activities().rememberRoute(token, client, body.get("from"), body.get("to")); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /** Body {id}: an activity notification of this account was opened. 204, whoever it belonged to. */
    @PostMapping(path = "/api/v1/me/activity-notifications/opened", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> opened(HttpServletRequest request) throws IOException {
        limit(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("id"));
        UUID id = uuid(body.get("id"));
        signedIn(request, (token, client) -> { activities().opened(token, client, id); return null; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /**
     * Body {token}: founder, 14 December 2026 (« fais un test réel pour que je puisse vérifier »), « M'envoyer une
     * notification maintenant ». 204 when this phone's push service took it; 404 NOT_REGISTERED when it is not a phone of
     * this account with « Activité et bons plans » on; 429 TOO_MANY_TRIALS after three in an hour; 502 PUSH_FAILED when
     * the push service failed; 503 without a push service.
     */
    @PostMapping(path = "/api/v1/me/activity-notifications/trial", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> trial(HttpServletRequest request) throws IOException {
        limit(request);
        Map<String, String> body = LoginRequestReader.googleBody(request, Set.of("token"));
        ActivityNotifications activity = activities();
        ActivityNotifications.Trial result = signedIn(request, (token, client) -> {
            if (!service().pushConfigured()) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return activity.trial(token, client, body.get("token"));
        }).getBody();
        if (result == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return switch (result) {
            case SENT -> ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
            case NOT_REGISTERED -> throw new ProfileHttpException(HttpStatus.NOT_FOUND, "NOT_REGISTERED");
            case TOO_MANY -> throw new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "TOO_MANY_TRIALS");
            case FAILED -> throw new ProfileHttpException(HttpStatus.BAD_GATEWAY, "PUSH_FAILED");
        };
    }

    /** The website's public Web Push key (VAPID, RFC 8292): public by design, the private half never leaves the server. */
    @GetMapping(path = "/api/v1/public/web-push-key", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, String>> webPushKey(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        var sender = webPush == null ? null : webPush.getIfAvailable();
        if (sender == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        // no-store like every answer of this server: the app refuses any other (browser check of 13 December 2026, where
        // « no-cache » kept the website from ever offering the notifications).
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("publicKey", sender.publicKey()));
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

    private void limit(HttpServletRequest request) {
        if (!reporting.allow(request)) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
    }

    private static UUID uuid(String value) {
        if (value == null || !value.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")) throw LoginRequestReader.invalid();
        return UUID.fromString(value);
    }

    private ActivityNotifications activities() {
        var service = activities == null ? null : activities.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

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
