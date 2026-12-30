package com.waka.identity.api;

import com.waka.mobility.voyage.VoyageException;
import com.waka.mobility.voyage.VoyagePlaces;
import com.waka.mobility.voyage.VoyageSchedule;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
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

/** K78 (founder, 22 December 2026): the places of the voyages and their calculated times, at the HTTP boundary. */
class VoyageTimesControllerTest {
    private final String client = UUID.randomUUID().toString();
    private static final String TIMES = "{\"departureAt\":\"2026-12-23T07:00:00Z\",\"stops\":[{\"placeId\":\"yde\",\"waitMinutes\":0},"
            + "{\"placeId\":\"eda\",\"detail\":\"gare routière\",\"waitMinutes\":30},{\"placeId\":\"dla\",\"waitMinutes\":0}]}";

    @Test void everyRouteNeedsASessionAndAnAssembledService() throws Exception {
        var service = mock(VoyageSchedule.class);
        mvc(service).perform(post("/api/v1/voyage-places/search").contentType(MediaType.APPLICATION_JSON).content("{\"query\":\"ede\"}"))
                .andExpect(status().isUnauthorized());
        mvc(service).perform(post("/api/v1/voyage-times").contentType(MediaType.APPLICATION_JSON).content(TIMES))
                .andExpect(status().isUnauthorized());
        verifyNoInteractions(service);
        mvc(null).perform(own(post("/api/v1/voyage-places/search")).contentType(MediaType.APPLICATION_JSON).content("{\"query\":\"ede\"}"))
                .andExpect(status().isServiceUnavailable());
    }

    @Test void placesBadQueryNeverReachesTheService() throws Exception {
        var service = mock(VoyageSchedule.class);
        for (String body : new String[] { "{\"query\":\"e\"}", "{\"query\":\"" + "e".repeat(101) + "\"}", "{}", "{\"query\":3}",
                "{\"query\":\"ede\",\"near\":\"4,9\"}", "[]" }) {
            mvc(service).perform(own(post("/api/v1/voyage-places/search")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        mvc(service).perform(own(post("/api/v1/voyage-places/search?q=ede")).contentType(MediaType.APPLICATION_JSON).content("{\"query\":\"ede\"}"))
                .andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void placesAreListedWithTheirTown() throws Exception {
        var service = mock(VoyageSchedule.class);
        when(service.places(any(), eq(client), eq("nkol"))).thenReturn(List.of(
                new VoyagePlaces.Place("g2", "Nkolbisson", "Centre", "Yaoundé", 3.87, 11.45, false),
                new VoyagePlaces.Place("v1", "Nkolafamba", "Centre", null, 3.9, 11.6, true)));
        mvc(service).perform(own(post("/api/v1/voyage-places/search")).contentType(MediaType.APPLICATION_JSON).content("{\"query\":\"nkol\"}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"places\":[{\"id\":\"g2\",\"name\":\"Nkolbisson\",\"region\":\"Centre\",\"near\":\"Yaoundé\"},"
                        + "{\"id\":\"v1\",\"name\":\"Nkolafamba\",\"region\":\"Centre\"}]}", true));
        when(service.places(any(), eq(client), eq("edea"))).thenThrow(new VoyageException(VoyageException.Code.RATE_LIMITED));
        mvc(service).perform(own(post("/api/v1/voyage-places/search")).contentType(MediaType.APPLICATION_JSON).content("{\"query\":\"edea\"}"))
                .andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("RATE_LIMITED"));
    }

    @Test void timesMalformedNeverReachTheService() throws Exception {
        var service = mock(VoyageSchedule.class);
        String seven = "{\"departureAt\":\"2026-12-23T07:00:00Z\",\"stops\":["
                + "{\"placeId\":\"a1\",\"waitMinutes\":0},".repeat(6) + "{\"placeId\":\"a1\",\"waitMinutes\":0}]}";
        for (String body : new String[] {
                TIMES.replace("\"waitMinutes\":30", "\"waitMinutes\":20"),
                TIMES.replace("\"departureAt\"", "\"departure\""),
                TIMES.replace("}]}", "}],\"plannedAt\":\"2026-12-23T07:00:00Z\"}"),
                TIMES.replace("{\"placeId\":\"dla\",\"waitMinutes\":0}", "{\"placeId\":\"dla\",\"waitMinutes\":0,\"plannedAt\":\"2026-12-23T09:00:00Z\"}"),
                TIMES.replace("2026-12-23T07:00:00Z", "demain"),
                TIMES.replace("\"yde\"", "\"y de\""),
                TIMES.replace("}]}", "}],\"shortBreaks\":7}"),
                seven, "{}", "[]", TIMES + "{}" }) {
            mvc(service).perform(own(post("/api/v1/voyage-times")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        verifyNoInteractions(service);
    }

    @Test void timesAreCalculatedByTheServer() throws Exception {
        var service = mock(VoyageSchedule.class);
        var yde = new VoyagePlaces.Place("yde", "Yaoundé", "Centre", null, 3.869, 11.521, true);
        var eda = new VoyagePlaces.Place("eda", "Edéa", "Littoral", null, 3.799, 10.126, true);
        var dla = new VoyagePlaces.Place("dla", "Douala", "Littoral", null, 4.043, 9.706, true);
        when(service.preview(any(), eq(client), eq(Instant.parse("2026-12-23T07:00:00Z")),
                eq(List.of(new VoyageSchedule.StopInput("yde", null, 0), new VoyageSchedule.StopInput("eda", "gare routière", 30),
                        new VoyageSchedule.StopInput("dla", null, 0))), eq(1), eq(0)))
                .thenReturn(new VoyageSchedule.Planned(List.of(
                        new VoyageSchedule.PlannedStop(yde, "Yaoundé", Instant.parse("2026-12-23T07:00:00Z"), Instant.parse("2026-12-23T07:00:00Z"), 0),
                        new VoyageSchedule.PlannedStop(eda, "Edéa, gare routière", Instant.parse("2026-12-23T09:25:00Z"), Instant.parse("2026-12-23T09:55:00Z"), 30),
                        new VoyageSchedule.PlannedStop(dla, "Douala", Instant.parse("2026-12-23T11:20:00Z"), Instant.parse("2026-12-23T11:20:00Z"), 0))));
        mvc(service).perform(own(post("/api/v1/voyage-times")).contentType(MediaType.APPLICATION_JSON).content(TIMES.replace("}]}", "}],\"shortBreaks\":1}")))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"stops\":[{\"place\":\"Yaoundé\",\"arrivesAt\":\"2026-12-23T07:00:00Z\",\"leavesAt\":\"2026-12-23T07:00:00Z\",\"waitMinutes\":0},"
                        + "{\"place\":\"Edéa, gare routière\",\"arrivesAt\":\"2026-12-23T09:25:00Z\",\"leavesAt\":\"2026-12-23T09:55:00Z\",\"waitMinutes\":30},"
                        + "{\"place\":\"Douala\",\"arrivesAt\":\"2026-12-23T11:20:00Z\",\"leavesAt\":\"2026-12-23T11:20:00Z\",\"waitMinutes\":0}]}", true));
    }

    @Test void timesRefusalsKeepTheirReason() throws Exception {
        var service = mock(VoyageSchedule.class);
        when(service.preview(any(), eq(client), any(), any(), anyInt(), anyInt()))
                .thenThrow(new VoyageException(VoyageException.Code.ROUTE_UNAVAILABLE))
                .thenThrow(new VoyageException(VoyageException.Code.NO_ROAD))
                .thenThrow(new VoyageException(VoyageException.Code.UNKNOWN_PLACE));
        MockMvc mvc = mvc(service);
        mvc.perform(own(post("/api/v1/voyage-times")).contentType(MediaType.APPLICATION_JSON).content(TIMES))
                .andExpect(status().isServiceUnavailable()).andExpect(jsonPath("$.code").value("ROUTE_UNAVAILABLE"));
        mvc.perform(own(post("/api/v1/voyage-times")).contentType(MediaType.APPLICATION_JSON).content(TIMES))
                .andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("NO_ROAD"));
        mvc.perform(own(post("/api/v1/voyage-times")).contentType(MediaType.APPLICATION_JSON).content(TIMES))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("UNKNOWN_PLACE"));
    }

    private MockHttpServletRequestBuilder own(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + "A".repeat(43)).header("X-Waka-Client-Instance", client);
    }

    private MockMvc mvc(VoyageSchedule service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("voyageSchedule", service);
        return MockMvcBuilders.standaloneSetup(new VoyageTimesController(beans.getBeanProvider(VoyageSchedule.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
