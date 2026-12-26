package com.waka.operations.api;

import com.waka.identity.api.MeController;
import com.waka.identity.application.MeService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.web.servlet.config.annotation.CorsRegistry;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.options;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class AdminWebCorsConfigurationTest {
    private static final String ADMIN = "http://localhost:7357";

    @Test void closedByDefaultAndOnlyExplicitSafeOriginsAreAccepted() {
        assertEquals(java.util.List.of(), AdminWebCorsConfiguration.parse(""));
        assertEquals(java.util.List.of(ADMIN, "https://admin.example.org"),
                AdminWebCorsConfiguration.parse(ADMIN + ", https://admin.example.org"));
        for (String refused : new String[] { "*", "http://admin.example.org", "https://*.example.org", "null",
                "https://admin.example.org/path", "file://local", "http://localhost.evil.org" }) {
            assertThrows(IllegalArgumentException.class, () -> AdminWebCorsConfiguration.parse(refused), refused);
        }
    }

    /** Founder, 20 December 2026: the drivers' site, on another origin, says which map it shows. */
    @Test void theMapOfTheScreenCrossesOrigins() {
        assertTrue(AdminWebCorsConfiguration.HEADERS.contains("X-Ouimoon-Carte"));
    }

    @Test void preflightIsAnsweredOnlyForTheConfiguredOrigin() throws Exception {
        MockMvc open = mvc(ADMIN);
        open.perform(options("/api/v1/me").header("Origin", ADMIN).header("Access-Control-Request-Method", "GET")
                        .header("Access-Control-Request-Headers", "authorization,x-waka-client-instance,x-waka-admin-session"))
                .andExpect(status().isOk())
                .andExpect(header().string("Access-Control-Allow-Origin", ADMIN))
                .andExpect(header().doesNotExist("Access-Control-Allow-Credentials"));
        open.perform(options("/api/v1/me").header("Origin", "http://localhost:9999").header("Access-Control-Request-Method", "GET"))
                .andExpect(status().isForbidden())
                .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
        open.perform(options("/api/v1/me").header("Origin", ADMIN).header("Access-Control-Request-Method", "DELETE"))
                .andExpect(status().isForbidden());
        mvc("").perform(options("/api/v1/me").header("Origin", ADMIN).header("Access-Control-Request-Method", "GET"))
                .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
    }

    /** 6 December 2026: DELETE for the administration's routes only, and Retry-After readable by both web apps. */
    @Test void theAdministrationMayDeleteAndBothWebAppsReadRetryAfter() throws Exception {
        String app = "https://ouimoon.example.org", admin = "https://admin.ouimoon.example.org";
        MockMvc open = mvc(admin + "," + app);
        open.perform(options("/api/v1/admin/media/7f1c2d3e-0000-4000-8000-000000000001").header("Origin", admin)
                        .header("Access-Control-Request-Method", "DELETE")
                        .header("Access-Control-Request-Headers", "authorization,x-waka-client-instance,x-waka-admin-session"))
                .andExpect(status().isOk())
                .andExpect(header().string("Access-Control-Allow-Origin", admin))
                .andExpect(header().string("Access-Control-Allow-Methods", org.hamcrest.Matchers.containsString("DELETE")))
                .andExpect(header().doesNotExist("Access-Control-Allow-Credentials"));
        open.perform(options("/api/v1/me").header("Origin", app).header("Access-Control-Request-Method", "DELETE"))
                .andExpect(status().isForbidden());
        open.perform(options("/api/v1/admin/trusted-devices").header("Origin", admin).header("Access-Control-Request-Method", "DELETE"))
                .andExpect(status().isForbidden());
        // K49 (6 December 2026): PUT for the administration's routes only (the payment-dispute window).
        open.perform(options("/api/v1/admin/settings/payment-dispute-window").header("Origin", admin)
                        .header("Access-Control-Request-Method", "PUT")
                        .header("Access-Control-Request-Headers", "authorization,content-type,idempotency-key,x-waka-client-instance,x-waka-admin-session"))
                .andExpect(status().isOk())
                .andExpect(header().string("Access-Control-Allow-Methods", org.hamcrest.Matchers.containsString("PUT")));
        open.perform(options("/api/v1/me").header("Origin", app).header("Access-Control-Request-Method", "PUT"))
                .andExpect(status().isForbidden());
        open.perform(options("/api/v1/admin/trusted-devices").header("Origin", admin).header("Access-Control-Request-Method", "PUT"))
                .andExpect(status().isForbidden());
        for (String origin : new String[] { admin, app }) {
            open.perform(get("/api/v1/me").header("Origin", origin))
                    .andExpect(header().string("Access-Control-Allow-Origin", origin))
                    .andExpect(header().string("Access-Control-Expose-Headers", org.hamcrest.Matchers.containsString("Retry-After")))
                    .andExpect(header().string("Access-Control-Expose-Headers", org.hamcrest.Matchers.containsString("X-Request-Id")));
        }
    }

    /**
     * Review 7 (L5, 6 December 2026): the administration's routes, DELETE and PUT included, answer only the
     * administration's origins, never the app's web origin, whichever method; the app keeps its own routes.
     */
    @Test void theAdministrationRoutesAnswerOnlyTheAdministrationOrigins() throws Exception {
        String app = "https://ouimoon.example.org", admin = "https://admin.ouimoon.example.org";
        String headers = "authorization,content-type,idempotency-key,x-waka-client-instance,x-waka-admin-session";
        // Without WAKA_ADMIN_ORIGINS, the installer's name of the administration (https://admin.<domain>) and local hosts.
        assertEquals(java.util.List.of(admin, ADMIN), AdminWebCorsConfiguration.administration(
                AdminWebCorsConfiguration.parse(app + "," + admin + "," + ADMIN)));
        for (MockMvc open : new MockMvc[] { mvc(admin + "," + app), mvc(app + "," + admin, admin) }) {
            for (String method : new String[] { "PUT", "DELETE", "PATCH", "POST", "GET" }) {
                open.perform(options("/api/v1/admin/settings/payment-dispute-window").header("Origin", app)
                                .header("Access-Control-Request-Method", method).header("Access-Control-Request-Headers", headers))
                        .andExpect(status().isForbidden())
                        .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
            }
            for (String method : new String[] { "PUT", "DELETE" }) {
                open.perform(options("/api/v1/admin/media/7f1c2d3e-0000-4000-8000-000000000001").header("Origin", admin)
                                .header("Access-Control-Request-Method", method).header("Access-Control-Request-Headers", headers))
                        .andExpect(status().isOk())
                        .andExpect(header().string("Access-Control-Allow-Origin", admin))
                        .andExpect(header().string("Access-Control-Allow-Methods", org.hamcrest.Matchers.containsString(method)));
            }
            open.perform(get("/api/v1/me").header("Origin", app)).andExpect(header().string("Access-Control-Allow-Origin", app));
            open.perform(options("/api/v1/me").header("Origin", app).header("Access-Control-Request-Method", "PATCH"))
                    .andExpect(status().isOk());
        }
        // Listed explicitly, any name: only those; the shared list's others never reach the administration's routes.
        MockMvc listed = mvc(app + ",https://gestion.example.org", "https://gestion.example.org");
        listed.perform(options("/api/v1/admin/media/7f1c2d3e-0000-4000-8000-000000000001").header("Origin", "https://gestion.example.org")
                        .header("Access-Control-Request-Method", "DELETE"))
                .andExpect(status().isOk());
        listed.perform(options("/api/v1/admin/media/7f1c2d3e-0000-4000-8000-000000000001").header("Origin", app)
                        .header("Access-Control-Request-Method", "DELETE"))
                .andExpect(status().isForbidden());
        // 9 December 2026: the driver side (https://chauffeur.<domain>) is listed like the site. It calls the app's routes,
        // never the administration's, nor the trusted-device routes that take the cookie.
        String driver = "https://chauffeur.ouimoon.example.org";
        assertEquals(java.util.List.of(admin), AdminWebCorsConfiguration.administration(
                AdminWebCorsConfiguration.parse(admin + "," + app + "," + driver)));
        MockMvc installed = mvc(admin + "," + app + "," + driver);
        installed.perform(options("/api/v1/me").header("Origin", driver).header("Access-Control-Request-Method", "POST")
                        .header("Access-Control-Request-Headers", "content-type"))
                .andExpect(status().isOk()).andExpect(header().string("Access-Control-Allow-Origin", driver));
        for (String path : new String[] { "/api/v1/admin/media/7f1c2d3e-0000-4000-8000-000000000001", "/api/v1/admin/trusted-devices" }) {
            installed.perform(options(path).header("Origin", driver).header("Access-Control-Request-Method", "POST"))
                    .andExpect(status().isForbidden()).andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
        }
        // No administration origin at all: nobody may use DELETE or PUT there.
        mvc(app).perform(options("/api/v1/admin/settings/payment-dispute-window").header("Origin", app)
                        .header("Access-Control-Request-Method", "PUT"))
                .andExpect(status().isForbidden());
    }

    /**
     * 9 December 2026: on chauffeur.<domain>, « Passer en ligne » was refused (preflight 403), because going online is a PUT
     * and the app's routes allowed only GET, POST and PATCH from another origin. The three PUT routes of the app now answer
     * the app's origins; PUT stays refused on every other route of the app, and for an origin that is not listed.
     */
    @Test void theDriverSideMayGoOnlineSetItsAlertsAndItsZone() throws Exception {
        String app = "https://ouimoon.example.org", admin = "https://admin.ouimoon.example.org",
                driver = "https://chauffeur.ouimoon.example.org";
        String headers = "authorization,content-type,idempotency-key,x-waka-client-instance";
        MockMvc installed = mvc(admin + "," + app + "," + driver);
        for (String path : new String[] { "/api/v1/driver/presence", "/api/v1/driver/alert-settings", "/api/v1/me/connection-zone",
                "/api/v1/me/nickname", "/api/v1/me/device", "/api/v1/me/contact-number", "/api/v1/driver/order-alert-settings" }) {
            for (String origin : new String[] { driver, app }) {
                installed.perform(options(path).header("Origin", origin).header("Access-Control-Request-Method", "PUT")
                                .header("Access-Control-Request-Headers", headers))
                        .andExpect(status().isOk())
                        .andExpect(header().string("Access-Control-Allow-Origin", origin))
                        .andExpect(header().string("Access-Control-Allow-Methods", org.hamcrest.Matchers.containsString("PUT")))
                        .andExpect(header().doesNotExist("Access-Control-Allow-Credentials"));
            }
            installed.perform(options(path).header("Origin", "https://ailleurs.example.org").header("Access-Control-Request-Method", "PUT"))
                    .andExpect(status().isForbidden()).andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
            installed.perform(options(path).header("Origin", driver).header("Access-Control-Request-Method", "DELETE"))
                    .andExpect(status().isForbidden());
            installed.perform(get(path).header("Origin", driver)).andExpect(header().string("Access-Control-Allow-Origin", driver));
        }
        for (String path : new String[] { "/api/v1/me", "/api/v1/driver/proposals", "/api/v1/driver/presence/x" }) {
            installed.perform(options(path).header("Origin", driver).header("Access-Control-Request-Method", "PUT"))
                    .andExpect(status().isForbidden());
        }
        installed.perform(options("/api/v1/admin/settings/payment-dispute-window").header("Origin", driver)
                        .header("Access-Control-Request-Method", "PUT"))
                .andExpect(status().isForbidden());
    }

    /**
     * 12 December 2026: « Comment le chauffeur t'appelle » answered « Pas de réponse » on ouimoon.com, because its PUT
     * route was missing from the list. Every PUT route of the app must be in it. 26 December 2026: read from the
     * controllers themselves; the scan of the source missed a path written with a constant (the number, the order notice).
     */
    @Test void everyPutRouteOfTheAppIsAllowed() throws Exception {
        var scan = new org.springframework.context.annotation.ClassPathScanningCandidateComponentProvider(false);
        scan.addIncludeFilter(new org.springframework.core.type.filter.AnnotationTypeFilter(org.springframework.stereotype.Controller.class));
        java.util.Set<String> found = new java.util.TreeSet<>();
        for (var bean : scan.findCandidateComponents("com.waka")) {
            Class<?> controller = Class.forName(bean.getBeanClassName());
            var above = org.springframework.core.annotation.AnnotatedElementUtils.findMergedAnnotation(controller, org.springframework.web.bind.annotation.RequestMapping.class);
            for (var method : controller.getDeclaredMethods()) {
                var route = org.springframework.core.annotation.AnnotatedElementUtils.findMergedAnnotation(method, org.springframework.web.bind.annotation.RequestMapping.class);
                if (route == null || !java.util.List.of(route.method()).contains(org.springframework.web.bind.annotation.RequestMethod.PUT)) continue;
                for (String start : above == null || above.path().length == 0 ? new String[] { "" } : above.path())
                    for (String end : route.path().length == 0 ? new String[] { "" } : route.path()) found.add(start + end);
            }
        }
        found.removeIf(path -> path.startsWith("/api/v1/admin/"));
        assertTrue(found.contains("/api/v1/me/nickname") && found.contains("/api/v1/driver/presence"), "the scan reads the controllers");
        assertEquals(java.util.List.of(), found.stream().filter(path -> !AdminWebCorsConfiguration.APP_PUT.contains(path)).toList(), "missing from APP_PUT");
    }

    /**
     * Review 7 (L5): the trusted-device routes, the only ones that take a cookie, answer only the administration's
     * origins, whatever the method; never the app's web origin, even when no administration origin is known.
     */
    @Test void theTrustedDeviceRoutesNeverAnswerTheAppsWebOrigin() throws Exception {
        String app = "https://ouimoon.example.org", admin = "https://admin.ouimoon.example.org";
        String[] paths = { "/api/v1/admin/trusted-devices", "/api/v1/admin/trusted-devices/resumptions",
                "/api/v1/admin/trusted-devices/current/revocations" };
        for (MockMvc open : new MockMvc[] { mvc(admin + "," + app), mvc(app + "," + admin, admin) }) {
            for (String path : paths) {
                for (String method : new String[] { "GET", "POST", "PATCH", "PUT", "DELETE" }) {
                    open.perform(options(path).header("Origin", app).header("Access-Control-Request-Method", method)
                                    .header("Access-Control-Request-Headers", "content-type,x-waka-client-instance"))
                            .andExpect(status().isForbidden())
                            .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
                }
                open.perform(get(path).header("Origin", app))
                        .andExpect(status().isForbidden())
                        .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
                open.perform(options(path).header("Origin", admin).header("Access-Control-Request-Method", "POST")
                                .header("Access-Control-Request-Headers", "content-type,x-waka-client-instance"))
                        .andExpect(status().isOk())
                        .andExpect(header().string("Access-Control-Allow-Origin", admin))
                        .andExpect(header().string("Access-Control-Allow-Credentials", "true"));
            }
            open.perform(get("/api/v1/me").header("Origin", app)).andExpect(header().string("Access-Control-Allow-Origin", app));
        }
        // Listed explicitly, any name: only those.
        MockMvc listed = mvc(app + ",https://gestion.example.org", "https://gestion.example.org");
        listed.perform(options(paths[1]).header("Origin", "https://gestion.example.org").header("Access-Control-Request-Method", "POST"))
                .andExpect(status().isOk())
                .andExpect(header().string("Access-Control-Allow-Credentials", "true"));
        listed.perform(options(paths[1]).header("Origin", app).header("Access-Control-Request-Method", "POST"))
                .andExpect(status().isForbidden());
        // No administration origin at all: nobody, although the app's web origin is in the shared list.
        MockMvc none = mvc(app);
        for (String path : paths) {
            for (String method : new String[] { "GET", "POST" }) {
                none.perform(options(path).header("Origin", app).header("Access-Control-Request-Method", method))
                        .andExpect(status().isForbidden())
                        .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
            }
            none.perform(get(path).header("Origin", app))
                    .andExpect(status().isForbidden())
                    .andExpect(header().doesNotExist("Access-Control-Allow-Origin"));
        }
        none.perform(get("/api/v1/me").header("Origin", app)).andExpect(header().string("Access-Control-Allow-Origin", app));
        assertEquals(java.util.List.of(admin), AdminWebCorsConfiguration.administration(app + "," + admin, ""));
        assertEquals(java.util.List.of(), AdminWebCorsConfiguration.administration(app, ""));
        assertEquals(java.util.List.of("https://gestion.example.org"), AdminWebCorsConfiguration.administration(app, "https://gestion.example.org"));
    }

    private static MockMvc mvc(String origins) { return mvc(origins, ""); }

    private static MockMvc mvc(String origins, String administration) {
        var registry = new CorsRegistry();
        new AdminWebCorsConfiguration(origins, administration).addCorsMappings(registry);
        var beans = new DefaultListableBeanFactory();
        var source = new org.springframework.web.cors.UrlBasedCorsConfigurationSource();
        corsOf(registry).forEach(source::registerCorsConfiguration);
        return MockMvcBuilders.standaloneSetup(new MeController(beans.getBeanProvider(MeService.class)))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter(), new org.springframework.web.filter.CorsFilter(source)).build();
    }

    @SuppressWarnings("unchecked")
    private static java.util.Map<String, org.springframework.web.cors.CorsConfiguration> corsOf(CorsRegistry registry) {
        try {
            var method = CorsRegistry.class.getDeclaredMethod("getCorsConfigurations");
            method.setAccessible(true);
            return (java.util.Map<String, org.springframework.web.cors.CorsConfiguration>) method.invoke(registry);
        } catch (ReflectiveOperationException failure) { throw new AssertionError(failure); }
    }
}
