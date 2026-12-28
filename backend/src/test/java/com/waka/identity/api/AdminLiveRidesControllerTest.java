package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminLiveRides;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.json.JsonCompareMode;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class AdminLiveRidesControllerTest {
    private static final String PATH = "/api/v1/admin/live-rides";
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void requiresBothSessionsAndDoesNotAcceptFiltersOrHistory() throws Exception {
        mvc(null).perform(admin(get(PATH))).andExpect(status().isServiceUnavailable());
        var service = mock(AdminLiveRides.class);
        MockMvc mvc = mvc(service);
        mvc.perform(get(PATH)).andExpect(status().isUnauthorized());
        mvc.perform(get(PATH).header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnauthorized());
        mvc.perform(admin(get(PATH + "?driver=1"))).andExpect(status().isBadRequest());
        mvc.perform(admin(get(PATH).content("{}"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void exactResponseNoStoreAndRefusalOnNextRead() throws Exception {
        var service = mock(AdminLiveRides.class);
        var here = new AdminLiveRides.Position(new BigDecimal("3.8481"), new BigDecimal("11.5020"), "2026-12-27T10:00:00Z");
        when(service.view(any(), eq(client), any())).thenReturn(new AdminLiveRides.View("2026-12-27T10:00:01Z", List.of(
                new AdminLiveRides.Vehicle("99887766554433221100abcd", "shared", "Yaoundé", 2, 2, 1, 4, here),
                new AdminLiveRides.Vehicle("123456789012345678901234", "voyage", null, 1, 2, 0, null, null))))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get(PATH))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("""
                        {"generatedAt":"2026-12-27T10:00:01Z","vehicles":[
                        {"id":"99887766554433221100abcd","mode":"shared","city":"Yaoundé","rides":2,"onboard":2,
                         "waiting":1,"capacity":4,"position":{"latitude":3.8481,"longitude":11.502,"at":"2026-12-27T10:00:00Z"}},
                        {"id":"123456789012345678901234","mode":"voyage","city":null,"rides":1,"onboard":2,
                         "waiting":0,"capacity":null,"position":null}]}
                        """, JsonCompareMode.STRICT));
        mvc.perform(admin(get(PATH))).andExpect(status().isForbidden())
                .andExpect(content().string(org.hamcrest.Matchers.not(org.hamcrest.Matchers.containsString("vehicles"))));
    }

    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", adminToken);
    }

    private static MockMvc mvc(AdminLiveRides service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("adminLiveRides", service);
        return MockMvcBuilders.standaloneSetup(new AdminLiveRidesController(beans.getBeanProvider(AdminLiveRides.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
