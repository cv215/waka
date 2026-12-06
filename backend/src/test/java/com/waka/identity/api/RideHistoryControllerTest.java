package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.hamcrest.Matchers;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 6 December 2026: every item of {@code GET /api/v1/me/rides} carries {@code disputeUntil}, the deadline of a
 * payment dispute frozen when the ride ended: an ISO instant in UTC for a finished ride, written as null for any other.
 * The values themselves are proven on MySQL.
 */
class RideHistoryControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private PersistentRideService rides;
    private MockMvc mvc;

    @BeforeEach void setup() {
        rides = mock(PersistentRideService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("rides", rides);
        mvc = MockMvcBuilders.standaloneSetup(new RideController(beans.getBeanProvider(PersistentRideService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void aFinishedRideCarriesItsDeadlineInUtcAndAnyOtherRideCarriesNull() throws Exception {
        Instant created = Instant.parse("2026-12-06T08:00:00Z"), ended = created.plus(Duration.ofMinutes(25));
        GeoPoint dropoff = new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7679"));
        when(rides.pastRides(any(), eq(client))).thenReturn(List.of(
                new PersistentRideService.PastRide(UUID.randomUUID(), "shared", 1, 315, null, "finished", created, dropoff, ended,
                        ended.plus(Duration.ofHours(4))),
                new PersistentRideService.PastRide(UUID.randomUUID(), "shared", 1, 315, 315L, "cancelled_by_client", created, dropoff, null, null)));
        mvc.perform(get("/api/v1/me/rides").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].disputeUntil").value("2026-12-06T12:25:00Z"))
                .andExpect(jsonPath("$[1]", Matchers.hasKey("disputeUntil")))
                .andExpect(jsonPath("$[1].disputeUntil").value(Matchers.nullValue()));
        verify(rides).pastRides(any(), eq(client));
    }
}
