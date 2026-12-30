package com.waka.identity.api;

import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.List;
import java.util.Map;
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
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of R11 listings (K25); access, seats and idempotency are covered by the opt-in MySQL test. */
class VoyageControllerTest {
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43);
    private final UUID key = UUID.randomUUID();
    private static final String BODY = "{\"stops\":[{\"place\":\"Yaoundé\",\"plannedAt\":\"2026-11-15T06:00:00Z\"},"
            + "{\"place\":\"Douala\",\"plannedAt\":\"2026-11-15T10:00:00Z\"}],\"seats\":3,\"prices\":{\"0-1\":6000}}";

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(publish(BODY)).andExpect(status().isServiceUnavailable()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(own(get("/api/v1/voyages"))).andExpect(status().isServiceUnavailable());
        mvc.perform(own(get("/api/v1/driver/voyages"))).andExpect(status().isServiceUnavailable());
    }

    @Test void malformedListingsAreRefusedBeforeTheService() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        for (String body : new String[] {
                // Founder, 11 December 2026: a voyage offers up to 30 seats (the service checks the car's own number).
                BODY.replace("\"seats\":3", "\"seats\":31"),
                BODY.replace("\"seats\":3", "\"seats\":0"),
                BODY.replace("\"seats\":3", "\"seats\":030"),
                BODY.replace("\"0-1\":6000", "\"0-1\":100000"),
                BODY.replace("\"0-1\":6000", "\"0-1\":10001"),
                BODY.replace("\"0-1\":6000", "\"0-1\":\"6000\""),
                BODY.replace("\"0-1\":6000", "\"0-1\":6000.5"),
                BODY.replace("2026-11-15T06:00:00Z", "15/11/2026 06:00"),
                BODY.replace("\"seats\":3", "\"seats\":3,\"driverAccountId\":\"x\""),
                BODY.replace("\"seats\":3,", ""),
                "[]" }) {
            mvc.perform(publish(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(own(post("/api/v1/voyages")).contentType(MediaType.APPLICATION_JSON).content(BODY)).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/voyages")).andExpect(status().isUnauthorized());
        verifyNoInteractions(service);
    }

    @Test void publishedIs201ReplayIs200AndRefusalsAreDistinct() throws Exception {
        var service = mock(PersistentVoyageService.class);
        Instant now = Instant.parse("2026-10-29T10:00:00Z");
        UUID id = UUID.randomUUID();
        var stops = List.of(new PersistentVoyageService.Stop("Yaoundé", Instant.parse("2026-11-15T06:00:00Z")),
                new PersistentVoyageService.Stop("Douala", Instant.parse("2026-11-15T10:00:00Z")));
        when(service.publish(any(), eq(client), eq(key), eq(stops), eq(3), eq(Map.of("0-1", 6000)), eq(0), eq(0)))
                .thenReturn(new PersistentVoyageService.VoyageView(id, "taxi", 3, "published", stops, Map.of("0-1", 6000), Map.of("0-1", 3), now, false))
                .thenReturn(new PersistentVoyageService.VoyageView(id, "taxi", 3, "published", stops, Map.of("0-1", 6000), Map.of("0-1", 3), now, true))
                .thenThrow(new VoyageException(VoyageException.Code.DRIVER_NOT_ALLOWED))
                .thenThrow(new VoyageException(VoyageException.Code.TOO_MANY_SEATS));
        MockMvc mvc = mvc(service);
        mvc.perform(publish(BODY)).andExpect(status().isCreated()).andExpect(jsonPath("$.prices['0-1']").value(6000))
                .andExpect(jsonPath("$.driverAccountId").doesNotExist());
        mvc.perform(publish(BODY)).andExpect(status().isOk());
        mvc.perform(publish(BODY)).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ALLOWED"));
        mvc.perform(publish(BODY)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("TOO_MANY_SEATS"));
        when(service.cancel(any(), eq(client), eq(id), eq("CHANGE_OF_PLAN"))).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        mvc.perform(own(post("/api/v1/voyages/" + id + "/cancellations")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"reasonCode\":\"CHANGE_OF_PLAN\"}")).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
    }

    @Test void reservationBodyIsExactAndThePriceNeverComesFromTheClient() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        UUID voyage = UUID.randomUUID();
        for (String body : new String[] { "{\"fromIndex\":0,\"toIndex\":1}", "{\"fromIndex\":0,\"toIndex\":6,\"seats\":1}",
                "{\"fromIndex\":0,\"toIndex\":1,\"seats\":1,\"seatPriceXaf\":1}", "{\"fromIndex\":\"0\",\"toIndex\":1,\"seats\":1}" }) {
            mvc.perform(own(post("/api/v1/voyages/" + voyage + "/reservations")).header("Idempotency-Key", key.toString())
                    .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(service);
        when(service.reserve(any(), eq(client), eq(key), eq(voyage), eq(0), eq(2), eq(1)))
                .thenThrow(new VoyageException(VoyageException.Code.NOT_ENOUGH_SEATS))
                .thenThrow(new VoyageException(VoyageException.Code.OWN_VOYAGE));
        String ok = "{\"fromIndex\":0,\"toIndex\":2,\"seats\":1}";
        mvc.perform(own(post("/api/v1/voyages/" + voyage + "/reservations")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content(ok)).andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("NOT_ENOUGH_SEATS"));
        mvc.perform(own(post("/api/v1/voyages/" + voyage + "/reservations")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content(ok)).andExpect(status().isUnprocessableContent())
                .andExpect(jsonPath("$.code").value("OWN_VOYAGE"));
        mvc.perform(own(post("/api/v1/voyage-reservations/" + voyage + "/cancellations")).content("{}")).andExpect(status().isBadRequest());
    }

    /** K84: an app from before 22 December 2026 refuses a field more, so the towns come only when asked. */
    @Test void theTownsOfABookedSeatAreSentOnlyWhenAsked() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        Instant at = Instant.parse("2026-12-24T07:00:00Z");
        var plain = new PersistentVoyageService.ReservationView(UUID.randomUUID(), UUID.randomUUID(), 0, 1, 1, 6000, 6000, "confirmed", at, at, null, null, null, null, "482913", false);
        var named = new PersistentVoyageService.ReservationView(plain.reservationId(), plain.voyageId(), 0, 1, 1, 6000, 6000, "confirmed", at, at, null, null, null, null, "482913", false,
                "Yaoundé", "Douala", null);
        when(service.myReservations(any(), eq(client))).thenReturn(List.of(plain));
        when(service.myReservationsWithPlaces(any(), eq(client))).thenReturn(List.of(named));
        mvc.perform(own(get("/api/v1/me/voyage-reservations"))).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].fromPlace").doesNotExist()).andExpect(jsonPath("$[0].toPlace").doesNotExist());
        mvc.perform(own(get("/api/v1/me/voyage-reservations?villes=1"))).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].fromPlace").value("Yaoundé")).andExpect(jsonPath("$[0].toPlace").value("Douala"));
        for (String query : new String[] { "?villes=0", "?heures=1", "?villes=1&account=2" }) {
            mvc.perform(own(get("/api/v1/me/voyage-reservations" + query))).andExpect(status().isBadRequest());
        }
        mvc.perform(get("/api/v1/me/voyage-reservations?villes=1")).andExpect(status().isUnauthorized());
    }

    @Test void boardingTakesOnlySixDigitsAndRefusalsAreDistinct() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        UUID voyage = UUID.randomUUID();
        for (String body : new String[] { "{\"boardingCode\":\"12345\"}", "{\"boardingCode\":\"12345a\"}", "{\"boardingCode\":123456}",
                "{\"boardingCode\":\"123456\",\"reservationId\":\"x\"}" }) {
            mvc.perform(own(post("/api/v1/voyages/" + voyage + "/boardings")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest());
        }
        verifyNoInteractions(service);
        when(service.board(any(), eq(client), eq(voyage), eq("123456")))
                .thenThrow(new VoyageException(VoyageException.Code.WRONG_CODE))
                .thenThrow(new VoyageException(VoyageException.Code.NOT_PAID))
                .thenThrow(new VoyageException(VoyageException.Code.BOARDING_LOCKED));
        String body = "{\"boardingCode\":\"123456\"}";
        mvc.perform(own(post("/api/v1/voyages/" + voyage + "/boardings")).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("WRONG_CODE"));
        mvc.perform(own(post("/api/v1/voyages/" + voyage + "/boardings")).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("NOT_PAID"));
        mvc.perform(own(post("/api/v1/voyages/" + voyage + "/boardings")).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("BOARDING_LOCKED"));
        when(service.passengers(any(), eq(client), eq(voyage))).thenReturn(List.of(new PersistentVoyageService.PassengerView(
                UUID.randomUUID(), 0, 1, 2, "confirmed", Instant.parse("2026-11-15T06:00:00Z"), null)));
        mvc.perform(own(get("/api/v1/voyages/" + voyage + "/passengers"))).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].seats").value(2)).andExpect(jsonPath("$[0].clientAccountId").doesNotExist())
                .andExpect(jsonPath("$[0].boardingCode").doesNotExist());
    }

    // Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »): K78.
    private static final String PLANNED = "{\"departureAt\":\"2026-11-15T06:00:00Z\",\"stops\":[{\"placeId\":\"yde\",\"waitMinutes\":0},"
            + "{\"placeId\":\"eda\",\"detail\":\"gare routière\",\"waitMinutes\":30},{\"placeId\":\"dla\",\"waitMinutes\":0}],"
            + "\"seats\":3,\"prices\":{\"0-1\":3000,\"0-2\":6000,\"1-2\":3000},\"mealBreaks\":1}";
    private static final Map<String, Integer> PRICES = Map.of("0-1", 3000, "0-2", 6000, "1-2", 3000);

    private static PersistentVoyageService.VoyageView timed(UUID id) {
        var stops = List.of(new PersistentVoyageService.Stop("Yaoundé", Instant.parse("2026-11-15T06:00:00Z")),
                new PersistentVoyageService.Stop("Edéa, gare routière", Instant.parse("2026-11-15T07:55:00Z")),
                new PersistentVoyageService.Stop("Douala", Instant.parse("2026-11-15T09:20:00Z")));
        return new PersistentVoyageService.VoyageView(id, "taxi", 3, "published", stops, PRICES, Map.of("0-1", 3, "0-2", 3, "1-2", 3),
                Instant.parse("2026-10-29T10:00:00Z"), false, "Paul", "Toyota Hiace",
                List.of(new PersistentVoyageService.StopTimes(Instant.parse("2026-11-15T06:00:00Z"), 0),
                        new PersistentVoyageService.StopTimes(Instant.parse("2026-11-15T07:25:00Z"), 30),
                        new PersistentVoyageService.StopTimes(Instant.parse("2026-11-15T09:20:00Z"), 0)));
    }

    @Test void theNewFormatSendsPlacesAndWaitsButNeverATime() throws Exception {
        var service = mock(PersistentVoyageService.class);
        UUID id = UUID.randomUUID();
        var input = List.of(new com.waka.mobility.voyage.VoyageSchedule.StopInput("yde", null, 0),
                new com.waka.mobility.voyage.VoyageSchedule.StopInput("eda", "gare routière", 30),
                new com.waka.mobility.voyage.VoyageSchedule.StopInput("dla", null, 0));
        when(service.publishPlanned(any(), eq(client), eq(key), eq(Instant.parse("2026-11-15T06:00:00Z")), eq(input), eq(3), eq(PRICES), eq(0), eq(1)))
                .thenReturn(timed(id)).thenThrow(new VoyageException(VoyageException.Code.ROUTE_UNAVAILABLE));
        MockMvc mvc = mvc(service);
        mvc.perform(publish(PLANNED)).andExpect(status().isCreated()).andExpect(jsonPath("$.stops[1].place").value("Edéa, gare routière"))
                .andExpect(jsonPath("$.times[1].arrivesAt").value("2026-11-15T07:25:00Z")).andExpect(jsonPath("$.times[1].waitMinutes").value(30));
        mvc.perform(publish(PLANNED)).andExpect(status().isServiceUnavailable()).andExpect(jsonPath("$.code").value("ROUTE_UNAVAILABLE"));
        for (String body : new String[] {
                PLANNED.replace("{\"placeId\":\"dla\",\"waitMinutes\":0}", "{\"placeId\":\"dla\",\"waitMinutes\":0,\"plannedAt\":\"2026-11-15T09:00:00Z\"}"),
                PLANNED.replace("{\"placeId\":\"dla\",\"waitMinutes\":0}", "{\"place\":\"Douala\",\"plannedAt\":\"2026-11-15T09:00:00Z\"}"),
                BODY.replace("\"seats\":3", "\"departureAt\":\"2026-11-15T06:00:00Z\",\"seats\":3"),
                PLANNED.replace("\"waitMinutes\":30", "\"waitMinutes\":20"),
                PLANNED.replace("\"departureAt\":\"2026-11-15T06:00:00Z\",", ""),
                PLANNED.replace("2026-11-15T06:00:00Z", "demain") }) {
            mvc.perform(publish(body)).andExpect(status().isBadRequest());
        }
        verify(service, times(2)).publishPlanned(any(), any(), any(), any(), any(), anyInt(), any(), anyInt(), anyInt());
        verifyNoMoreInteractions(service);
    }

    @Test void anAppOfBeforeNeverReceivesTheTimes() throws Exception {
        var service = mock(PersistentVoyageService.class);
        UUID id = UUID.randomUUID();
        when(service.upcoming(any(), eq(client))).thenReturn(List.of(timed(id)));
        when(service.mine(any(), eq(client))).thenReturn(List.of(timed(id)));
        when(service.publish(any(), eq(client), eq(key), any(), eq(3), eq(Map.of("0-1", 6000)), eq(0), eq(0))).thenReturn(timed(id));
        MockMvc mvc = mvc(service);
        for (String path : List.of("/api/v1/voyages", "/api/v1/driver/voyages")) {
            mvc.perform(own(get(path))).andExpect(status().isOk()).andExpect(jsonPath("$[0].times").doesNotExist())
                    .andExpect(jsonPath("$[0].driverFirstName").value("Paul"));
            mvc.perform(own(get(path + "?heures=1"))).andExpect(status().isOk()).andExpect(jsonPath("$[0].times[1].waitMinutes").value(30));
            mvc.perform(own(get(path + "?heures=2"))).andExpect(status().isBadRequest());
            mvc.perform(own(get(path + "?heures=1&x=1"))).andExpect(status().isBadRequest());
        }
        mvc.perform(publish(BODY)).andExpect(status().isCreated()).andExpect(jsonPath("$.times").doesNotExist());
    }

    /** Final review, 22 December 2026: an app of before reads a cancellation strictly; the new one reads its list again. */
    @Test void aCancellationNeverCarriesTheTimes() throws Exception {
        var service = mock(PersistentVoyageService.class);
        UUID id = UUID.randomUUID();
        when(service.cancel(any(), eq(client), eq(id), eq("DRIVER_CANCELLED"))).thenReturn(timed(id));
        mvc(service).perform(own(post("/api/v1/voyages/" + id + "/cancellations")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"reasonCode\":\"DRIVER_CANCELLED\"}")).andExpect(status().isOk())
                .andExpect(jsonPath("$.times").doesNotExist()).andExpect(jsonPath("$.driverFirstName").value("Paul"));
    }

    // ---- Audit of 21 December 2026 (K80) ----

    /** The refusal says when to try again: the app shows the hour. */
    @Test void aSeatRefusedToSomebodyWhoDoesNotPaySaysWhenToTryAgain() throws Exception {
        var service = mock(PersistentVoyageService.class);
        UUID voyage = UUID.randomUUID();
        when(service.reserve(any(), eq(client), eq(key), eq(voyage), eq(0), eq(1), eq(1)))
                .thenThrow(new VoyageException(VoyageException.Code.UNPAID_WAITING, 120))
                .thenThrow(new VoyageException(VoyageException.Code.UNPAID_PAUSE, 80_000));
        MockMvc mvc = mvc(service);
        var body = "{\"fromIndex\":0,\"toIndex\":1,\"seats\":1}";
        for (String[] expected : new String[][] { { "UNPAID_WAITING", "120" }, { "UNPAID_PAUSE", "80000" } }) {
            mvc.perform(own(post("/api/v1/voyages/" + voyage + "/reservations")).header("Idempotency-Key", key.toString())
                    .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isTooManyRequests())
                    .andExpect(jsonPath("$.code").value(expected[0])).andExpect(header().string("Retry-After", expected[1]))
                    .andExpect(header().string("Cache-Control", "no-store"));
        }
    }

    @Test void anAbsenceWithoutProofIsRefusedWithItsOwnReason() throws Exception {
        var service = mock(PersistentVoyageService.class);
        UUID voyage = UUID.randomUUID(), seat = UUID.randomUUID();
        when(service.markNoShow(any(), eq(client), eq(voyage), eq(seat))).thenThrow(new VoyageException(VoyageException.Code.ABSENCE_NOT_PROVEN));
        mvc(service).perform(own(post("/api/v1/voyages/" + voyage + "/no-shows")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"reservationId\":\"" + seat + "\"}")).andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("ABSENCE_NOT_PROVEN"));
    }

    @Test void aSearchIsReadStrictlyAndAnswersWithItsNextPage() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        for (String body : new String[] { "", "[]", "{\"from\":1}", "{\"from\":null}", "{\"ville\":\"Douala\"}", "{\"from\":\"Edéa\",\"from\":\"Douala\"}",
                "{\"day\":\"23/12/2026\"}", "{\"day\":\"2026-02-30\"}", "{\"day\":\"2026-12-23T00:00:00Z\"}", "{} {}", "{\"from\":\"" + "x".repeat(1100) + "\"}" }) {
            int status = mvc.perform(search(body)).andReturn().getResponse().getStatus();
            org.junit.jupiter.api.Assertions.assertTrue(status == 400 || status == 413, body.substring(0, Math.min(40, body.length())) + " " + status);
        }
        mvc.perform(own(post("/api/v1/voyages/search?from=Douala")).contentType(MediaType.APPLICATION_JSON).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/voyages/search").contentType(MediaType.APPLICATION_JSON).content("{}")).andExpect(status().isUnauthorized());
        verifyNoInteractions(service);
        UUID id = UUID.randomUUID();
        when(service.search(any(), eq(client), eq("Yaoundé"), eq("Douala"), eq(java.time.LocalDate.parse("2026-12-23")), eq("suite")))
                .thenReturn(new PersistentVoyageService.SearchPage(List.of(new PersistentVoyageService.Found(0, 1, timed(id))), "encore"))
                .thenThrow(new VoyageException(VoyageException.Code.RATE_LIMITED, 30));
        String asked = "{\"from\":\"Yaoundé\",\"to\":\"Douala\",\"day\":\"2026-12-23\",\"cursor\":\"suite\"}";
        mvc.perform(search(asked)).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.next").value("encore")).andExpect(jsonPath("$.voyages[0].toIndex").value(1))
                .andExpect(jsonPath("$.voyages[0].voyage.voyageId").value(id.toString()))
                .andExpect(jsonPath("$.voyages[0].voyage.times[1].waitMinutes").value(30))
                .andExpect(jsonPath("$.voyages[0].voyage.plate").doesNotExist());
        mvc.perform(search(asked)).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "30"));
        when(service.search(any(), eq(client), eq(null), eq(null), eq(null), eq(null))).thenReturn(new PersistentVoyageService.SearchPage(List.of(), null));
        mvc.perform(search("{}")).andExpect(status().isOk()).andExpect(jsonPath("$.voyages").isEmpty());
    }

    @Test void theCarOfAPaidSeatIsReadByItsPassengerOnly() throws Exception {
        var service = mock(PersistentVoyageService.class);
        MockMvc mvc = mvc(service);
        UUID seat = UUID.randomUUID();
        String path = "/api/v1/voyage-reservations/" + seat + "/car";
        mvc.perform(get(path)).andExpect(status().isUnauthorized());
        mvc.perform(own(get(path + "?x=1"))).andExpect(status().isBadRequest());
        mvc.perform(own(get("/api/v1/voyage-reservations/42/car"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
        when(service.car(any(), eq(client), eq(seat))).thenReturn(new PersistentVoyageService.CarView(
                new com.waka.mobility.ride.PersistentRideService.DriverCard("Paul", "Toyota Hiace", "Blanc", "CE 3187 TX", 2, true),
                "Yaoundé, gare de Mvan", Instant.parse("2026-12-23T07:00:00Z"))).thenThrow(new VoyageException(VoyageException.Code.NOT_FOUND));
        mvc.perform(own(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.driver.plate").value("CE 3187 TX")).andExpect(jsonPath("$.meetingPlace").value("Yaoundé, gare de Mvan"));
        mvc.perform(own(get(path))).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
    }

    private MockHttpServletRequestBuilder search(String body) {
        return own(post("/api/v1/voyages/search")).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder publish(String body) {
        return own(post("/api/v1/voyages")).header("Idempotency-Key", key.toString()).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder own(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static MockMvc mvc(PersistentVoyageService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("voyages", service);
        return MockMvcBuilders.standaloneSetup(new VoyageController(beans.getBeanProvider(PersistentVoyageService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
