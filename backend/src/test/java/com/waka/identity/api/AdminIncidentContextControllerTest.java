package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.IncidentContexts;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K82: both proofs, never cached, codes kept. Who may read what is proven on MySQL (IncidentContextMySqlVerificationTest). */
class AdminIncidentContextControllerTest {
    private static final String ALERTS = "/api/v1/admin/emergency-alerts";
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID incident = UUID.randomUUID(), marie = UUID.randomUUID();
    private final String path = "/api/v1/admin/incidents/" + incident + "/context";
    private final Instant at = Instant.parse("2026-12-21T09:30:00Z");
    private IncidentContexts service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(IncidentContexts.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("incidentContexts", service);
        mvc = MockMvcBuilders.standaloneSetup(new AdminIncidentContextController(beans.getBeanProvider(IncidentContexts.class))).setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theContextAndTheAlertsNeedBothProofsAndAreNeverCached() throws Exception {
        var context = new IncidentContexts.Context(incident, UUID.randomUUID(), "ride", "client", new IncidentContexts.Trip("boarded", true, 1, null, null, null, at, null),
                new IncidentContexts.Party(marie, "Marie Ngo", "active"), new IncidentContexts.Party(null, null, "restricted"), List.of(),
                new IncidentContexts.Alert(at, at, 1, "117", new BigDecimal("3.893412"), new BigDecimal("11.512345"), at, false));
        when(service.context(any(), eq(client), any(), eq(incident))).thenReturn(context);
        when(service.alerts(any(), eq(client), any())).thenReturn(List.of(new IncidentContexts.AlertLine(incident, at, at, 1)));
        mvc.perform(proofs(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.client.accountId").value(marie.toString())).andExpect(jsonPath("$.driver.state").value("restricted"))
                .andExpect(jsonPath("$.alert.latitude").value(3.893412)).andExpect(jsonPath("$.trip.underWay").value(true));
        mvc.perform(proofs(get(ALERTS))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].incidentId").value(incident.toString()));
        for (String route : List.of(path, ALERTS)) {
            mvc.perform(get(route).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
            mvc.perform(get(route).header("X-Waka-Admin-Session", adminToken).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        }
        verify(service, times(1)).context(any(), any(), any(), any());
        verify(service, times(1)).alerts(any(), any(), any());
        assertFalse(context.toString().contains("Marie") || context.alert().toString().contains("3.89"), "nothing personal in a log");
    }

    /** « Montrer le compte »: two numbers and nothing else, with both proofs. */
    @Test void theAnswersOfTheClientAreTwoNumbers() throws Exception {
        String route = "/api/v1/admin/incidents/" + incident + "/arrival-answers";
        when(service.arrivalAnswers(any(), eq(client), any(), eq(incident))).thenReturn(new IncidentContexts.ArrivalAnswers(incident, 30, 3, 2));
        mvc.perform(proofs(get(route))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"incidentId\":\"" + incident + "\",\"days\":30,\"denied\":3,\"dismissed\":2}", true));
        mvc.perform(get(route).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(proofs(get("/api/v1/admin/incidents/{id}/arrival-answers", "pas-un-signalement"))).andExpect(status().isBadRequest());
        mvc.perform(proofs(get(route + "?days=365"))).andExpect(status().isBadRequest());
        verify(service, times(1)).arrivalAnswers(any(), any(), any(), any());
        when(service.arrivalAnswers(any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.NOT_FOUND));
        mvc.perform(proofs(get(route))).andExpect(status().isNotFound());
    }

    @Test void aWrongAddressIsRefusedBeforeTheServiceAndARefusalRepeatsNothing() throws Exception {
        for (String id : List.of("pas-un-signalement", incident.toString().toUpperCase(), incident + "'")) {
            mvc.perform(proofs(get("/api/v1/admin/incidents/{id}/context", id))).andExpect(status().isBadRequest());
        }
        mvc.perform(proofs(get(path + "?full=1"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
        when(service.context(any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.NOT_FOUND));
        String body = mvc.perform(proofs(get(path))).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND")).andReturn().getResponse().getContentAsString();
        assertFalse(body.contains(incident.toString()));
        when(service.alerts(any(), any(), any())).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        mvc.perform(proofs(get(ALERTS))).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
    }

    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
}
