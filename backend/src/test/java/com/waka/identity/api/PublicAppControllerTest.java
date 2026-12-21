package com.waka.identity.api;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;

import com.waka.controls.AppControls;
import com.waka.controls.AppService;
import com.waka.controls.SubscriptionPolicy;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

/** K77 (founder, 21 December 2026): what the phones follow, without an account, in the exact form they read. */
class PublicAppControllerTest {
    private AppControls.View view = new AppControls.View(Set.of(), Map.of(), List.of(), SubscriptionPolicy.OFF, "launch-v7");

    private MockMvc mvc(int perAddress, int total) {
        return MockMvcBuilders.standaloneSetup(new PublicAppController(() -> view,
                new AddressLimiter(perAddress, Duration.ofMinutes(15), 300_000, Duration.ofDays(1), Clock.systemUTC()),
                new PublicPreviewController.Ceiling(total, 6_000_000, Clock.systemUTC())))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private static String body(MvcResult result) throws Exception { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }

    /** Nothing decided yet: nothing on hold, no version asked for, no subscription. */
    @Test void nothingDecidedYet() throws Exception {
        MvcResult result = mvc(3_000, 600_000).perform(get("/api/v1/public/app")).andReturn();
        assertEquals(200, result.getResponse().getStatus());
        assertEquals("max-age=30", result.getResponse().getHeader("Cache-Control"));
        assertEquals("{\"android\":{\"client\":{\"minimum\":0,\"latest\":0},\"driver\":{\"minimum\":0,\"latest\":0}},\"paused\":[],"
                + "\"announcements\":[],\"subscription\":{\"active\":false,\"startsAt\":null,\"trialUntil\":null,\"priceXaf\":3000,\"trialDays\":7}}",
                body(result).replace("\"latest\":0,\"minimum\":0", "\"minimum\":0,\"latest\":0"));
    }

    /** Everything he can decide, and nothing about who decided it, the prices to come or the people. */
    @Test void everythingHeDecided() throws Exception {
        UUID id = UUID.randomUUID();
        view = new AppControls.View(Set.of(AppService.WITHDRAWALS, AppService.RIDES), Map.of("client", new AppControls.Build(3, 4)),
                List.of(new AppControls.Message(id, "Bonne fête.", "Happy holidays.", "everyone", "info")),
                new SubscriptionPolicy(true, 4_500, 10, Instant.parse("2027-01-05T00:00:00Z"), Instant.parse("2027-01-15T00:00:00Z")), "prix-1");
        String answer = body(mvc(3_000, 600_000).perform(get("/api/v1/public/app")).andReturn());
        assertEquals("{\"android\":{\"client\":{\"minimum\":3,\"latest\":4},\"driver\":{\"minimum\":0,\"latest\":0}},\"paused\":[\"rides\",\"withdrawals\"],"
                + "\"announcements\":[{\"id\":\"" + id + "\",\"fr\":\"Bonne fête.\",\"en\":\"Happy holidays.\",\"audience\":\"everyone\",\"tone\":\"info\"}],"
                + "\"subscription\":{\"active\":true,\"startsAt\":\"2027-01-05T00:00:00Z\",\"trialUntil\":\"2027-01-15T00:00:00Z\",\"priceXaf\":4500,\"trialDays\":10}}",
                answer.replace("\"latest\":0,\"minimum\":0", "\"minimum\":0,\"latest\":0").replace("\"latest\":4,\"minimum\":3", "\"minimum\":3,\"latest\":4"));
        assertFalse(answer.contains("prix-1"));
    }

    /** A flood is refused; a parameter too; a carrier's shared address keeps room for all its phones. */
    @Test void itsLimits() throws Exception {
        MockMvc small = mvc(2, 600_000);
        assertEquals(400, small.perform(get("/api/v1/public/app?x=1")).andReturn().getResponse().getStatus());
        assertEquals(200, small.perform(get("/api/v1/public/app")).andReturn().getResponse().getStatus());
        assertEquals(200, small.perform(get("/api/v1/public/app")).andReturn().getResponse().getStatus());
        assertEquals(429, small.perform(get("/api/v1/public/app")).andReturn().getResponse().getStatus());
        MockMvc full = mvc(3_000, 1);
        assertEquals(200, full.perform(get("/api/v1/public/app")).andReturn().getResponse().getStatus());
        assertEquals(429, full.perform(get("/api/v1/public/app")).andReturn().getResponse().getStatus());
    }
}
