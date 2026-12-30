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

    /** K84: what the driver earned and with whom; no field may carry the client's price, refund, points or account. */
    @Test void theDriversHistoryCarriesHisShareAndNothingOfTheClientsMoney() throws Exception {
        Instant created = Instant.parse("2026-12-22T08:00:00Z");
        UUID id = UUID.randomUUID();
        when(rides.drivenRides(any(), eq(client))).thenReturn(List.of(new PersistentRideService.DrivenRide(id, "shared", 1, 279, "finished", created,
                created.plus(Duration.ofMinutes(25)), "Marie", true, false)));
        mvc.perform(get("/api/v1/driver/past-rides").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("[{\"reservationId\":\"" + id + "\",\"mode\":\"shared\",\"seats\":1,\"driverXaf\":279,\"state\":\"finished\","
                        + "\"createdAt\":\"2026-12-22T08:00:00Z\",\"endedAt\":\"2026-12-22T08:25:00Z\",\"clientFirstName\":\"Marie\",\"paid\":true,"
                        + "\"shareHeld\":false}]", org.springframework.test.json.JsonCompareMode.STRICT));
    }

    @Test void theDriversHistoryNeedsASessionAndTakesNoParameter() throws Exception {
        mvc.perform(get("/api/v1/driver/past-rides").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        for (String query : new String[] { "?driver=" + UUID.randomUUID(), "?limit=1000", "?identite=1" }) {
            mvc.perform(get("/api/v1/driver/past-rides" + query).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                    .andExpect(status().isBadRequest());
        }
        verifyNoInteractions(rides);
        when(rides.drivenRides(any(), eq(client))).thenThrow(new com.waka.identity.session.SessionException(com.waka.identity.session.SessionException.Code.INVALID_SESSION));
        mvc.perform(get("/api/v1/driver/past-rides").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnauthorized());
    }

    /** An app from before 22 December 2026 refuses a field more: the verified identity is sent only when asked. */
    @Test void theVerifiedIdentityIsSentOnlyWhenAskedAndNeverAsANo() throws Exception {
        GeoPoint point = new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7679"));
        for (Boolean verified : new Boolean[] { null, true }) {
            when(rides.driverRides(any(), eq(client), eq(verified != null))).thenReturn(List.of(new PersistentRideService.RideView(UUID.randomUUID(), "shared", 1, 0, 279,
                    "confirmed", null, null, "driver", null, null, point, point, null, null, null, null, "Marie", 0, null, 0, null, verified)));
        }
        mvc.perform(get("/api/v1/driver/rides").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(jsonPath("$[0]", Matchers.not(Matchers.hasKey("clientIdentityVerified"))));
        mvc.perform(get("/api/v1/driver/rides?identite=1").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(jsonPath("$[0].clientIdentityVerified").value(true));
        for (String query : new String[] { "?identite=0", "?identite=1&identite=1", "?identite=1&x=2", "?" }) {
            mvc.perform(get(java.net.URI.create("/api/v1/driver/rides" + query)).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                    .andExpect(status().isBadRequest());
        }
    }
}
