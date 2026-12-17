package com.waka.identity.api;

import com.waka.mobility.ride.PersistentRideService;
import com.waka.operations.api.ApiExceptionHandler;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 17 December 2026 (the yellow line from the driver to his client): {@code GET /api/v1/rides/{id}/driver-way}.
 * Who may read it is proven in DriverWayTest and on MySQL.
 */
class RideDriverWayControllerTest {
    private final UUID ride = UUID.randomUUID();
    private final String ROUTE = "/api/v1/rides/" + ride + "/driver-way";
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

    @Test void theWayIsGivenAndNeverCached() throws Exception {
        when(rides.driverWay(any(), anyString(), any())).thenReturn(new PersistentRideService.DriverWay("_p~iF~ps|U_ulLnnqC"));
        mvc.perform(get(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"path\":\"_p~iF~ps|U_ulLnnqC\"}"));
        verify(rides).driverWay(any(), eq(client), eq(ride));
    }

    @Test void noWayIsANullPathNotAnError() throws Exception {
        when(rides.driverWay(any(), anyString(), any())).thenReturn(new PersistentRideService.DriverWay(null));
        mvc.perform(get(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(content().json("{\"path\":null}"));
    }

    @Test void theRideOfSomebodyElseDoesNotExist() throws Exception {
        when(rides.driverWay(any(), anyString(), any())).thenThrow(new com.waka.mobility.ride.RideException(com.waka.mobility.ride.RideException.Code.NOT_FOUND));
        mvc.perform(get(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isNotFound());
    }

    @Test void onlyASessionMayAskAndNothingRidesInTheUrl() throws Exception {
        mvc.perform(get(ROUTE).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get(ROUTE).header("Authorization", bearer)).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/rides/1/driver-way").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isBadRequest());
        mvc.perform(get(ROUTE).queryParam("latitude", "3.8").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isBadRequest());
        verifyNoInteractions(rides);
    }
}
