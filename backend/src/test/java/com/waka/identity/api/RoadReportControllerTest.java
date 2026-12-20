package com.waka.identity.api;

import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionException;
import com.waka.mobility.road.PersistentRoadReportService;
import com.waka.mobility.road.RoadReportException;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import javax.sql.DataSource;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.hasSize;
import static org.hamcrest.Matchers.not;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 10 December 2026: the road report routes read exactly their fields, need a session, keep their refusal codes
 * and never show who reported. Who may report and the counting rules are proven on MySQL.
 */
class RoadReportControllerTest {
    private static final String PATH = "/api/v1/driver/road-reports";
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID report = UUID.randomUUID();
    private final Instant expires = Instant.parse("2026-12-10T10:30:00Z");
    private PersistentRoadReportService service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(PersistentRoadReportService.class);
        mvc = mvc(service);
    }

    private static MockMvc mvc(PersistentRoadReportService service) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("roadReports", service);
        return MockMvcBuilders.standaloneSetup(new RoadReportController(beans.getBeanProvider(PersistentRoadReportService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private PersistentRoadReportService.ReportView view(int confirmations, boolean mine) {
        return new PersistentRoadReportService.ReportView(report, "check", 3.8481, 11.5021, confirmations >= 2, confirmations, expires, mine);
    }

    private ResultActions send(MockMvc on, String body) throws Exception {
        return on.perform(post(PATH).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }

    @Test void aReportIsExactlyItsThreeFieldsAndTheViewHasNoAccountOrVote() throws Exception {
        when(service.report(any(), eq(client), eq("check"), any()))
                .thenReturn(new PersistentRoadReportService.Reported(view(1, true), true))
                .thenReturn(new PersistentRoadReportService.Reported(view(2, true), false));
        String body = "{\"kind\":\"check\",\"latitude\":3.848123,\"longitude\":11.502111}";
        send(mvc, body).andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(8)))
                .andExpect(jsonPath("$.reportId").value(report.toString())).andExpect(jsonPath("$.kind").value("check"))
                .andExpect(jsonPath("$.latitude").value(3.8481)).andExpect(jsonPath("$.longitude").value(11.5021))
                .andExpect(jsonPath("$.confirmed").value(false)).andExpect(jsonPath("$.confirmations").value(1))
                .andExpect(jsonPath("$.expiresAt").value("2026-12-10T10:30:00Z")).andExpect(jsonPath("$.mine").value(true));
        send(mvc, body).andExpect(status().isOk()).andExpect(jsonPath("$.confirmed").value(true)).andExpect(jsonPath("$.confirmations").value(2));
        // The view itself cannot carry an account, a reporter or a vote: exactly these components.
        assertEquals(List.of("reportId", "kind", "latitude", "longitude", "confirmed", "confirmations", "expiresAt", "mine"),
                Arrays.stream(PersistentRoadReportService.ReportView.class.getRecordComponents()).map(c -> c.getName()).toList());
        verify(service, times(2)).report(any(), eq(client), eq("check"), argThat(p -> p.latitude().toPlainString().equals("3.848123")
                && p.longitude().toPlainString().equals("11.502111")));
    }

    @Test void anythingElseThanTheThreeFieldsIsRefusedBeforeTheService() throws Exception {
        for (String body : new String[] {
                "{}", "{\"kind\":\"check\",\"latitude\":3.84}",
                "{\"kind\":\"police\",\"latitude\":3.84,\"longitude\":11.5}",
                "{\"kind\":\"CHECK\",\"latitude\":3.84,\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":NaN,\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":\"3.84\",\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":3.84e0,\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":3.8412345,\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":3.84,\"longitude\":11.5,\"accountId\":\"x\"}",
                "{\"kind\":\"check\",\"kind\":\"camera\",\"latitude\":3.84,\"longitude\":11.5}",
                "{\"kind\":\"check\",\"latitude\":3.84,\"longitude\":11.5} x", "[1]" }) {
            send(mvc, body).andExpect(status().isBadRequest());
        }
        mvc.perform(post(PATH + "?x=1").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{\"kind\":\"check\",\"latitude\":3.84,\"longitude\":11.5}"))
                .andExpect(status().isBadRequest());
        send(mvc, "{\"kind\":\"check\",\"latitude\":3.84,\"longitude\":" + "1".repeat(300) + "}").andExpect(status().is(413));
        verifyNoInteractions(service);
    }

    @Test void withoutASessionItIs401AndTheServiceRefusalsKeepTheirCodes() throws Exception {
        String body = "{\"kind\":\"traffic\",\"latitude\":3.84,\"longitude\":11.5}";
        mvc.perform(post(PATH).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isUnauthorized());
        mvc.perform(post(PATH).header("Authorization", "Bearer court").header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isUnauthorized());
        mvc.perform(get(PATH + "?latitude=3.84&longitude=11.5").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(post(PATH + "/" + report + "/gone").header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isUnauthorized());
        verifyNoInteractions(service);

        when(service.report(any(), eq(client), eq("traffic"), any()))
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION))
                .thenThrow(new RoadReportException(RoadReportException.Code.DRIVER_NOT_ALLOWED))
                .thenThrow(new RoadReportException(RoadReportException.Code.TOO_MANY_REQUESTS, 1200))
                .thenThrow(new RoadReportException(RoadReportException.Code.INVALID_REQUEST))
                .thenThrow(new RoadReportException(RoadReportException.Code.TOO_FAR_FROM_REPORT));
        send(mvc, body).andExpect(status().isUnauthorized());
        send(mvc, body).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ALLOWED"));
        send(mvc, body).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_REQUESTS"))
                .andExpect(header().string("Retry-After", "1200"));
        send(mvc, body).andExpect(status().isBadRequest());
        send(mvc, body).andExpect(status().isUnprocessableEntity()).andExpect(jsonPath("$.code").value("TOO_FAR_FROM_REPORT"));
    }

    @Test void goneTakesAnEmptyObjectAndAnswers204Or404() throws Exception {
        String path = PATH + "/" + report + "/gone";
        mvc.perform(post(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON)
                .content("{}")).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        verify(service).gone(any(), eq(client), eq(report));
        for (String body : new String[] { "", "{\"reportId\":\"x\"}", "[]", "{} {}" }) {
            mvc.perform(post(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON)
                    .content(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(post(PATH + "/pas-un-id/gone").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{}")).andExpect(status().isBadRequest());
        UUID missing = UUID.randomUUID();
        doThrow(new RoadReportException(RoadReportException.Code.NOT_FOUND)).when(service).gone(any(), eq(client), eq(missing));
        mvc.perform(post(PATH + "/" + missing + "/gone").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{}")).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        doThrow(new RoadReportException(RoadReportException.Code.DRIVER_NOT_ALLOWED)).when(service).gone(any(), eq(client), eq(report));
        mvc.perform(post(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON)
                .content("{}")).andExpect(status().isForbidden());
        verify(service, times(2)).gone(any(), eq(client), eq(report));
    }

    @Test void aroundReadsExactlyTwoCoordinatesInTheAddress() throws Exception {
        when(service.around(any(), eq(client), any())).thenReturn(List.of(view(2, false)));
        for (String query : new String[] { "latitude=3.848&longitude=11.502", "longitude=11.502&latitude=3.848" }) {
            mvc.perform(get(PATH + "?" + query).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                    .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                    .andExpect(jsonPath("$", hasSize(1))).andExpect(jsonPath("$[0].*", hasSize(8)))
                    .andExpect(jsonPath("$[0].confirmed").value(true)).andExpect(jsonPath("$[0].mine").value(false))
                    .andExpect(content().string(not(containsString("account"))));
        }
        for (String query : new String[] { "", "?latitude=3.848", "?latitude=3.848&longitude=11.502&radius=50",
                "?latitude=3.848&latitude=3.9", "?latitude=NaN&longitude=11.502", "?latitude=3.848&longitude=1e1",
                "?latitude=%33.848&longitude=11.502", "?latitude=3.8481234&longitude=11.502", "?latitude=&longitude=11.502" }) {
            mvc.perform(get(PATH + query).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                    .andExpect(status().isBadRequest());
        }
        mvc.perform(get(PATH + "?latitude=3.848&longitude=11.502").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .content("{}")).andExpect(status().isBadRequest());
        verify(service, times(2)).around(any(), eq(client), any());
    }

    /**
     * The real service refuses an unknown kind and a point outside the served countries before opening any session. Since
     * 20 December 2026 France is served (founder: « active aussi la possibilité de rouler à toute la france »), so Madrid
     * stands for abroad.
     */
    @Test void outsideCameroonIsRefusedBeforeAnySession() throws Exception {
        var sessions = mock(PersistentSessionService.class);
        var jdbc = mock(JdbcTemplate.class);
        DataSource source = mock(DataSource.class);
        when(jdbc.getDataSource()).thenReturn(source);
        when(sessions.usesDataSource(source)).thenReturn(true);
        when(sessions.identityGateHash()).thenReturn("g".repeat(64));
        MockMvc real = mvc(new PersistentRoadReportService(sessions, jdbc, mock(PersistentDriverApplicationService.class), (driver, now, freshness) -> null));
        for (String body : new String[] {
                "{\"kind\":\"camera\",\"latitude\":40.4168,\"longitude\":-3.7038}",
                "{\"kind\":\"camera\",\"latitude\":0,\"longitude\":11.5}",
                "{\"kind\":\"camera\",\"latitude\":3.84,\"longitude\":-11.5}",
                "{\"kind\":\"camera\",\"latitude\":13.3,\"longitude\":14}" }) {
            send(real, body).andExpect(status().isBadRequest());
        }
        real.perform(get(PATH + "?latitude=6.5244&longitude=3.3792").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isBadRequest());
        verify(sessions, never()).withAuthenticatedSession(any(), any(), any());
    }
}
