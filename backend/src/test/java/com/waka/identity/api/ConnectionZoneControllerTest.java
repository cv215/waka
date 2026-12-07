package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.ConnectionZones;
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
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * HTTP boundary of the connections by zone (security points 1, 2, 5, 11): the phone sends a square of Cameroon and
 * nothing else, refused before the service otherwise; the counts open only through the administrative session.
 * The function, the hidden zones and the journal are covered by the opt-in MySQL test.
 */
class ConnectionZoneControllerTest {
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(report("{\"cellLat\":\"386\",\"cellLng\":\"1151\"}")).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isServiceUnavailable());
        mvc.perform(put("/api/v1/me/connection-zone").contentType("application/json").content("{\"cellLat\":\"386\",\"cellLng\":\"1151\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/statistics/zones")).andExpect(status().isUnauthorized());
    }

    @Test void onlyASquareOfCameroonReachesTheService() throws Exception {
        var service = mock(ConnectionZones.class);
        MockMvc mvc = mvc(service);
        for (String body : List.of(
                "{\"cellLat\":\"4885\",\"cellLng\":\"235\"}",          // Paris
                "{\"cellLat\":\"149\",\"cellLng\":\"1151\"}",          // just south of the bounds
                "{\"cellLat\":\"386\",\"cellLng\":\"1631\"}",          // just east of them
                "{\"cellLat\":\"-386\",\"cellLng\":\"1151\"}",         // a sign
                "{\"cellLat\":\"386.5\",\"cellLng\":\"1151\"}",        // the point, not the square
                "{\"cellLat\":\"38600\",\"cellLng\":\"1151\"}",        // five digits
                "{\"cellLat\":386,\"cellLng\":1151}",                  // numbers, not text
                "{\"cellLat\":\"386\"}",                               // one field missing
                "{\"cellLat\":\"386\",\"cellLng\":\"1151\",\"latitude\":\"3.8667\"}", // the exact point beside it
                "{\"cellLat\":\"<script>\",\"cellLng\":\"1151\"}",
                "{\"cellLat\":\"386' OR 1=1 --\",\"cellLng\":\"1151\"}",
                "[]", "")) {
            mvc.perform(report(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(report("{\"cellLat\":\"386\",\"cellLng\":\"1151\"}").queryParam("accountId", UUID.randomUUID().toString()))
                .andExpect(status().isBadRequest());
        mvc.perform(put("/api/v1/me/connection-zone").contentType("text/plain").content("386,1151")
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnsupportedMediaType());
        verifyNoInteractions(service);
    }

    @Test void aSquareIsWrittenForTheCallerOnly() throws Exception {
        var service = mock(ConnectionZones.class);
        when(service.report(any(), eq(client), eq(386), eq(1151))).thenReturn(true).thenReturn(false)
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION))
                .thenThrow(new SessionException(SessionException.Code.SERVICE_UNAVAILABLE));
        MockMvc mvc = mvc(service);
        String yaounde = "{\"cellLat\":\"386\",\"cellLng\":\"1151\"}";
        mvc.perform(report(yaounde)).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(report(yaounde)).andExpect(status().isNoContent()).andExpect(content().string(""));
        mvc.perform(report(yaounde)).andExpect(status().isUnauthorized());
        mvc.perform(report(yaounde)).andExpect(status().isServiceUnavailable());
        verify(service, times(4)).report(any(), eq(client), eq(386), eq(1151));
    }

    @Test void theCountsOpenOnlyThroughTheAdministrativeSession() throws Exception {
        var service = mock(ConnectionZones.class);
        var none = new ConnectionZones.Group(null, null, null, false);
        when(service.view(any(), eq(client), any()))
                .thenReturn(new ConnectionZones.View("2026-12-07T08:00:00Z", 100,
                        List.of(new ConnectionZones.Zone(389, 1151, 7L, 0, 0)), none, new ConnectionZones.Group(7L, 0, 0, false)))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.zones[0].connected").value(7))
                .andExpect(jsonPath("$.zones[0].accountId").doesNotExist());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isForbidden());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones")).queryParam("cell", "389,1151")).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones")).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/admin/statistics/zones").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verify(service, times(2)).view(any(), eq(client), any());
        verify(service, never()).report(any(), any(), anyInt(), anyInt());
    }

    private MockHttpServletRequestBuilder report(String body) {
        return put("/api/v1/me/connection-zone").contentType("application/json").content(body)
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", adminToken);
    }
    private static MockMvc mvc(ConnectionZones service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("zones", service);
        return MockMvcBuilders.standaloneSetup(new ConnectionZoneController(beans.getBeanProvider(ConnectionZones.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
