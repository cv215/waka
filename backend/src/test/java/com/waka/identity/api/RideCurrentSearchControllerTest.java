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
 * Simulation of 5 December 2026 (E10): {@code GET /api/v1/me/current-search} answers 204 when the caller has no search
 * running, for the bearer's own account only. The 200 body and the search rules are proven on MySQL.
 */
class RideCurrentSearchControllerTest {
    private static final String ROUTE = "/api/v1/me/current-search";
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

    @Test void noSearchRunningIsAnEmptyAnswerThatIsNeverCached() throws Exception {
        when(rides.currentSearch(any(), anyString())).thenReturn(null);
        mvc.perform(get(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().string(""));
        verify(rides).currentSearch(any(), eq(client));
    }

    @Test void onlyASessionMayAskAndNothingRidesInTheUrl() throws Exception {
        mvc.perform(get(ROUTE).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get(ROUTE).header("Authorization", bearer)).andExpect(status().isUnauthorized());
        mvc.perform(get(ROUTE).queryParam("clientAccountId", UUID.randomUUID().toString())
                .header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isBadRequest());
        verifyNoInteractions(rides);
    }
}
