package com.waka.identity.api;

import com.waka.identity.admin.AccountDevices;
import com.waka.identity.admin.AdminException;
import com.waka.identity.session.SessionException;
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
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * HTTP boundary of the kinds of device (founder, 18 December 2026; security points 1, 2, 5, 11): the phone sends one kind
 * of the list and nothing else, refused before the service otherwise; the counts and the search open only through the
 * administrative session, the address in the body, never in the address of the page. Rights, limits and journal: the
 * opt-in MySQL test.
 */
class AccountDeviceControllerTest {
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(report("{\"kind\":\"computer\"}")).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get("/api/v1/admin/statistics/devices"))).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(search("{\"email\":\"paul.etoa@yahoo.fr\"}"))).andExpect(status().isServiceUnavailable());
        mvc.perform(put("/api/v1/me/device").contentType("application/json").content("{\"kind\":\"computer\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/statistics/devices")).andExpect(status().isUnauthorized());
    }

    @Test void onlyAKindOfTheListReachesTheService() throws Exception {
        var service = mock(AccountDevices.class);
        MockMvc mvc = mvc(service);
        for (String body : List.of(
                "{\"kind\":\"iphone_15_pro\"}",                         // a model: never
                "{\"kind\":\"IPHONE_HOME\"}",
                "{\"kind\":\"\"}",
                "{\"kind\":7}",
                "{\"kind\":null}",
                "{}",
                "{\"kind\":\"computer\",\"model\":\"SM-S921B\"}",         // anything beside it
                "{\"kind\":\"computer\",\"userAgent\":\"Mozilla/5.0\"}",
                "{\"kind\":\"<script>\"}",
                "{\"kind\":\"computer' OR 1=1 --\"}",
                "[]", "")) {
            mvc.perform(report(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(report("{\"kind\":\"computer\"}").queryParam("accountId", UUID.randomUUID().toString()))
                .andExpect(status().isBadRequest());
        mvc.perform(put("/api/v1/me/device").contentType("text/plain").content("computer")
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnsupportedMediaType());
        verifyNoInteractions(service);
    }

    @Test void aKindIsWrittenForTheCallerOnly() throws Exception {
        var service = mock(AccountDevices.class);
        when(service.report(any(), eq(client), eq("iphone_home"))).thenReturn(true).thenReturn(false)
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION))
                .thenThrow(new SessionException(SessionException.Code.SERVICE_UNAVAILABLE));
        MockMvc mvc = mvc(service);
        String home = "{\"kind\":\"iphone_home\"}";
        mvc.perform(report(home)).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(report(home)).andExpect(status().isNoContent()).andExpect(content().string(""));
        mvc.perform(report(home)).andExpect(status().isUnauthorized());
        mvc.perform(report(home)).andExpect(status().isServiceUnavailable());
        verify(service, times(4)).report(any(), eq(client), eq("iphone_home"));
        for (String kind : AccountDevices.KINDS) {
            when(service.report(any(), eq(client), eq(kind))).thenReturn(true);
            mvc.perform(report("{\"kind\":\"" + kind + "\"}")).andExpect(status().isNoContent());
        }
    }

    @Test void theCountsAndTheSearchOpenOnlyThroughTheAdministrativeSession() throws Exception {
        var service = mock(AccountDevices.class);
        when(service.totals(any(), eq(client), any()))
                .thenReturn(new AccountDevices.Totals("2026-12-18T18:00:00Z", 30, List.of(new AccountDevices.KindCount("iphone_home", 4)), 4))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED))
                .thenThrow(new AdminException(AdminException.Code.RATE_LIMITED, 3));
        when(service.search(any(), eq(client), any(), eq("paul.etoa@yahoo.fr")))
                .thenReturn(new AccountDevices.Found(true, List.of(new AccountDevices.Seen("iphone_home", "2026-12-18T17:59:00Z"))))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED))
                .thenThrow(new AdminException(AdminException.Code.RATE_LIMITED, 3600));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get("/api/v1/admin/statistics/devices"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.kinds[0].kind").value("iphone_home"))
                .andExpect(jsonPath("$.kinds[0].people").value(4))
                .andExpect(jsonPath("$.kinds[0].accountId").doesNotExist());
        mvc.perform(admin(get("/api/v1/admin/statistics/devices"))).andExpect(status().isForbidden());
        mvc.perform(admin(get("/api/v1/admin/statistics/devices"))).andExpect(status().isTooManyRequests())
                .andExpect(header().string("Retry-After", "3"));
        mvc.perform(admin(get("/api/v1/admin/statistics/devices")).queryParam("kind", "computer")).andExpect(status().isBadRequest());

        mvc.perform(admin(search("{\"email\":\"paul.etoa@yahoo.fr\"}"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.found").value(true))
                .andExpect(jsonPath("$.devices[0].kind").value("iphone_home"))
                .andExpect(jsonPath("$.devices[0].lastOpenedAt").value("2026-12-18T17:59:00Z"));
        mvc.perform(admin(search("{\"email\":\"paul.etoa@yahoo.fr\"}"))).andExpect(status().isForbidden());
        mvc.perform(admin(search("{\"email\":\"paul.etoa@yahoo.fr\"}"))).andExpect(status().isTooManyRequests());
        for (String body : List.of("{}", "{\"email\":\"\"}", "{\"email\":7}", "{\"email\":\"paul.etoa@yahoo.fr\",\"accountId\":\"x\"}", "")) {
            mvc.perform(admin(search(body))).andExpect(status().isBadRequest());
        }
        mvc.perform(admin(search("{\"email\":\"paul.etoa@yahoo.fr\"}")).queryParam("email", "paul.etoa@yahoo.fr"))
                .andExpect(status().isBadRequest());
        mvc.perform(admin(post("/api/v1/admin/devices/search").contentType("text/plain").content("paul.etoa@yahoo.fr")))
                .andExpect(status().isUnsupportedMediaType());
        mvc.perform(search("{\"email\":\"paul.etoa@yahoo.fr\"}").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verify(service, times(3)).totals(any(), eq(client), any());
        verify(service, times(3)).search(any(), eq(client), any(), any());
        verify(service, never()).report(any(), any(), any());
    }

    private MockHttpServletRequestBuilder report(String body) {
        return put("/api/v1/me/device").contentType("application/json").content(body)
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static MockHttpServletRequestBuilder search(String body) {
        return post("/api/v1/admin/devices/search").contentType("application/json").content(body);
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", adminToken);
    }
    private static MockMvc mvc(AccountDevices service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("devices", service);
        return MockMvcBuilders.standaloneSetup(new AccountDeviceController(beans.getBeanProvider(AccountDevices.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
