package com.waka.identity.api;

import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.mobility.voyage.VoyageMeetingService;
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
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of the arrival both confirm and of the meeting places (22 December 2026, K87); the rules are in the MySQL test. */
class VoyageArrivalControllerTest {
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43);
    private final UUID voyage = UUID.randomUUID(), seat = UUID.randomUUID();
    private static final Instant AT = Instant.parse("2026-12-24T05:00:00Z");
    private final PersistentVoyageService voyages = mock(PersistentVoyageService.class);
    private final VoyageMeetingService meetings = mock(VoyageMeetingService.class);

    @Test void everyAddressNeedsAPersonAndAnAssembly() throws Exception {
        MockMvc none = mvc(false), mvc = mvc(true);
        for (var request : all()) none.perform(own(request)).andExpect(status().isServiceUnavailable());
        for (var request : all()) mvc.perform(request).andExpect(status().isUnauthorized());
        verifyNoInteractions(voyages, meetings);
    }

    private List<MockHttpServletRequestBuilder> all() {
        return List.of(post("/api/v1/voyage-reservations/" + seat + "/arrival"), get("/api/v1/driver/voyage-money"),
                get("/api/v1/driver/voyages/" + voyage + "/meetings"), json(put("/api/v1/driver/voyages/" + voyage + "/meetings/0"), "{\"place\":\"Agence Mvan\"}"),
                json(post("/api/v1/driver/voyages/" + voyage + "/pickups/" + seat), "{\"answer\":\"refuse\"}"),
                get("/api/v1/voyage-reservations/" + seat + "/meeting"),
                json(post("/api/v1/voyage-reservations/" + seat + "/pickup"), "{\"place\":\"Mokolo\"}"),
                post("/api/v1/voyage-reservations/" + seat + "/pickup/withdrawal"));
    }

    @Test void malformedRequestsNeverReachTheServices() throws Exception {
        MockMvc mvc = mvc(true);
        String pickups = "/api/v1/driver/voyages/" + voyage + "/pickups/" + seat, place = "/api/v1/driver/voyages/" + voyage + "/meetings/";
        for (var request : List.of(
                json(post(pickups), "{\"answer\":\"accept\"}"), json(post(pickups), "{\"answer\":\"refuse\",\"pickupAt\":\"" + AT + "\"}"),
                json(post(pickups), "{\"answer\":\"accept\",\"pickupAt\":\"demain\"}"), json(post(pickups), "{\"answer\":\"oui\"}"),
                json(post(pickups), "{\"answer\":\"refuse\",\"amountXaf\":\"1\"}"),
                json(put(place + "6"), "{\"place\":\"Agence Mvan\"}"), json(put(place + "-1"), "{\"place\":\"Agence Mvan\"}"),
                json(put(place + "0"), "{}"), json(put(place + "0"), "{\"place\":\"Agence Mvan\",\"voyageId\":\"x\"}"),
                json(post("/api/v1/voyage-reservations/pas-un-id/pickup"), "{\"place\":\"Mokolo\"}"),
                post("/api/v1/voyage-reservations/pas-un-id/arrival"),
                json(post("/api/v1/voyage-reservations/" + seat + "/arrival"), "{\"driverXaf\":99999}"),
                get("/api/v1/driver/voyage-money?compte=autre"), get("/api/v1/voyages/" + voyage + "/passengers?arrivee=2"),
                get("/api/v1/me/voyage-reservations?arrivee=1&compte=autre"))) {
            mvc.perform(own(request)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(voyages, meetings);
    }

    @Test void somebodyElsesSeatOrVoyageIsNotFoundAndAContactIsRefused() throws Exception {
        MockMvc mvc = mvc(true);
        when(voyages.confirmArrival(any(), any(), any())).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        when(meetings.of(any(), any(), any())).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        when(meetings.meet(any(), any(), any(), anyInt(), any())).thenThrow(new VoyageException(VoyageException.Code.CONTACT_BLOCKED));
        when(meetings.answer(any(), any(), any(), any(), anyBoolean(), any())).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        mvc.perform(own(all().get(0))).andExpect(status().isNotFound());
        mvc.perform(own(all().get(5))).andExpect(status().isNotFound());
        mvc.perform(own(all().get(3))).andExpect(status().isUnprocessableEntity()).andExpect(jsonPath("$.code").value("CONTACT_BLOCKED"));
        mvc.perform(own(all().get(4))).andExpect(status().isNotFound());
    }

    @Test void theArrivalIsSaidOnlyToAnAppThatAsksForIt() throws Exception {
        MockMvc mvc = mvc(true);
        var arrival = new PersistentVoyageService.Arrival("asked", AT, AT.plusSeconds(14400), null, 1350);
        when(voyages.passengers(any(), eq(client), eq(voyage))).thenReturn(List.of(
                new PersistentVoyageService.PassengerView(seat, 0, 1, 1, "boarded", AT, 4500, arrival)));
        // K84 and K87 together: the four forms an app may ask, and nothing else.
        var mine = new PersistentVoyageService.ReservationView(seat, voyage, 0, 1, 1, 5000, 5000, "boarded", AT, AT, null, null, null, null, null, false,
                null, null, new PersistentVoyageService.Arrival("asked", AT, AT.plusSeconds(14400), true, null));
        var named = new PersistentVoyageService.ReservationView(seat, voyage, 0, 1, 1, 5000, 5000, "boarded", AT, AT, null, null, null, null, null, false,
                "Yaoundé", "Douala", mine.arrival());
        when(voyages.myReservations(any(), eq(client))).thenReturn(List.of(mine));
        when(voyages.myReservationsWithPlaces(any(), eq(client))).thenReturn(List.of(named));
        String seats = "/api/v1/me/voyage-reservations";
        for (String query : List.of("", "?villes=1", "?arrivee=1", "?villes=1&arrivee=1", "?arrivee=1&villes=1")) {
            boolean places = query.contains("villes"), said = query.contains("arrivee");
            mvc.perform(own(get(seats + query))).andExpect(status().isOk())
                    .andExpect(places ? jsonPath("$[0].fromPlace").value("Yaoundé") : jsonPath("$[0].fromPlace").doesNotExist())
                    .andExpect(said ? jsonPath("$[0].arrival.confirmable").value(true) : jsonPath("$[0].arrival").doesNotExist());
        }
        for (String query : List.of("?", "?villes=1&villes=1", "?villes=1&", "?arrivee=1&heures=1", "?arrivee=0")) {
            mvc.perform(own(get(java.net.URI.create(seats + query)))).andExpect(status().isBadRequest());
        }
        String path = "/api/v1/voyages/" + voyage + "/passengers";
        mvc.perform(own(get(path))).andExpect(status().isOk()).andExpect(jsonPath("$[0].arrival").doesNotExist()).andExpect(jsonPath("$[0].length()").value(7));
        mvc.perform(own(get(path + "?arrivee=1"))).andExpect(status().isOk()).andExpect(jsonPath("$[0].arrival.advanceXaf").value(1350))
                .andExpect(jsonPath("$[0].arrival.confirmable").doesNotExist());
        when(voyages.waiting(any(), eq(client))).thenReturn(new PersistentVoyageService.Waiting(3150, 1));
        mvc.perform(own(get("/api/v1/driver/voyage-money"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.totalXaf").value(3150)).andExpect(jsonPath("$.length()").value(2));
        when(meetings.answer(any(), eq(client), eq(voyage), eq(seat), eq(true), eq(AT))).thenReturn(new VoyageMeetingService.DriverView(List.of(), List.of()));
        mvc.perform(own(json(post("/api/v1/driver/voyages/" + voyage + "/pickups/" + seat), "{\"answer\":\"accept\",\"pickupAt\":\"" + AT + "\"}")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.meetings").isEmpty());
    }

    private static MockHttpServletRequestBuilder json(MockHttpServletRequestBuilder request, String body) {
        return request.contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder own(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private MockMvc mvc(boolean assembled) {
        var beans = new DefaultListableBeanFactory();
        if (assembled) {
            beans.registerSingleton("voyages", voyages);
            beans.registerSingleton("meetings", meetings);
        }
        return MockMvcBuilders.standaloneSetup(new VoyageController(beans.getBeanProvider(PersistentVoyageService.class)),
                        new VoyageMeetingController(beans.getBeanProvider(VoyageMeetingService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
