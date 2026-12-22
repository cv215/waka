package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.voyage.VoyageException;
import com.waka.mobility.voyage.VoyageLiveService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of the voyage on the road; who may see the car is covered by the opt-in MySQL test. */
class VoyageLiveControllerTest {
    private final String client = UUID.randomUUID().toString();
    private final UUID id = UUID.randomUUID();

    @Test void everyRouteNeedsASessionAndAnAssembledService() throws Exception {
        var service = mock(VoyageLiveService.class);
        for (var request : List.of(get("/api/v1/voyages/" + id + "/road"), get("/api/v1/town-roads/DSCHANG/BAFOUSSAM"),
                post("/api/v1/voyages/" + id + "/departures"), post("/api/v1/voyages/" + id + "/arrivals"),
                get("/api/v1/driver/voyages/" + id + "/live"), get("/api/v1/voyage-reservations/" + id + "/live"),
                get("/api/v1/voyage-reservations/" + id + "/dispute-deadline"),
                put("/api/v1/voyages/" + id + "/position").contentType(MediaType.APPLICATION_JSON).content("{\"latitude\":5.4,\"longitude\":10.1}"))) {
            mvc(service).perform(request).andExpect(status().isUnauthorized());
        }
        verifyNoInteractions(service);
        mvc(null).perform(own(get("/api/v1/voyages/" + id + "/road"))).andExpect(status().isServiceUnavailable())
                .andExpect(header().string("Cache-Control", "no-store"));
    }

    @Test void aMalformedPositionOrTownNeverReachesTheService() throws Exception {
        var service = mock(VoyageLiveService.class);
        for (String body : new String[] { "{}", "[]", "{\"latitude\":5.4}", "{\"latitude\":\"5.4\",\"longitude\":10.1}",
                "{\"latitude\":95,\"longitude\":10.1}", "{\"latitude\":5.4,\"longitude\":1e1}", "{\"latitude\":5.1234567,\"longitude\":10.1}",
                "{\"latitude\":5.4,\"longitude\":10.1,\"at\":\"2026-12-15T00:00:00Z\"}", "{\"latitude\":5.4,\"longitude\":10.1}{}" }) {
            mvc(service).perform(own(put("/api/v1/voyages/" + id + "/position")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        mvc(service).perform(own(put("/api/v1/voyages/nope/position")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"latitude\":5.4,\"longitude\":10.1}")).andExpect(status().isBadRequest());
        mvc(service).perform(own(get("/api/v1/town-roads/dschang/BAFOUSSAM"))).andExpect(status().isBadRequest());
        mvc(service).perform(own(get("/api/v1/town-roads/DSCHANG/X'--"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    /** Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une escale »). */
    @Test void theDriverSaysWhenHeReachesAndLeavesAStopover() throws Exception {
        var service = mock(VoyageLiveService.class);
        var view = new VoyageLiveService.LiveView(id, 0, 2, List.of(new com.waka.mobility.voyage.PersistentVoyageService.Stop("Yaoundé",
                Instant.parse("2026-12-23T06:00:00Z")), new com.waka.mobility.voyage.PersistentVoyageService.Stop("Edéa", Instant.parse("2026-12-23T07:40:00Z")),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Douala", Instant.parse("2026-12-23T08:50:00Z"))),
                Instant.parse("2026-12-23T06:00:00Z"), null, 0, null, null, null, 0, Instant.parse("2026-12-23T07:30:00Z"),
                List.of(new VoyageLiveService.StopTiming(Instant.parse("2026-12-23T06:00:00Z"), Instant.parse("2026-12-23T06:00:00Z"), 0, null,
                                Instant.parse("2026-12-23T06:00:00Z"), Instant.parse("2026-12-23T06:00:00Z"), Instant.parse("2026-12-23T06:00:00Z")),
                        new VoyageLiveService.StopTiming(Instant.parse("2026-12-23T07:10:00Z"), Instant.parse("2026-12-23T07:40:00Z"), 30,
                                Instant.parse("2026-12-23T07:30:00Z"), null, Instant.parse("2026-12-23T07:30:00Z"), Instant.parse("2026-12-23T08:00:00Z")),
                        new VoyageLiveService.StopTiming(Instant.parse("2026-12-23T08:50:00Z"), Instant.parse("2026-12-23T08:50:00Z"), 0, null, null,
                                Instant.parse("2026-12-23T09:10:00Z"), Instant.parse("2026-12-23T09:10:00Z"))));
        when(service.stopArrived(any(), eq(client), eq(id), eq(1))).thenReturn(view).thenThrow(new VoyageException(VoyageException.Code.NOT_ON_ROAD));
        when(service.stopLeft(any(), eq(client), eq(id), eq(1))).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        when(service.stopLeft(any(), eq(client), eq(id), eq(2))).thenThrow(new VoyageException(VoyageException.Code.INVALID_REQUEST));
        MockMvc mvc = mvc(service);
        String stops = "/api/v1/voyages/" + id + "/stops/";
        mvc.perform(own(post(stops + "1/arrival"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.timings[1].arrivedAt").value("2026-12-23T07:30:00Z"))
                .andExpect(jsonPath("$.timings[1].expectedLeave").value("2026-12-23T08:00:00Z"))
                .andExpect(jsonPath("$.timings[2].expectedArrival").value("2026-12-23T09:10:00Z"));
        mvc.perform(own(post(stops + "1/arrival"))).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("NOT_ON_ROAD"));
        mvc.perform(own(post(stops + "1/departure"))).andExpect(status().isNotFound());
        mvc.perform(own(post(stops + "2/departure"))).andExpect(status().isBadRequest());
        for (var malformed : List.of(post(stops + "x/arrival"), post(stops + "-1/arrival"), post(stops + "123/arrival"),
                post(stops + "1/arrival?x=1"), post(stops + "1/arrival").contentType(MediaType.APPLICATION_JSON).content("{\"at\":\"now\"}"),
                post("/api/v1/voyages/nope/stops/1/departure"))) {
            mvc.perform(own(malformed)).andExpect(status().isBadRequest());
        }
        mvc.perform(post(stops + "1/arrival")).andExpect(status().isUnauthorized());
        verify(service, times(2)).stopArrived(any(), any(), any(), anyInt());
        verify(service, times(2)).stopLeft(any(), any(), any(), anyInt());
    }

    @Test void thePassengerReadsHisOwnDisputeDeadline() throws Exception {
        var service = mock(VoyageLiveService.class);
        when(service.disputeDeadline(any(), eq(client), eq(id))).thenReturn(new VoyageLiveService.DisputeDeadline(Instant.parse("2026-12-18T08:00:00Z")))
                .thenReturn(new VoyageLiveService.DisputeDeadline(null)).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        MockMvc mvc = mvc(service);
        String path = "/api/v1/voyage-reservations/" + id + "/dispute-deadline";
        mvc.perform(own(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"disputeUntil\":\"2026-12-18T08:00:00Z\"}"));
        mvc.perform(own(get(path))).andExpect(status().isOk()).andExpect(content().json("{\"disputeUntil\":null}"));
        mvc.perform(own(get(path))).andExpect(status().isNotFound());
        mvc.perform(own(get(path + "?x=1"))).andExpect(status().isBadRequest());
    }

    @Test void thePassengerReadsTheCarAndAStrangerNothing() throws Exception {
        var service = mock(VoyageLiveService.class);
        Instant at = Instant.parse("2026-12-15T08:00:00Z");
        when(service.follow(any(), eq(client), eq(id))).thenReturn(new VoyageLiveService.LiveView(id, 0, 1, List.of(), at, null, 0,
                new GeoPoint(new BigDecimal("5.45"), new BigDecimal("10.2")), at, null, 600, at, List.of()))
                .thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        MockMvc mvc = mvc(service);
        mvc.perform(own(get("/api/v1/voyage-reservations/" + id + "/live"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.position.latitude").value(5.45))
                .andExpect(jsonPath("$.pausedSeconds").value(600));
        mvc.perform(own(get("/api/v1/voyage-reservations/" + id + "/live"))).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        when(service.moved(any(), eq(client), eq(id), any())).thenThrow(new VoyageException(VoyageException.Code.NOT_ON_ROAD));
        mvc.perform(own(put("/api/v1/voyages/" + id + "/position")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"latitude\":5.4,\"longitude\":10.1}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("NOT_ON_ROAD"));
    }

    private MockHttpServletRequestBuilder own(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + "A".repeat(43)).header("X-Waka-Client-Instance", client);
    }
    private MockMvc mvc(VoyageLiveService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("voyageLive", service);
        return MockMvcBuilders.standaloneSetup(new VoyageLiveController(beans.getBeanProvider(VoyageLiveService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
