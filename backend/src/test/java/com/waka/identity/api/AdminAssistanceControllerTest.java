package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.privacy.PrivacyAdminService;
import com.waka.mobility.voyage.PersistentVoyageService.UnsettledSeat;
import com.waka.mobility.voyage.VoyageAssistanceService;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** Founder, 15 December 2026 (« L'assistance décide »): both proofs, and nothing but an outcome and a reason. Who may decide is proven on MySQL. */
class AdminAssistanceControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID seat = UUID.randomUUID();
    private final UnsettledSeat waiting = new UnsettledSeat(seat, UUID.randomUUID(), "Douala", "Yaoundé", Instant.EPOCH, 1, 6000, null, true, null);
    private VoyageAssistanceService voyages;
    private PrivacyAdminService privacy;
    private MockMvc mvc;

    @BeforeEach void setup() {
        voyages = mock(VoyageAssistanceService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("voyages", voyages);
        privacy = mock(PrivacyAdminService.class);
        beans.registerSingleton("privacy", privacy);
        mvc = MockMvcBuilders.standaloneSetup(new AdminAssistanceController(beans.getBeanProvider(PrivacyAdminService.class),
                beans.getBeanProvider(VoyageAssistanceService.class))).setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theListAndTheDecisionNeedBothProofs() throws Exception {
        when(voyages.unsettled(any(), eq(client), any())).thenReturn(List.of(waiting));
        when(voyages.settle(any(), eq(client), any(), eq(seat), eq("client"), eq("NEVER_LEFT"))).thenReturn(waiting);
        String list = "/api/v1/admin/unsettled-voyage-seats", decide = "/api/v1/admin/voyage-reservations/" + seat + "/settlements";
        String body = "{\"outcome\":\"client\",\"reasonCode\":\"NEVER_LEFT\"}";
        mvc.perform(proofs(get(list))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].reservationId").value(seat.toString())).andExpect(jsonPath("$[0].totalXaf").value(6000))
                .andExpect(jsonPath("$[0].startedAt").isEmpty()).andExpect(jsonPath("$[0].reported").value(true));
        mvc.perform(proofs(post(decide)).contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isOk())
                .andExpect(jsonPath("$.reservationId").value(seat.toString()));
        mvc.perform(get(list).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(post(decide).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isUnauthorized());
        verify(voyages, times(1)).settle(any(), any(), any(), any(), any(), any());
    }

    @Test void anAmountOrAnotherFieldIsRefusedAndRefusalsKeepTheirCodes() throws Exception {
        String decide = "/api/v1/admin/voyage-reservations/" + seat + "/settlements";
        for (String bad : List.of("{\"outcome\":\"client\",\"reasonCode\":\"NEVER_LEFT\",\"amountXaf\":\"9000\"}", "[]", "{")) {
            mvc.perform(proofs(post(decide)).contentType(MediaType.APPLICATION_JSON).content(bad)).andExpect(status().isBadRequest());
        }
        mvc.perform(proofs(post("/api/v1/admin/voyage-reservations/pas-un-id/settlements")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"outcome\":\"client\",\"reasonCode\":\"NEVER_LEFT\"}")).andExpect(status().isBadRequest());
        verifyNoInteractions(voyages);
        for (var refusal : java.util.Map.of(AdminException.Code.NOT_FOUND, 404, AdminException.Code.NOT_AUTHORIZED, 403,
                AdminException.Code.ACCOUNT_NOT_ACTIVE, 409).entrySet()) {
            reset(voyages);
            when(voyages.settle(any(), any(), any(), any(), any(), any())).thenThrow(new AdminException(refusal.getKey()));
            mvc.perform(proofs(post(decide)).contentType(MediaType.APPLICATION_JSON)
                    .content("{\"outcome\":\"client\",\"reasonCode\":\"NEVER_LEFT\"}")).andExpect(status().is(refusal.getValue()));
        }
    }

    /** Founder, 22 December 2026: the address of the person who asked, to answer them. */
    @Test void theAddressOfARequestNeedsBothProofsAndIsNeverKeptByABrowser() throws Exception {
        UUID request = UUID.randomUUID();
        String path = "/api/v1/admin/privacy-requests/" + request + "/contact";
        when(privacy.contact(any(), eq(client), any(), eq(request))).thenReturn(new PrivacyAdminService.Contact(request, "paul.etoa@gmail.com"));
        mvc.perform(proofs(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.requestId").value(request.toString())).andExpect(jsonPath("$.email").value("paul.etoa@gmail.com"));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(proofs(get(path + "?compte=autre"))).andExpect(status().isBadRequest());
        mvc.perform(proofs(get("/api/v1/admin/privacy-requests/pas-un-id/contact"))).andExpect(status().isBadRequest());
        verify(privacy, times(1)).contact(any(), any(), any(), any());
        when(privacy.contact(any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.NOT_FOUND));
        mvc.perform(proofs(get(path))).andExpect(status().isNotFound());
    }

    /** K86 (22 December 2026): the driver of a blocked voyage. */
    @Test void theDriverOfABlockedVoyageNeedsBothProofs() throws Exception {
        UUID voyage = UUID.randomUUID(), driver = UUID.randomUUID();
        String path = "/api/v1/admin/locked-voyages/" + voyage + "/driver";
        when(voyages.lockedDriver(any(), eq(client), any(), eq(voyage))).thenReturn(
                new com.waka.mobility.voyage.VoyageAssistanceService.LockedDriver(voyage, driver));
        mvc.perform(proofs(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.voyageId").value(voyage.toString())).andExpect(jsonPath("$.accountId").value(driver.toString()))
                .andExpect(jsonPath("$.length()").value(2));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(proofs(get(path + "?voyage=autre"))).andExpect(status().isBadRequest());
        verify(voyages, times(1)).lockedDriver(any(), any(), any(), any());
        when(voyages.lockedDriver(any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.NOT_FOUND));
        mvc.perform(proofs(get(path))).andExpect(status().isNotFound());
    }

    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
}
