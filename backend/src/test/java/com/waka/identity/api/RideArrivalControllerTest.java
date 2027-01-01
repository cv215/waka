package com.waka.identity.api;

import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.ride.PersistentRideService.ArrivalView;
import com.waka.mobility.ride.RideException;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.nullValue;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** Founder, 16 December 2026 (« Demander au client »): the two routes of the arrival question; the rules are proven on MySQL. */
class RideArrivalControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID ride = UUID.randomUUID();
    private PersistentRideService rides;
    private MockMvc mvc;

    @BeforeEach void setup() {
        rides = mock(PersistentRideService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("rides", rides);
        mvc = MockMvcBuilders.standaloneSetup(new RideController(beans.getBeanProvider(PersistentRideService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private org.springframework.test.web.servlet.ResultActions answer(String body) throws Exception {
        return mvc.perform(post("/api/v1/rides/" + ride + "/arrival-answer").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }

    @Test void theAnswerIsExactlyYesOrNo() throws Exception {
        when(rides.answerArrival(any(), eq(client), eq(ride), eq(true))).thenReturn(new ArrivalView(ride, Instant.parse("2026-12-16T17:02:00Z"), "client", "confirmed", null, 1200, 0, null));
        answer("{\"arrived\":true}").andExpect(status().isOk()).andExpect(jsonPath("$.state").value("confirmed"))
                .andExpect(jsonPath("$.reservationId").value(ride.toString())).andExpect(jsonPath("$.incidentId").value(nullValue()));
        answer("{\"arrived\":false}").andExpect(status().isOk());
        verify(rides).answerArrival(any(), eq(client), eq(ride), eq(false));
    }

    @Test void anythingElseIsRefusedBeforeTheService() throws Exception {
        for (String body : new String[] { "{}", "{\"arrived\":\"true\"}", "{\"arrived\":1}", "{\"arrived\":null}", "[true]",
                "{\"arrived\":true,\"refundXaf\":320}", "{\"arrived\":true,\"clientAccountId\":\"" + UUID.randomUUID() + "\"}" }) {
            answer(body).andExpect(status().isBadRequest());
        }
        mvc.perform(post("/api/v1/rides/1%20OR%201=1/arrival-answer").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{\"arrived\":true}")).andExpect(status().isBadRequest());
        verifyNoInteractions(rides);
    }

    /** Founder, 31 December 2026: where the client's phone is, exactly a point; whether it counts is not said. */
    @Test void theClientsPhoneSaysWhereItIs() throws Exception {
        String route = "/api/v1/rides/" + ride + "/arrival-position";
        mvc.perform(post(route).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON)
                .content("{\"latitude\":3.87,\"longitude\":11.52}")).andExpect(status().isNoContent()).andExpect(content().string(""));
        verify(rides).clientAtArrival(any(), eq(client), eq(ride), eq(new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"))));
        reset(rides);
        for (String body : new String[] { "{}", "{\"latitude\":3.87}", "{\"latitude\":\"3.87\",\"longitude\":11.52}", "{\"latitude\":3.87,\"longitude\":11.52,\"near\":true}",
                "{\"latitude\":95,\"longitude\":11.52}" }) {
            mvc.perform(post(route).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        mvc.perform(post(route).contentType(MediaType.APPLICATION_JSON).content("{\"latitude\":3.87,\"longitude\":11.52}")).andExpect(status().is4xxClientError());
        verifyNoInteractions(rides);
    }

    @Test void withoutASessionNothingIsReadOrAnswered() throws Exception {
        mvc.perform(get("/api/v1/me/arrivals")).andExpect(status().is4xxClientError());
        mvc.perform(post("/api/v1/rides/" + ride + "/arrival-answer").contentType(MediaType.APPLICATION_JSON).content("{\"arrived\":true}"))
                .andExpect(status().is4xxClientError());
        verifyNoInteractions(rides);
    }

    @Test void theServiceRefusalsHaveTheirOwnCodes() throws Exception {
        for (var code : List.of(RideException.Code.ARRIVAL_NOT_ASKED, RideException.Code.ALREADY_ANSWERED, RideException.Code.ANSWER_CLOSED)) {
            reset(rides);
            when(rides.answerArrival(any(), anyString(), any(), anyBoolean())).thenThrow(new RideException(code));
            answer("{\"arrived\":false}").andExpect(status().isConflict()).andExpect(content().string(containsString(code.name())));
        }
        reset(rides);
        when(rides.answerArrival(any(), anyString(), any(), anyBoolean())).thenThrow(new RideException(RideException.Code.NOT_FOUND));
        answer("{\"arrived\":false}").andExpect(status().isNotFound());
    }

    @Test void theWaitingRidesOfTheAccount() throws Exception {
        when(rides.arrivals(any(), eq(client))).thenReturn(List.of(new ArrivalView(ride, Instant.parse("2026-12-16T17:02:00Z"), "driver", "asked", Instant.parse("2026-12-16T18:00:00Z"), null, 279, null)));
        mvc.perform(get("/api/v1/me/arrivals").header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].state").value("asked")).andExpect(jsonPath("$[0].createdAt").value("2026-12-16T17:02:00Z")).andExpect(jsonPath("$[0].driverXaf").value(279))
                .andExpect(jsonPath("$[0].answerBefore").value("2026-12-16T18:00:00Z")).andExpect(jsonPath("$[0].metres").value(nullValue()));
    }
}
