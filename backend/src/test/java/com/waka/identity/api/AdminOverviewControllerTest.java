package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminOverview;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * HTTP boundary of the figures at the top of the administration (K103; security points 1, 2, 5, 11): one of three periods and
 * nothing else, only through the administrative session, never kept by a browser. The rights and the figures themselves are
 * covered by the opt-in MySQL test.
 */
class AdminOverviewControllerTest {
    private static final String PATH = "/api/v1/admin/overview";
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void withoutTheServiceOrTheSessionsNothingOpens() throws Exception {
        mvc(null).perform(admin(get(PATH + "?period=7d"))).andExpect(status().isServiceUnavailable());
        var service = mock(AdminOverview.class);
        MockMvc mvc = mvc(service);
        mvc.perform(get(PATH + "?period=7d")).andExpect(status().isUnauthorized());
        mvc.perform(get(PATH + "?period=7d").header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client))
                .andExpect(status().is4xxClientError());
        verifyNoInteractions(service);
    }

    @Test void onlyTheThreePeriodsReachTheService() throws Exception {
        var service = mock(AdminOverview.class);
        MockMvc mvc = mvc(service);
        for (String query : List.of("", "?", "?period=", "?period=7", "?period=7D", "?period=90d", "?period=-7d", "?period=7d&period=30d",
                "?period=7d&account=1", "?days=7", "?period=7d%27%20OR%201=1", "?period=99999999999d", "?PERIOD=7d", "?period=%37d")) {
            mvc.perform(admin(get(java.net.URI.create(PATH + query)))).andExpect(status().isBadRequest());
        }
        mvc.perform(admin(get(PATH + "?period=7d")).content("{\"period\":\"1y\"}")).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void aPartNobodyMayReadIsAbsentAndARefusalSaysNothing() throws Exception {
        var service = mock(AdminOverview.class);
        var none = new AdminOverview.Count(0, null);
        when(service.overview(any(), eq(client), any(), eq(AdminOverview.Period.YEAR)))
                .thenReturn(new AdminOverview.View("1y", "2026-01-01", "2026-12-26", "2025-01-01", "2025-12-26", "2026-11-19",
                        new AdminOverview.People(3, 2, 1, 2, 0, none, none, none, none, none, List.of(), List.of()), null))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get(PATH + "?period=1y"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.money").value(org.hamcrest.Matchers.nullValue())).andExpect(jsonPath("$.people.accounts").value(3))
                .andExpect(jsonPath("$.people.newAccounts.before").value(org.hamcrest.Matchers.nullValue()));
        mvc.perform(admin(get(PATH + "?period=1y"))).andExpect(status().isForbidden())
                .andExpect(content().string(org.hamcrest.Matchers.not(org.hamcrest.Matchers.containsString("accounts"))));
    }

    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", adminToken);
    }
    private static MockMvc mvc(AdminOverview service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("adminOverview", service);
        return MockMvcBuilders.standaloneSetup(new AdminOverviewController(beans.getBeanProvider(AdminOverview.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
