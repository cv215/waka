package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.ride.RideException;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 9 December 2026: the meeting point routes read exactly a point (and the answer to a proposal); the rules
 * (who, when, 500 m, six proposals) are proven on MySQL.
 */
class RideMeetingPointControllerTest {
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

    private org.springframework.test.web.servlet.ResultActions send(String path, String body) throws Exception {
        return mvc.perform(post("/api/v1/rides/" + ride + path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }

    @Test void aProposalIsExactlyAPointAndAnAnswerSaysYesOrNoToThePointSeen() throws Exception {
        var point = new GeoPoint(new BigDecimal("3.85"), new BigDecimal("11.502"));
        send("/meeting-point", "{\"latitude\":3.85,\"longitude\":11.502}").andExpect(status().isOk());
        verify(rides).proposeMeetingPoint(any(), eq(client), eq(ride), eq(point));
        send("/meeting-point/answer", "{\"accept\":true,\"latitude\":3.85,\"longitude\":11.502}").andExpect(status().isOk());
        verify(rides).answerMeetingPoint(any(), eq(client), eq(ride), eq(true), eq(point));
        send("/meeting-point/answer", "{\"accept\":false,\"latitude\":3.85,\"longitude\":11.502}").andExpect(status().isOk());
        verify(rides).answerMeetingPoint(any(), eq(client), eq(ride), eq(false), eq(point));
    }

    @Test void anythingElseIsRefusedBeforeTheService() throws Exception {
        for (String body : new String[] { "{\"latitude\":3.85}", "{\"latitude\":3.85,\"longitude\":11.502,\"priceXaf\":1}",
                "{\"latitude\":\"3.85\",\"longitude\":11.502}", "{\"latitude\":3.1234567,\"longitude\":11.502}" }) {
            send("/meeting-point", body).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "{\"accept\":\"yes\",\"latitude\":3.85,\"longitude\":11.502}", "{\"latitude\":3.85,\"longitude\":11.502}" }) {
            send("/meeting-point/answer", body).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(rides);
    }

    @Test void theServiceRefusalsHaveTheirOwnCodes() throws Exception {
        when(rides.proposeMeetingPoint(any(), anyString(), any(), any())).thenThrow(new RideException(RideException.Code.MEETING_TOO_FAR));
        send("/meeting-point", "{\"latitude\":3.9,\"longitude\":11.502}").andExpect(status().isUnprocessableContent())
                .andExpect(content().string(org.hamcrest.Matchers.containsString("MEETING_TOO_FAR")));
        when(rides.answerMeetingPoint(any(), anyString(), any(), anyBoolean(), any())).thenThrow(new RideException(RideException.Code.PROPOSAL_CHANGED));
        send("/meeting-point/answer", "{\"accept\":true,\"latitude\":3.85,\"longitude\":11.502}").andExpect(status().isConflict())
                .andExpect(content().string(org.hamcrest.Matchers.containsString("PROPOSAL_CHANGED")));
    }
}
