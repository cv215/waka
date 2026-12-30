package com.waka.identity.api;

import com.waka.identity.admin.AccountSuspensions;
import com.waka.identity.admin.AccountSuspensions.AccountSheet;
import com.waka.identity.admin.AdminException;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.Map;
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

/**
 * Founder, 19 December 2026 (« Les 4 corrections »): the routes of the account sheet and of a suspension take both proofs,
 * an Idempotency-Key for a decision and exactly {"reason"}; refusals keep their codes. Who may decide is proven on MySQL
 * (AccountSuspensionMySqlVerificationTest).
 */
class AdminAccountsControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID account = UUID.randomUUID(), key = UUID.randomUUID();
    private final String reason = "Plaintes répétées de passagers, à vérifier avec lui";
    private final AccountSheet suspended = new AccountSheet(account, "suspended", true, false,
            new AccountSuspensions.Decision("suspend", Instant.parse("2026-12-19T20:00:00Z"), "Service client", reason),
            new AccountSuspensions.Engagements(1, 0, 0), null, List.of());
    private AccountSuspensions service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(AccountSuspensions.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("accountSuspensions", service);
        mvc = MockMvcBuilders.standaloneSetup(new AdminAccountsController(beans.getBeanProvider(AccountSuspensions.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theSheetAndBothDecisionsNeedBothProofsAndAreNeverCached() throws Exception {
        when(service.sheet(any(), eq(client), any(), eq(account))).thenReturn(suspended);
        when(service.suspend(any(), eq(client), any(), eq(account), eq(key), eq(reason))).thenReturn(suspended);
        when(service.lift(any(), eq(client), any(), eq(account), eq(key), eq(reason))).thenReturn(suspended);
        mvc.perform(proofs(get(sheet()))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.accountId").value(account.toString())).andExpect(jsonPath("$.state").value("suspended"))
                .andExpect(jsonPath("$.suspension.by").value("Service client")).andExpect(jsonPath("$.suspension.reason").value(reason))
                .andExpect(jsonPath("$.suspension.at").value("2026-12-19T20:00:00Z")).andExpect(jsonPath("$.engagements.rides").value(1));
        for (String path : List.of(sheet() + "/suspensions", sheet() + "/suspension-lifts")) {
            mvc.perform(decision(post(path), "{\"reason\":\"" + reason + "\"}")).andExpect(status().isOk())
                    .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.state").value("suspended"));
            // Without the administrative session: refused before the service.
            mvc.perform(post(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("Idempotency-Key", key.toString())
                    .contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"" + reason + "\"}")).andExpect(status().isUnauthorized());
        }
        mvc.perform(get(sheet()).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get(sheet()).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isUnauthorized());
        verify(service, times(1)).sheet(any(), any(), any(), any());
        verify(service, times(1)).suspend(any(), any(), any(), any(), any(), any());
        verify(service, times(1)).lift(any(), any(), any(), any(), any(), any());
    }

    @Test void anotherFieldAMissingKeyOrABadIdentifierIsRefusedBeforeTheService() throws Exception {
        String path = sheet() + "/suspensions";
        for (String bad : List.of("{}", "{\"reason\":\"Fraude\",\"accountId\":\"" + UUID.randomUUID() + "\"}", "{\"reason\":3}",
                "{\"reason\":null}", "{\"reason\":\"Fraude\",\"reason\":\"Autre\"}", "[\"Fraude\"]", "{", "{\"motif\":\"Fraude\"}",
                "{\"reason\":\"" + "é".repeat(1001) + "\"}")) {
            mvc.perform(decision(post(path), bad)).andExpect(status().is4xxClientError());
        }
        mvc.perform(proofs(post(path)).contentType(MediaType.APPLICATION_JSON).content("{\"reason\":\"Fraude\"}")).andExpect(status().isBadRequest());
        mvc.perform(decision(post("/api/v1/admin/accounts/pas-un-compte/suspensions"), "{\"reason\":\"Fraude\"}")).andExpect(status().isBadRequest());
        mvc.perform(proofs(get("/api/v1/admin/accounts/" + account.toString().toUpperCase()))).andExpect(status().isBadRequest());
        mvc.perform(proofs(get(sheet() + "?state=suspended"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void eachRefusalKeepsItsStatusAndItsCode() throws Exception {
        Map<AdminException.Code, Object[]> expected = Map.ofEntries(
                Map.entry(AdminException.Code.NOT_AUTHORIZED, new Object[] { 403, "ACTION_NOT_ALLOWED" }),
                Map.entry(AdminException.Code.NOT_FOUND, new Object[] { 404, "RESOURCE_NOT_FOUND" }),
                Map.entry(AdminException.Code.SELF_SUSPENSION_FORBIDDEN, new Object[] { 403, "SELF_SUSPENSION_FORBIDDEN" }),
                Map.entry(AdminException.Code.FOUNDER_PROTECTED, new Object[] { 403, "FOUNDER_PROTECTED" }),
                Map.entry(AdminException.Code.FOUNDER_ONLY, new Object[] { 403, "FOUNDER_ONLY" }),
                Map.entry(AdminException.Code.ALREADY_SUSPENDED, new Object[] { 409, "ALREADY_SUSPENDED" }),
                Map.entry(AdminException.Code.NOT_SUSPENDED, new Object[] { 409, "NOT_SUSPENDED" }),
                Map.entry(AdminException.Code.ACCOUNT_NOT_ACTIVE, new Object[] { 409, "ACCOUNT_NOT_ACTIVE" }),
                Map.entry(AdminException.Code.IDEMPOTENCY_KEY_REUSED, new Object[] { 409, "IDEMPOTENCY_KEY_REUSED" }),
                Map.entry(AdminException.Code.TOO_MANY_REQUESTS, new Object[] { 429, "TOO_MANY_REQUESTS" }),
                Map.entry(AdminException.Code.INVALID_REQUEST, new Object[] { 400, "INVALID_REQUEST" }));
        for (var refusal : expected.entrySet()) {
            reset(service);
            when(service.suspend(any(), any(), any(), any(), any(), any())).thenThrow(new AdminException(refusal.getKey()));
            mvc.perform(decision(post(sheet() + "/suspensions"), "{\"reason\":\"Fraude au paiement\"}"))
                    .andExpect(status().is((Integer) refusal.getValue()[0])).andExpect(jsonPath("$.code").value((String) refusal.getValue()[1]))
                    .andExpect(header().string("Cache-Control", "no-store"));
        }
        reset(service);
        when(service.sheet(any(), any(), any(), any())).thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        mvc.perform(proofs(get(sheet()))).andExpect(status().isUnauthorized());
    }

    private String sheet() { return "/api/v1/admin/accounts/" + account; }
    private MockHttpServletRequestBuilder decision(MockHttpServletRequestBuilder request, String body) {
        return proofs(request).header("Idempotency-Key", key.toString()).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
}
