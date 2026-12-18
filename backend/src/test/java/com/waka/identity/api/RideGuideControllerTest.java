package com.waka.identity.api;

import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import com.waka.geo.GeoPoint;
import com.waka.geo.TurnByTurn;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.ride.RideException;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

/**
 * K69, the driver's voice guide: {@code POST /api/v1/rides/{id}/guide} with his position in the body, never in the address.
 * Who may read it is proven in DriverGuideTest and on MySQL.
 */
class RideGuideControllerTest {
    private final UUID ride = UUID.randomUUID();
    private final String ROUTE = "/api/v1/rides/" + ride + "/guide";
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private static final String HERE = "{\"latitude\":3.8667,\"longitude\":11.5167}";
    private PersistentRideService rides;
    private MockMvc mvc;

    @BeforeEach void setup() {
        rides = mock(PersistentRideService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("rides", rides);
        mvc = MockMvcBuilders.standaloneSetup(new RideController(beans.getBeanProvider(PersistentRideService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private org.springframework.test.web.servlet.ResultActions ask(String body) throws Exception {
        return mvc.perform(post(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }

    @Test void theRoadAndItsStepsAreGivenAndNeverCached() throws Exception {
        var at = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.5167"));
        when(rides.driverGuide(any(), anyString(), any(), any())).thenReturn(new PersistentRideService.DriverGuide("_p~iF~ps|U", 2500L, 300,
                List.of(new TurnByTurn.Step("roundabout", null, 2, "Rue Foch", at, 120))));
        ask(HERE).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"path\":\"_p~iF~ps|U\",\"metres\":2500,\"seconds\":300,\"steps\":[{\"kind\":\"roundabout\",\"side\":null,"
                        + "\"exit\":2,\"street\":\"Rue Foch\",\"at\":{\"latitude\":3.87,\"longitude\":11.5167},\"along\":120}]}"));
        verify(rides).driverGuide(any(), eq(client), eq(ride), eq(new GeoPoint(new BigDecimal("3.8667"), new BigDecimal("11.5167"))));
    }

    @Test void nothingToGuideIsEmptyNotAnError() throws Exception {
        when(rides.driverGuide(any(), anyString(), any(), any())).thenReturn(new PersistentRideService.DriverGuide(null, null, null, null));
        ask(HERE).andExpect(status().isOk()).andExpect(content().json("{\"path\":null,\"steps\":[]}"));
    }

    @Test void refusalsKeepTheirMeaning() throws Exception {
        when(rides.driverGuide(any(), anyString(), any(), any())).thenThrow(new RideException(RideException.Code.NOT_FOUND));
        ask(HERE).andExpect(status().isNotFound());
        reset(rides);
        when(rides.driverGuide(any(), anyString(), any(), any())).thenThrow(new RideException(RideException.Code.TOO_MANY_GUIDES));
        ask(HERE).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_GUIDES"));
        reset(rides);
        when(rides.driverGuide(any(), anyString(), any(), any())).thenThrow(new RideException(RideException.Code.SERVICE_UNAVAILABLE));
        ask(HERE).andExpect(status().isServiceUnavailable());
    }

    @Test void onlyASessionMayAskAndThePositionNeverRidesInTheAddress() throws Exception {
        mvc.perform(post(ROUTE).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content(HERE))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/v1/rides/1/guide").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(HERE)).andExpect(status().isBadRequest());
        mvc.perform(post(ROUTE).queryParam("latitude", "3.8").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(HERE)).andExpect(status().isBadRequest());
        for (String bad : List.of("{}", "{\"latitude\":3.8}", "{\"latitude\":\"3.8\",\"longitude\":11.5}", "{\"latitude\":3.1234567,\"longitude\":11.5}",
                "{\"latitude\":91,\"longitude\":11.5}", HERE.replace("}", ",\"destination\":1}"), "[]")) {
            ask(bad).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(rides);
    }
}
