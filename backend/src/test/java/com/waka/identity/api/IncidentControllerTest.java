package com.waka.identity.api;

import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.PersistentIncidentService;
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
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of the incidents (K30) and of E1/E5 (K47); the rules themselves are covered by the opt-in MySQL tests. */
class IncidentControllerTest {
    private final String client = UUID.randomUUID().toString().replace("-", ""), token = "A".repeat(43), adminToken = "B".repeat(43);
    private final UUID reservation = UUID.randomUUID(), incident = UUID.randomUUID(), refund = UUID.randomUUID();
    private final Instant now = Instant.parse("2026-12-05T10:00:00Z");

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"category\":\"delay\",\"description\":\"Le chauffeur est arrivé avec 40 minutes de retard.\"}"))
                .andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get("/api/v1/admin/refunds?state=pending"))).andExpect(status().isServiceUnavailable());
        mvc.perform(approve(UUID.randomUUID(), "{\"expectedVersion\":1}")).andExpect(status().isServiceUnavailable());
    }

    @Test void theKindDefaultsToAVoyageSeatAndTheAcknowledgementIsAJsonBoolean() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.report(any(), eq(client), any(), any(), eq(reservation), any(), any(), any(), any())).thenReturn(party(false, false));
        MockMvc mvc = mvc(service);
        String text = "Le chauffeur a demandé 2 000 F de plus que le prix affiché.";
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"category\":\"lost_item\",\"description\":\"" + text + "\"}"))
                .andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"));
        verify(service).report(any(), eq(client), any(), eq("voyage"), eq(reservation), eq("lost_item"), eq(text), isNull(), isNull());
        // K116: what was left in the car, in one word of the list, with that report only.
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"reservationKind\":\"ride\",\"category\":\"lost_item\",\"object\":\"phone\",\"description\":\"" + text + "\"}"))
                .andExpect(status().isCreated());
        verify(service).report(any(), eq(client), any(), eq("ride"), eq(reservation), eq("lost_item"), eq(text), isNull(), eq("phone"));
        for (String wrong : new String[] { "\"category\":\"behaviour\",\"object\":\"phone\"", "\"category\":\"lost_item\",\"object\":\"Mon téléphone\"",
                "\"category\":\"lost_item\",\"object\":1" }) {
            mvc.perform(report("{\"reservationId\":\"" + reservation + "\"," + wrong + ",\"description\":\"" + text + "\"}")).andExpect(status().isBadRequest());
        }
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"reservationKind\":\"ride\",\"category\":\"payment\",\"description\":\""
                + text + "\",\"acknowledged\":true}")).andExpect(status().isCreated());
        verify(service).report(any(), eq(client), any(), eq("ride"), eq(reservation), eq("payment"), eq(text), eq(Boolean.TRUE), isNull());
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"reservationKind\":null,\"category\":\"payment\",\"description\":\""
                + text + "\",\"acknowledged\":false}")).andExpect(status().isCreated());
        verify(service).report(any(), eq(client), any(), eq("voyage"), eq(reservation), eq("payment"), eq(text), eq(Boolean.FALSE), isNull());
        for (String extra : new String[] { "\"reservationKind\":\"taxi\"", "\"reservationKind\":1", "\"acknowledged\":\"true\"",
                "\"acknowledged\":1", "\"acknowledged\":[true]", "\"paidXaf\":315", "\"reservationKind\":\"ride\",\"reservationKind\":\"ride\"" }) {
            mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"category\":\"payment\",\"description\":\"" + text + "\"," + extra + "}"))
                    .andExpect(status().isBadRequest());
        }
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"category\":\"lateness\",\"description\":\"" + text + "\"}"))
                .andExpect(status().isBadRequest());
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"category\":\"delay\"}")).andExpect(status().isBadRequest());
        verifyNoMoreInteractions(service);
    }

    @Test void aReportThatFindsTheOpenIncidentSaysSoAndAPartyNeverSeesTheAmounts() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.report(any(), eq(client), any(), any(), eq(reservation), any(), any(), any(), any())).thenReturn(party(true, true));
        when(service.mine(any(), eq(client))).thenReturn(List.of(party(false, false)));
        MockMvc mvc = mvc(service);
        mvc.perform(report("{\"reservationId\":\"" + reservation + "\",\"reservationKind\":\"ride\",\"category\":\"behaviour\",\"description\":\"Conduite brusque.\"}"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.existing").value(true)).andExpect(jsonPath("$.reservationKind").value("ride"))
                .andExpect(jsonPath("$.paidXaf").doesNotExist()).andExpect(jsonPath("$.alreadyRefundedXaf").doesNotExist());
        mvc.perform(withClient(get("/api/v1/me/incidents"))).andExpect(status().isOk()).andExpect(jsonPath("$[0].existing").value(false))
                .andExpect(jsonPath("$[0].paidXaf").doesNotExist())
                // Founder, 6 December 2026: written for every incident, null for any kind other than a payment dispute.
                .andExpect(jsonPath("$[0]", org.hamcrest.Matchers.hasKey("decisionDueAt")))
                .andExpect(jsonPath("$[0].decisionDueAt").value(org.hamcrest.Matchers.nullValue()));
    }

    @Test void reportingRefusalsAre422AndTheLimitsSayWhenToTryAgain() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.report(any(), eq(client), any(), any(), eq(reservation), any(), any(), any(), any()))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_REPORTABLE))
                .thenThrow(new IncidentException(IncidentException.Code.REPORT_WINDOW_CLOSED))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_DISPUTABLE))
                .thenThrow(new IncidentException(IncidentException.Code.DISPUTE_WINDOW_CLOSED))
                .thenThrow(new IncidentException(IncidentException.Code.TEXT_TOO_SHORT))
                .thenThrow(new IncidentException(IncidentException.Code.ACKNOWLEDGEMENT_REQUIRED))
                .thenThrow(new IncidentException(IncidentException.Code.TOO_MANY_REPORTS, 86_340))
                .thenThrow(new IncidentException(IncidentException.Code.TOO_MANY_DISPUTES, 2_591_900))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_FOUND))
                .thenThrow(new IncidentException(IncidentException.Code.PAYMENT_DECISION_FINAL));
        MockMvc mvc = mvc(service);
        String body = "{\"reservationId\":\"" + reservation + "\",\"reservationKind\":\"ride\",\"category\":\"payment\",\"description\":\"Trop payé.\",\"acknowledged\":true}";
        for (String code : new String[] { "NOT_REPORTABLE", "REPORT_WINDOW_CLOSED", "NOT_DISPUTABLE", "DISPUTE_WINDOW_CLOSED", "TEXT_TOO_SHORT",
                "ACKNOWLEDGEMENT_REQUIRED" }) {
            mvc.perform(report(body)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value(code))
                    .andExpect(header().doesNotExist("Retry-After"));
        }
        mvc.perform(report(body)).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_REPORTS"))
                .andExpect(header().string("Retry-After", "86340"));
        mvc.perform(report(body)).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_DISPUTES"))
                .andExpect(header().string("Retry-After", "2591900"));
        mvc.perform(report(body)).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        // Founder, 6 December 2026 (« Plus d'argent, le reste oui »): the payment of this reservation has a final decision.
        mvc.perform(report(body)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("PAYMENT_DECISION_FINAL"))
                .andExpect(header().doesNotExist("Retry-After"));
    }

    /** Second review L-5 (6 December 2026): past twenty messages of the caller in an incident, 422 MESSAGE_LIMIT_REACHED. */
    @Test void aPartyPastItsMessagesIs422WithItsOwnCode() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.message(any(), eq(client), any(), eq(incident), eq("reply"), any()))
                .thenReturn(party(false, false))
                .thenThrow(new IncidentException(IncidentException.Code.MESSAGE_LIMIT_REACHED));
        MockMvc mvc = mvc(service);
        mvc.perform(message("{\"kind\":\"reply\",\"text\":\"Le sac est noir.\"}")).andExpect(status().isCreated());
        mvc.perform(message("{\"kind\":\"reply\",\"text\":\"Encore une précision.\"}")).andExpect(status().isUnprocessableContent())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.status").value(422)).andExpect(jsonPath("$.code").value("MESSAGE_LIMIT_REACHED"))
                .andExpect(header().doesNotExist("Retry-After"));
    }

    /**
     * Review 8, M-1 (founder, 6 December 2026): {@code final} is true or false only, absent or null means false; the view
     * of a closed incident says so, the others never write the field; once closed, a decision, a reply and a contest are
     * 409 DECISION_FINAL.
     */
    @Test void aFinalDecisionIsABooleanItsViewSaysSoAndAClosedIncidentIs409() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.decide(any(), eq(client), any(), any(), eq(incident), anyLong(), any(), any(), any(), any(), any(), eq(true)))
                .thenReturn(assistance(true)).thenThrow(new IncidentException(IncidentException.Code.DECISION_FINAL));
        when(service.decide(any(), eq(client), any(), any(), eq(incident), anyLong(), any(), any(), any(), any(), any(), eq(false)))
                .thenReturn(assistance());
        when(service.message(any(), eq(client), any(), eq(incident), any(), any()))
                .thenThrow(new IncidentException(IncidentException.Code.DECISION_FINAL));
        MockMvc mvc = mvc(service);
        String decision = "{\"expectedVersion\":2,\"decision\":\"no_action\",\"reasonCode\":\"NOTHING_FOUND\"";
        mvc.perform(decide(decision + ",\"final\":true}")).andExpect(status().isCreated()).andExpect(jsonPath("$.decisionFinal").value(true));
        for (String absent : new String[] { "}", ",\"final\":false}", ",\"final\":null}" }) {
            mvc.perform(decide(decision + absent)).andExpect(status().isCreated()).andExpect(jsonPath("$.decisionFinal").doesNotExist());
        }
        verify(service, times(3)).decide(any(), eq(client), any(), any(), eq(incident), eq(2L), eq("no_action"), eq("NOTHING_FOUND"), isNull(),
                isNull(), isNull(), eq(false));
        for (String wrong : new String[] { "\"true\"", "1", "0", "\"yes\"", "{}", "[]" }) {
            mvc.perform(decide(decision + ",\"final\":" + wrong + "}")).andExpect(status().isBadRequest());
        }
        mvc.perform(decide(decision + ",\"final\":true,\"final\":true}")).andExpect(status().isBadRequest());
        mvc.perform(decide(decision + ",\"final\":true}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("DECISION_FINAL"));
        verify(service, times(2)).decide(any(), eq(client), any(), any(), eq(incident), eq(2L), eq("no_action"), eq("NOTHING_FOUND"), isNull(),
                isNull(), isNull(), eq(true));
        // A party's message never carries the field, and is refused the same way once the incident is closed.
        mvc.perform(message("{\"kind\":\"contest\",\"text\":\"Je ne suis pas d’accord.\"}")).andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("DECISION_FINAL"));
        mvc.perform(message("{\"kind\":\"reply\",\"text\":\"Une précision.\",\"final\":true}")).andExpect(status().isBadRequest());
    }

    @Test void aRefundDecisionCarriesAPositiveWholeAmountAndTheCapIs422() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.decide(any(), eq(client), any(), any(), eq(incident), anyLong(), any(), any(), any(), any(), any(), anyBoolean()))
                .thenReturn(assistance()).thenThrow(new IncidentException(IncidentException.Code.REFUND_TOO_HIGH))
                .thenThrow(new IncidentException(IncidentException.Code.RESERVATION_NOT_ENDED));
        MockMvc mvc = mvc(service);
        mvc.perform(decide("{\"expectedVersion\":2,\"decision\":\"refund_review\",\"reasonCode\":\"OVERCHARGED\",\"refundXaf\":999999999,\"fault\":\"driver\"}"))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.paidXaf").value(3938)).andExpect(jsonPath("$.alreadyRefundedXaf").value(0))
                .andExpect(jsonPath("$.existing").doesNotExist())
                // A payment dispute is decided within 24 hours of its creation: an ISO instant in UTC.
                .andExpect(jsonPath("$.decisionDueAt").value("2026-12-06T10:00:00Z"));
        verify(service).decide(any(), eq(client), any(), any(), eq(incident), eq(2L), eq("refund_review"), eq("OVERCHARGED"), isNull(),
                eq(999_999_999L), eq("driver"), eq(false));
        for (String amount : new String[] { "\"3000\"", "3000.0", "3e3", "0", "-1", "1000000000", "true", "03000" }) {
            mvc.perform(decide("{\"expectedVersion\":2,\"decision\":\"refund_review\",\"reasonCode\":\"OVERCHARGED\",\"refundXaf\":" + amount
                    + ",\"fault\":\"driver\"}")).andExpect(status().isBadRequest());
        }
        mvc.perform(decide("{\"expectedVersion\":2,\"decision\":\"refund_review\",\"reasonCode\":\"OVERCHARGED\",\"refundXaf\":3939,\"fault\":\"none\"}"))
                .andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("REFUND_TOO_HIGH"));
        mvc.perform(decide("{\"expectedVersion\":2,\"decision\":\"refund_review\",\"reasonCode\":\"OVERCHARGED\",\"refundXaf\":300,\"fault\":\"none\"}"))
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("RESERVATION_NOT_ENDED"));
    }

    /** Second review of E1/E5 (6 December 2026): the new refusals, as the apps map them. */
    @Test void aRefundOnAProblemReportIs422AnInactiveAccountIs409AndTheServersReasonIsAnInvalidRequest() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.decide(any(), eq(client), any(), any(), eq(incident), anyLong(), any(), any(), any(), any(), any(), anyBoolean()))
                .thenThrow(new IncidentException(IncidentException.Code.REFUND_NOT_ALLOWED))
                .thenThrow(new IncidentException(IncidentException.Code.ACCOUNT_NOT_ACTIVE))
                .thenThrow(new IncidentException(IncidentException.Code.DRIVER_NOT_ACTIVE))
                .thenThrow(new IncidentException(IncidentException.Code.REASON_RESERVED));
        UUID key = UUID.randomUUID();
        when(service.approve(any(), eq(client), any(), eq(key), eq(refund), eq(1L)))
                .thenThrow(new IncidentException(IncidentException.Code.ACCOUNT_NOT_ACTIVE))
                .thenThrow(new IncidentException(IncidentException.Code.DRIVER_NOT_ACTIVE));
        when(service.reject(any(), eq(client), any(), eq(key), eq(refund), eq(1L), eq("SUPERSEDED"), isNull()))
                .thenThrow(new IncidentException(IncidentException.Code.REASON_RESERVED));
        MockMvc mvc = mvc(service);
        String refundBody = "{\"expectedVersion\":2,\"decision\":\"refund_review\",\"reasonCode\":\"OVERCHARGED\",\"refundXaf\":300,\"fault\":\"driver\"}";
        mvc.perform(decide(refundBody)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("REFUND_NOT_ALLOWED"));
        mvc.perform(decide(refundBody)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ACCOUNT_NOT_ACTIVE"));
        mvc.perform(decide(refundBody)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ACTIVE"));
        mvc.perform(decide("{\"expectedVersion\":2,\"decision\":\"no_action\",\"reasonCode\":\"SUPERSEDED\"}"))
                .andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("INVALID_REQUEST"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ACCOUNT_NOT_ACTIVE"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ACTIVE"));
        mvc.perform(reject(key, "{\"expectedVersion\":1,\"reasonCode\":\"SUPERSEDED\"}"))
                .andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("INVALID_REQUEST"));
    }

    @Test void financeListsOneStateExactly() throws Exception {
        var service = mock(PersistentIncidentService.class);
        when(service.refunds(any(), eq(client), any(), eq("pending"))).thenReturn(List.of(new PersistentIncidentService.RefundItem(refund,
                incident, "ride", reservation, 3000, "driver", "pending", now, "OVERCHARGED", 3938, 0, 3425, 1, null, now.plus(java.time.Duration.ofHours(24)))));
        when(service.refunds(any(), eq(client), any(), eq("rejected"))).thenReturn(List.of(new PersistentIncidentService.RefundItem(refund,
                incident, "ride", reservation, 3000, "driver", "rejected", now, "OVERCHARGED", 3938, 0, 3425, 2, "SUPERSEDED", now.plus(java.time.Duration.ofHours(24)))));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get("/api/v1/admin/refunds?state=pending"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].refundId").value(refund.toString())).andExpect(jsonPath("$[0].amountXaf").value(3000))
                .andExpect(jsonPath("$[0].driverShareXaf").value(3425)).andExpect(jsonPath("$[0].clientAccountId").doesNotExist())
                // 6 December 2026: always given, null except on a rejected request.
                .andExpect(jsonPath("$[0].settledReasonCode").value(org.hamcrest.Matchers.nullValue()))
                .andExpect(jsonPath("$[0].decisionDueAt").value("2026-12-06T10:00:00Z"));
        mvc.perform(admin(get("/api/v1/admin/refunds?state=rejected"))).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].settledReasonCode").value("SUPERSEDED"));
        for (String query : new String[] { "", "?state=open", "?state=pending&state=approved", "?state=pending&limit=5", "?STATE=pending",
                "?state=Pending" }) {
            mvc.perform(admin(get("/api/v1/admin/refunds" + query))).andExpect(status().isBadRequest());
        }
        mvc.perform(admin(get("/api/v1/admin/refunds?state=pending")).content("x")).andExpect(status().isBadRequest());
        mvc.perform(withClient(get("/api/v1/admin/refunds?state=pending"))).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/refunds?state=pending").header("X-Waka-Admin-Session", adminToken).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnauthorized());
        verify(service).refunds(any(), eq(client), any(), eq("pending"));
        verify(service).refunds(any(), eq(client), any(), eq("rejected"));
        verifyNoMoreInteractions(service);
    }

    @Test void aCreditIs201ThenTheSameKeyIs200AndAFinalRequestIsAConflict() throws Exception {
        var service = mock(PersistentIncidentService.class);
        UUID key = UUID.randomUUID();
        when(service.approve(any(), eq(client), any(), eq(key), eq(refund), eq(1L)))
                .thenReturn(new PersistentIncidentService.RefundOutcome(refund, "approved", 300, 274, 26, 2, false))
                .thenReturn(new PersistentIncidentService.RefundOutcome(refund, "approved", 300, 274, 26, 2, true))
                .thenThrow(new IncidentException(IncidentException.Code.ALREADY_DECIDED))
                .thenThrow(new IncidentException(IncidentException.Code.VERSION_CONFLICT))
                .thenThrow(new IncidentException(IncidentException.Code.CONFLICT_OF_INTEREST))
                .thenThrow(new IncidentException(IncidentException.Code.REFUND_TOO_HIGH))
                .thenThrow(new IncidentException(IncidentException.Code.NOT_AUTHORIZED));
        when(service.reject(any(), eq(client), any(), eq(key), eq(refund), eq(1L), eq("NO_EVIDENCE"), eq("Le trajet a bien eu lieu.")))
                .thenReturn(new PersistentIncidentService.RefundOutcome(refund, "rejected", 300, 0, 0, 2, false));
        MockMvc mvc = mvc(service);
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isCreated()).andExpect(jsonPath("$.state").value("approved"))
                .andExpect(jsonPath("$.driverTakenXaf").value(274)).andExpect(jsonPath("$.revenueTakenXaf").value(26))
                .andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isOk()).andExpect(jsonPath("$.idempotentReplay").value(true));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ALREADY_DECIDED"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("VERSION_CONFLICT"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("CONFLICT_OF_INTEREST"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("REFUND_TOO_HIGH"));
        mvc.perform(approve(key, "{\"expectedVersion\":1}")).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
        mvc.perform(reject(key, "{\"expectedVersion\":1,\"reasonCode\":\"NO_EVIDENCE\",\"text\":\"Le trajet a bien eu lieu.\"}"))
                .andExpect(status().isCreated()).andExpect(jsonPath("$.state").value("rejected"));
        for (String body : new String[] { "{}", "{\"expectedVersion\":\"1\"}", "{\"expectedVersion\":0}", "{\"expectedVersion\":1,\"amountXaf\":300}",
                "{\"expectedVersion\":1,\"fault\":\"none\"}", "{\"expectedVersion\":null}" }) {
            mvc.perform(approve(key, body)).andExpect(status().isBadRequest());
        }
        mvc.perform(reject(key, "{\"expectedVersion\":1}")).andExpect(status().isBadRequest());
        mvc.perform(reject(key, "{\"expectedVersion\":1,\"reasonCode\":\"NO_EVIDENCE\",\"refundXaf\":1}")).andExpect(status().isBadRequest());
        mvc.perform(admin(post("/api/v1/admin/refunds/" + refund + "/approvals?force=true")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content("{\"expectedVersion\":1}")).andExpect(status().isBadRequest());
        mvc.perform(admin(post("/api/v1/admin/refunds/" + refund + "/approvals")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"expectedVersion\":1}")).andExpect(status().isBadRequest());
        mvc.perform(withClient(post("/api/v1/admin/refunds/" + refund + "/approvals")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content("{\"expectedVersion\":1}")).andExpect(status().isUnauthorized());
        verify(service, times(7)).approve(any(), eq(client), any(), eq(key), eq(refund), eq(1L));
        verify(service).reject(any(), eq(client), any(), eq(key), eq(refund), eq(1L), eq("NO_EVIDENCE"), eq("Le trajet a bien eu lieu."));
        verifyNoMoreInteractions(service);
    }

    private PersistentIncidentService.IncidentView party(boolean replay, boolean existing) {
        return new PersistentIncidentService.IncidentView(incident, reservation, "behaviour", "open", 1, "client", now, List.of(), replay, "ride",
                null, existing, null, null, null, null);
    }
    private PersistentIncidentService.IncidentView assistance() { return assistance(null); }
    private PersistentIncidentService.IncidentView assistance(Boolean decisionFinal) {
        return new PersistentIncidentService.IncidentView(incident, reservation, "payment", "decided", 3, "assistance", now, List.of(), false, "ride",
                now.plus(java.time.Duration.ofHours(24)), null, 3938L, 0L, decisionFinal, null);
    }
    private MockHttpServletRequestBuilder report(String body) {
        return withClient(post("/api/v1/incidents")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder message(String body) {
        return withClient(post("/api/v1/incidents/" + incident + "/messages")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder decide(String body) {
        return admin(post("/api/v1/admin/incidents/" + incident + "/decisions")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder approve(UUID key, String body) {
        return admin(post("/api/v1/admin/refunds/" + refund + "/approvals")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder reject(UUID key, String body) {
        return admin(post("/api/v1/admin/refunds/" + refund + "/rejections")).header("Idempotency-Key", key.toString())
                .contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder builder) {
        return withClient(builder).header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder withClient(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static MockMvc mvc(PersistentIncidentService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("incidents", service);
        return MockMvcBuilders.standaloneSetup(new IncidentController(beans.getBeanProvider(PersistentIncidentService.class)))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
