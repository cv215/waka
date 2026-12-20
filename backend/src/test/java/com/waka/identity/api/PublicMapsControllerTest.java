package com.waka.identity.api;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;

import com.waka.geo.MapProvider;
import com.waka.geo.MapsChoice;
import com.waka.geo.RouteEngineWatch;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.EnumMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

/** Founder, 20 December 2026: the phones read which map to show without any key; the monitoring hears when our engine falls. */
class PublicMapsControllerTest {
    private final Map<MapsChoice.Audience, MapProvider> chosen = new EnumMap<>(MapsChoice.Audience.class);
    private final AtomicBoolean engine = new AtomicBoolean(true);

    private MockMvc mvc(AddressLimiter limiter) {
        return mvc(limiter, new PublicPreviewController.Ceiling(20_000, 200_000, Clock.systemUTC()));
    }
    private MockMvc mvc(AddressLimiter limiter, PublicPreviewController.Ceiling phones) {
        return MockMvcBuilders.standaloneSetup(new PublicMapsController(a -> chosen.getOrDefault(a, MapProvider.GOOGLE), engine::get,
                limiter, phones, new AddressLimiter(30, Duration.ofMinutes(15), 1_000, Duration.ofDays(1), Clock.systemUTC()),
                new PublicPreviewController.Ceiling(2_000, 20_000, Clock.systemUTC())))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    /** Security review of 20 December 2026: a flood of the phones' route never makes the monitoring believe our engine fell. */
    @Test void theMonitoringHasItsOwnCeiling() throws Exception {
        MockMvc mvc = mvc(new AddressLimiter(60, Duration.ofMinutes(15), 1000, Duration.ofDays(1), Clock.systemUTC()),
                new PublicPreviewController.Ceiling(1, 1, Clock.systemUTC()));
        assertEquals(200, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus());
        assertEquals(429, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus());
        assertEquals(200, mvc.perform(get("/api/v1/health/maps")).andReturn().getResponse().getStatus());
    }
    private MockMvc mvc() { return mvc(new AddressLimiter(60, Duration.ofMinutes(15), 1000, Duration.ofDays(1), Clock.systemUTC())); }

    /**
     * Final review of 20 December 2026: a carrier gives one address to many phones, each reading once a minute at most;
     * a few dozen of them, all day, still follow the founder's choice.
     */
    @Test void manyPhonesBehindOneCarrierAddress() throws Exception {
        var beans = new org.springframework.beans.factory.support.StaticListableBeanFactory();
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new PublicMapsController(beans.getBeanProvider(MapsChoice.class),
                beans.getBeanProvider(RouteEngineWatch.class))).setControllerAdvice(new ApiExceptionHandler()).build();
        for (int read = 1; read <= 1_200; read++) {
            assertEquals(200, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus(), "read " + read);
        }
    }

    /** Final review of 20 December 2026: the monitoring's address has its own count, never eaten by the phones' route. */
    @Test void theMonitoringHasItsOwnAddressCount() throws Exception {
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new PublicMapsController(a -> chosen.getOrDefault(a, MapProvider.GOOGLE), engine::get,
                new AddressLimiter(2, Duration.ofMinutes(15), 100, Duration.ofDays(1), Clock.systemUTC()),
                new PublicPreviewController.Ceiling(20_000, 200_000, Clock.systemUTC()),
                new AddressLimiter(2, Duration.ofMinutes(15), 100, Duration.ofDays(1), Clock.systemUTC()),
                new PublicPreviewController.Ceiling(2_000, 20_000, Clock.systemUTC())))
                .setControllerAdvice(new ApiExceptionHandler()).build();
        assertEquals(200, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus());
        assertEquals(200, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus());
        assertEquals(429, mvc.perform(get("/api/v1/public/maps")).andReturn().getResponse().getStatus());
        assertEquals(200, mvc.perform(get("/api/v1/health/maps")).andReturn().getResponse().getStatus(), "its own count");
    }
    private static String body(MvcResult result) throws Exception { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }

    @Test void googleWhenNothingIsChosen() throws Exception {
        MvcResult result = mvc().perform(get("/api/v1/public/maps")).andReturn();
        assertEquals(200, result.getResponse().getStatus());
        assertEquals("{\"passengers\":\"google\",\"drivers\":\"google\",\"streets\":{\"day\":\"https://tiles.openfreemap.org/styles/positron\","
                + "\"night\":\"https://tiles.openfreemap.org/styles/dark\"}}", body(result));
        assertEquals("max-age=30", result.getResponse().getHeader("Cache-Control"));
    }

    @Test void followsTheChoice() throws Exception {
        MockMvc mvc = mvc();
        chosen.put(MapsChoice.Audience.DRIVERS, MapProvider.OUIMOON);
        String answer = body(mvc.perform(get("/api/v1/public/maps")).andReturn());
        assertEquals(true, answer.startsWith("{\"passengers\":\"google\",\"drivers\":\"ouimoon\","), answer);
    }

    @Test void noKeyEverLeaves() throws Exception {
        chosen.put(MapsChoice.Audience.PASSENGERS, MapProvider.OUIMOON);
        String answer = body(mvc().perform(get("/api/v1/public/maps")).andReturn());
        for (String secret : new String[] { "key", "token", "AIza", "pk.", "mapId" }) assertFalse(answer.contains(secret), secret);
    }

    @Test void limitedPerAddress() throws Exception {
        MockMvc mvc = mvc();
        for (int n = 0; n < 60; n++) {
            assertEquals(200, mvc.perform(get("/api/v1/public/maps").header("X-Forwarded-For", "198.51.100.7")).andReturn().getResponse().getStatus());
        }
        assertEquals(429, mvc.perform(get("/api/v1/public/maps").header("X-Forwarded-For", "198.51.100.7")).andReturn().getResponse().getStatus());
        assertEquals(200, mvc.perform(get("/api/v1/public/maps").header("X-Forwarded-For", "203.0.113.9")).andReturn().getResponse().getStatus(),
                "another address");
        assertEquals(400, mvc.perform(get("/api/v1/public/maps?carte=1").header("X-Forwarded-For", "203.0.113.9")).andReturn().getResponse().getStatus());
    }

    @Test void engineDownIsAnAlertOnlyWhenOuimoonIsChosen() throws Exception {
        MockMvc mvc = mvc();
        engine.set(false);
        MvcResult allGoogle = mvc.perform(get("/api/v1/health/maps")).andReturn();
        assertEquals(200, allGoogle.getResponse().getStatus());
        assertEquals("{\"ok\":true}", body(allGoogle));
        chosen.put(MapsChoice.Audience.DRIVERS, MapProvider.OUIMOON);
        MvcResult down = mvc.perform(get("/api/v1/health/maps")).andReturn();
        assertEquals(503, down.getResponse().getStatus());
        assertEquals("{\"ok\":false,\"reason\":\"ROUTE_ENGINE_DOWN\"}", body(down));
        assertEquals("no-store", down.getResponse().getHeader("Cache-Control"));
        engine.set(true);
        assertEquals(200, mvc.perform(get("/api/v1/health/maps")).andReturn().getResponse().getStatus());
    }

    /** Our engine is asked at most once a minute, and a failure of the question counts as silent. */
    @Test void theEngineIsAskedOnceAMinute() {
        var asked = new AtomicInteger();
        var now = new java.util.concurrent.atomic.AtomicReference<>(Instant.parse("2026-12-20T09:00:00Z"));
        Clock clock = new Clock() {
            @Override public java.time.ZoneId getZone() { return ZoneOffset.UTC; }
            @Override public Clock withZone(java.time.ZoneId zone) { return this; }
            @Override public Instant instant() { return now.get(); }
        };
        var watch = new RouteEngineWatch(() -> asked.incrementAndGet() == 1, clock);
        assertEquals(true, watch.answers());
        now.set(now.get().plusSeconds(59));
        assertEquals(true, watch.answers(), "kept");
        assertEquals(1, asked.get());
        now.set(now.get().plusSeconds(1));
        assertEquals(false, watch.answers());
        var failing = new RouteEngineWatch(() -> { throw new IllegalStateException("ROUTE_ENGINE"); }, clock);
        assertEquals(false, failing.answers());
    }
}
