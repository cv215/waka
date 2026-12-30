package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.SessionException;
import com.waka.mobility.incident.EmergencyAlerts;
import com.waka.mobility.incident.IncidentException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of the emergency alerts (K82); the rules themselves are covered by the opt-in MySQL test. */
class EmergencyAlertControllerTest {
    private final String client = UUID.randomUUID().toString().replace("-", ""), token = "A".repeat(43);
    private final UUID ride = UUID.randomUUID(), alert = UUID.randomUUID();
    private final Instant now = Instant.parse("2026-12-21T22:10:00Z");
    private final GeoPoint bastos = new GeoPoint(new BigDecimal("3.893412"), new BigDecimal("11.5"));

    @Test void noAssemblyFailsClosedAndNoSessionIs401() throws Exception {
        String body = "{\"reservationKind\":\"ride\",\"reservationId\":\"" + ride + "\"}";
        mvc(null).perform(alert(body)).andExpect(status().isServiceUnavailable());
        var service = mock(EmergencyAlerts.class);
        when(service.alert(any(), any(), any(), any(), any(), any(), any())).thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        mvc(service).perform(alert(body)).andExpect(status().isUnauthorized());
        var untouched = mock(EmergencyAlerts.class);
        mvc(untouched).perform(post("/api/v1/emergency-alerts").contentType(MediaType.APPLICATION_JSON).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", UUID.randomUUID().toString()).content(body)).andExpect(status().isUnauthorized());
        verifyNoInteractions(untouched);
    }

    @Test void theFirstTouchIsCreatedTheNextOnesAreFoundAndNothingIsKeptByABrowser() throws Exception {
        var service = mock(EmergencyAlerts.class);
        when(service.alert(any(), eq(client), any(), any(), eq(ride), any(), any())).thenReturn(receipt(1, false), receipt(2, false), receipt(1, true));
        MockMvc mvc = mvc(service);
        mvc.perform(alert("{\"reservationKind\":\"ride\",\"reservationId\":\"" + ride + "\",\"called\":\"117\",\"latitude\":3.893412,\"longitude\":11.5}"))
                .andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.alertId").value(alert.toString())).andExpect(jsonPath("$.presses").value(1))
                .andExpect(jsonPath("$.latitude").doesNotExist());
        verify(service).alert(any(), eq(client), any(), eq("ride"), eq(ride), eq("117"), eq(bastos));
        mvc.perform(alert("{\"reservationKind\":\"voyage\",\"reservationId\":\"" + ride + "\",\"called\":null,\"latitude\":null,\"longitude\":null}"))
                .andExpect(status().isOk());
        verify(service).alert(any(), eq(client), any(), eq("voyage"), eq(ride), isNull(), isNull());
        mvc.perform(alert("{\"reservationKind\":\"ride\",\"reservationId\":\"" + ride + "\"}")).andExpect(status().isOk());
    }

    @Test void anythingElseThanTheseFieldsIsRefusedBeforeTheServer() throws Exception {
        var service = mock(EmergencyAlerts.class);
        MockMvc mvc = mvc(service);
        String start = "{\"reservationKind\":\"ride\",\"reservationId\":\"" + ride + "\"";
        for (String extra : new String[] { ",\"called\":\"112\"", ",\"called\":117", ",\"called\":\"\"", ",\"latitude\":3.8", ",\"longitude\":11.5",
                ",\"latitude\":\"3.8\",\"longitude\":\"11.5\"", ",\"latitude\":91,\"longitude\":11.5", ",\"latitude\":3.8,\"longitude\":180.5",
                ",\"latitude\":3.8934125,\"longitude\":11.5", ",\"latitude\":3e1,\"longitude\":11.5", ",\"text\":\"Au secours\"", ",\"reservationKind\":\"ride\"" }) {
            mvc.perform(alert(start + extra + "}")).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "", "[]", "{}", "{\"reservationKind\":\"ride\"}", "{\"reservationKind\":\"taxi\",\"reservationId\":\"" + ride + "\"}",
                "{\"reservationKind\":null,\"reservationId\":\"" + ride + "\"}", "{\"reservationKind\":\"ride\",\"reservationId\":\"1\"}", start + "}{}" }) {
            mvc.perform(alert(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(alert(start + ",\"called\":\"" + "1".repeat(600) + "\"}")).andExpect(status().isContentTooLarge());
        mvc.perform(post("/api/v1/emergency-alerts").contentType(MediaType.APPLICATION_JSON).header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client).content(start + "}")).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void theRefusalsHaveTheirOwnCodes() throws Exception {
        var service = mock(EmergencyAlerts.class);
        when(service.alert(any(), eq(client), any(), any(), eq(ride), any(), any()))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_FOUND))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_REPORTABLE))
                .thenThrow(new IncidentException(IncidentException.Code.REPORT_WINDOW_CLOSED))
                .thenThrow(new IncidentException(IncidentException.Code.DECISION_FINAL))
                .thenThrow(new IncidentException(IncidentException.Code.IDEMPOTENCY_KEY_REUSED))
                .thenThrow(new IncidentException(IncidentException.Code.TOO_MANY_REPORTS, 540));
        MockMvc mvc = mvc(service);
        String body = "{\"reservationKind\":\"ride\",\"reservationId\":\"" + ride + "\",\"called\":\"118\"}";
        mvc.perform(alert(body)).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        mvc.perform(alert(body)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("NOT_REPORTABLE"));
        mvc.perform(alert(body)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("REPORT_WINDOW_CLOSED"));
        mvc.perform(alert(body)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("DECISION_FINAL"));
        mvc.perform(alert(body)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("IDEMPOTENCY_KEY_REUSED"));
        mvc.perform(alert(body)).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "540"));
    }

    @Test void thePositionThatComesLaterIsExactlyTwoDegrees() throws Exception {
        var service = mock(EmergencyAlerts.class);
        when(service.locate(any(), eq(client), eq(alert), any())).thenReturn(receipt(1, false)).thenThrow(new IncidentException(IncidentException.Code.NOT_FOUND));
        MockMvc mvc = mvc(service);
        for (String bad : new String[] { "{}", "{\"latitude\":3.8}", "{\"latitude\":3.8,\"longitude\":null}", "{\"latitude\":3.8,\"longitude\":11.5,\"called\":\"117\"}" }) {
            mvc.perform(position(alert.toString(), bad)).andExpect(status().isBadRequest());
        }
        mvc.perform(position("17", "{\"latitude\":3.8,\"longitude\":11.5}")).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
        mvc.perform(position(alert.toString(), "{\"latitude\":3.893412,\"longitude\":11.5}")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"));
        verify(service).locate(any(), eq(client), eq(alert), eq(bastos));
        mvc.perform(position(alert.toString(), "{\"latitude\":3.893412,\"longitude\":11.5}")).andExpect(status().isNotFound());
    }

    private EmergencyAlerts.Receipt receipt(int presses, boolean replay) { return new EmergencyAlerts.Receipt(alert, now, now, presses, false, replay); }
    private MockHttpServletRequestBuilder alert(String body) {
        return post("/api/v1/emergency-alerts").contentType(MediaType.APPLICATION_JSON).header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", UUID.randomUUID().toString()).content(body);
    }
    private MockHttpServletRequestBuilder position(String id, String body) {
        return put("/api/v1/emergency-alerts/" + id + "/position").contentType(MediaType.APPLICATION_JSON).header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client).content(body);
    }
    private MockMvc mvc(EmergencyAlerts service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("service", service);
        return MockMvcBuilders.standaloneSetup(new EmergencyAlertController(beans.getBeanProvider(EmergencyAlerts.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
