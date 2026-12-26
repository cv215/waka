package com.waka.operations.api;

import java.util.Arrays;
import java.util.List;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.CorsRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/**
 * Lets the separate administration web app call the API from its own origin. Closed by default:
 * only origins listed explicitly in {@code WAKA_ADMIN_WEB_ORIGINS} are allowed, plain http only for a
 * local development host, never a wildcard. No cookies (proofs travel in headers), except the trusted-device cookie of
 * the administration (founder, 4 December 2026), on its own routes only. The same list holds the administration and the
 * web version of the app (WAKA_ADMIN_WEB_ORIGINS). Since 6 December 2026: DELETE on the administration routes only (media
 * library), and Retry-After readable by the browser on every route, so both apps can say when to try again after a 429.
 * Also since 6 December 2026: PUT on the administration routes only (K49, the payment-dispute window).
 * Review 7 (L5, 6 December 2026): the administration's routes ({@code /api/v1/admin/**}, so DELETE and PUT too) answer
 * only the administration's origins, never the app's web origin. They are listed in {@code WAKA_ADMIN_ORIGINS}; without
 * it, they are the origins of the shared list named as the server installer names the administration
 * ({@code https://admin.<domain>}) and the local development hosts. The trusted-device routes, which take the cookie,
 * answer those origins only, even when there are none (then no other origin at all).
 */
@Configuration
public class AdminWebCorsConfiguration implements WebMvcConfigurer {
    static final List<String> HEADERS = List.of("Authorization", "Content-Type", "Idempotency-Key",
            "X-Waka-Client-Instance", "X-Waka-Admin-Session", "X-Waka-Valid-Until", "X-Waka-Consent",
            // Founder, 20 December 2026: the map the screen shows, sent by the drivers' site too.
            "X-Ouimoon-Carte");
    /** Response headers a page of another origin may read: the request reference and the wait after a refusal. */
    static final List<String> EXPOSED = List.of("X-Request-Id", "Retry-After");
    /**
     * The app's routes that take PUT (9 December 2026); every other route of the app keeps GET, POST and PATCH. A new PUT
     * route of the app must be listed here, or the browser refuses it (12 December 2026: the nickname was refused).
     */
    static final List<String> APP_PUT = List.of("/api/v1/driver/presence", "/api/v1/driver/alert-settings",
            "/api/v1/me/connection-zone", "/api/v1/me/nickname",
            // 13 December 2026: the language of the activity notifications, sent by the site of the drivers too.
            "/api/v1/me/notification-language",
            // 15 December 2026: the car on an intercity voyage, sent by the site of the drivers.
            "/api/v1/voyages/{voyageId}/position",
            // 22 December 2026: where the driver waits for his passengers (K87).
            "/api/v1/driver/voyages/{voyageId}/meetings/{index}",
            // 18 December 2026: the kind of device the app opens on (founder, « Oui, le type seulement »).
            "/api/v1/me/device",
            // 22 December 2026: where the person is, sent just after « Urgence » by the site of the drivers too (K82).
            "/api/v1/emergency-alerts/{alertId}/position",
            // 22 December 2026: « Mes offres sur mesure », on or off, in the site of the drivers too (K88).
            "/api/v1/me/monthly-offer",
            // 26 December 2026: the WhatsApp number (K100) and the notice of an ordered ride (K102), in the site of the drivers too.
            "/api/v1/me/contact-number", "/api/v1/driver/order-alert-settings");
    private final List<String> origins, administration;

    public AdminWebCorsConfiguration(@Value("${waka.admin-web.allowed-origins:}") String configured,
            @Value("${waka.admin-web.admin-origins:}") String administration) {
        this.origins = parse(configured);
        this.administration = administration(configured, administration);
    }

    /**
     * Review 7 (L5): the administration's origins, those of {@code WAKA_ADMIN_ORIGINS} or, without it, those of the shared
     * list that the server installer names as the administration's. The trusted-device routes check them too.
     */
    public static List<String> administration(String configured, String administration) {
        List<String> listed = parse(administration);
        return listed.isEmpty() ? administration(parse(configured)) : listed;
    }

    /**
     * Review 7 (L5): without {@code WAKA_ADMIN_ORIGINS}, the administration's origins in the shared list: those the server
     * installer gives it ({@code https://admin.<domain>}) and the local development hosts (plain http is only for them).
     */
    static List<String> administration(List<String> origins) {
        return origins.stream().filter(origin -> origin.startsWith("https://admin.") || origin.startsWith("http://")).toList();
    }

    public static List<String> parse(String configured) {
        if (configured == null || configured.isBlank()) return List.of();
        List<String> parsed = Arrays.stream(configured.split(",")).map(String::trim).filter(s -> !s.isEmpty()).toList();
        for (String origin : parsed) {
            boolean local = origin.matches("http://(localhost|127\\.0\\.0\\.1)(:[0-9]{1,5})?");
            boolean secure = origin.matches("https://[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?(:[0-9]{1,5})?");
            if (!local && !secure) throw new IllegalArgumentException("ADMIN_WEB_ORIGIN_REFUSED");
        }
        return List.copyOf(parsed);
    }

    @Override
    public void addCorsMappings(CorsRegistry registry) {
        if (origins.isEmpty()) return;
        // Registered first, so these routes match before the others: the browser may send its HttpOnly cookie. Only from
        // the administration's origins, never the app's web origin, whatever the method (review 7, L5). With none, this
        // empty list refuses every origin, where the general rule below would let the app's in.
        for (String path : List.of("/api/v1/admin/trusted-devices", "/api/v1/admin/trusted-devices/**")) {
            registry.addMapping(path)
                    .allowedOrigins(administration.toArray(String[]::new))
                    .allowedMethods("GET", "POST")
                    .allowedHeaders(HEADERS.toArray(String[]::new))
                    .exposedHeaders(EXPOSED.toArray(String[]::new))
                    .allowCredentials(true)
                    .maxAge(600);
        }
        // Then the administration's other routes, before the general one: they alone may be called with DELETE or PUT, and
        // only from the administration's origins (review 7, L5). Without any, they follow the general rule (no DELETE nor PUT).
        if (!administration.isEmpty()) registry.addMapping("/api/v1/admin/**")
                .allowedOrigins(administration.toArray(String[]::new))
                .allowedMethods("GET", "POST", "PATCH", "DELETE", "PUT")
                .allowedHeaders(HEADERS.toArray(String[]::new))
                .exposedHeaders(EXPOSED.toArray(String[]::new))
                .allowCredentials(false)
                .maxAge(600);
        // 9 December 2026: the three routes of the app that take PUT, from the app's origins too. The driver side
        // (https://chauffeur.<domain>) calls the server of the site from another origin: without this, a driver could not go
        // online, set their ride alerts or their connection zone there. PUT nowhere else outside the administration.
        for (String path : APP_PUT) {
            registry.addMapping(path)
                    .allowedOrigins(origins.toArray(String[]::new))
                    .allowedMethods("GET", "PUT")
                    .allowedHeaders(HEADERS.toArray(String[]::new))
                    .exposedHeaders(EXPOSED.toArray(String[]::new))
                    .allowCredentials(false)
                    .maxAge(600);
        }
        registry.addMapping("/api/v1/**")
                .allowedOrigins(origins.toArray(String[]::new))
                .allowedMethods("GET", "POST", "PATCH")
                .allowedHeaders(HEADERS.toArray(String[]::new))
                .exposedHeaders(EXPOSED.toArray(String[]::new))
                .allowCredentials(false)
                .maxAge(600);
    }
}
