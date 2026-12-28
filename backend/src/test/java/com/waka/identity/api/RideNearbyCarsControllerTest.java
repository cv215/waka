package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class RideNearbyCarsControllerTest {
    private final UUID reference = UUID.randomUUID();
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final PersistentRideService rides = mock(PersistentRideService.class);
    private MockMvc mvc;

    @BeforeEach void setup() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("rides", rides);
        mvc = MockMvcBuilders.standaloneSetup(new RideController(beans.getBeanProvider(PersistentRideService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void quotesAndSearchesUseSeparateScopesAndNeverCache() throws Exception {
        var cell = new GeoPoint(new BigDecimal("3.876000"), new BigDecimal("11.520000"));
        when(rides.nearbyCars(any(), eq(client), eq(reference), eq(true))).thenReturn(List.of(cell));
        when(rides.nearbyCars(any(), eq(client), eq(reference), eq(false))).thenReturn(List.of());
        for (String scope : List.of("quotes", "searches")) {
            mvc.perform(get("/api/v1/" + scope + "/" + reference + "/nearby-cars")
                            .header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                    .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                    .andExpect(content().json(scope.equals("quotes") ? "[]" : "[{\"latitude\":3.876,\"longitude\":11.52}]"));
            verify(rides).nearbyCars(any(), eq(client), eq(reference), eq(scope.equals("searches")));
        }
    }

    @Test void neverAcceptAnArbitraryMapCentreOrUnauthenticatedLookup() throws Exception {
        for (String scope : List.of("quotes", "searches")) {
            String url = "/api/v1/" + scope + "/" + reference + "/nearby-cars";
            mvc.perform(get(url).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
            mvc.perform(get(url).queryParam("latitude", "3.8").header("Authorization", bearer)
                    .header("X-Waka-Client-Instance", client)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(rides);
    }
}
