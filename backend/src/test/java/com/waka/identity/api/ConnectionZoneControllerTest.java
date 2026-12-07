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
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * HTTP boundary of the connections by town (security points 1, 2, 5, 11): the phone sends a town of the list and nothing
 * else, refused before the service otherwise; the counts open only through the administrative session. The function,
 * the counts and the journal are covered by the opt-in MySQL test.
 */
class ConnectionZoneControllerTest {
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(report("{\"city\":\"YAOUNDE\"}")).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isServiceUnavailable());
        mvc.perform(put("/api/v1/me/connection-zone").contentType("application/json").content("{\"city\":\"YAOUNDE\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/statistics/zones")).andExpect(status().isUnauthorized());
    }

    @Test void onlyATownOfTheListReachesTheService() throws Exception {
        var service = mock(ConnectionZones.class);
        MockMvc mvc = mvc(service);
        for (String body : List.of(
                "{\"city\":\"PARIS\"}",                                // not a town of the list
                "{\"city\":\"INCONNUE\"}",                             // the page's own « ville non connue »
                "{\"city\":\"yaounde\"}",                              // lower case
                "{\"city\":\"Yaoundé\"}",                              // the label, not the code
                "{\"city\":\"\"}",
                "{\"city\":\"YAOUNDEYAOUNDEYAOUNDE\"}",                // too long
                "{\"city\":7}",                                        // a number, not text
                "{\"city\":null}",
                "{}",
                "{\"city\":\"YAOUNDE\",\"latitude\":\"3.8667\"}",       // the exact point beside it
                "{\"cellLat\":\"386\",\"cellLng\":\"1151\"}",           // the old square
                "{\"city\":\"<script>\"}",
                "{\"city\":\"YAOUNDE' OR 1=1 --\"}",
                "[]", "")) {
            mvc.perform(report(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(report("{\"city\":\"YAOUNDE\"}").queryParam("accountId", UUID.randomUUID().toString()))
                .andExpect(status().isBadRequest());
        mvc.perform(put("/api/v1/me/connection-zone").contentType("text/plain").content("386,1151")
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client))
                .andExpect(status().isUnsupportedMediaType());
        verifyNoInteractions(service);
    }

    @Test void aTownIsWrittenForTheCallerOnly() throws Exception {
        var service = mock(ConnectionZones.class);
        when(service.report(any(), eq(client), eq("YAOUNDE"))).thenReturn(true).thenReturn(false)
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION))
                .thenThrow(new SessionException(SessionException.Code.SERVICE_UNAVAILABLE));
        MockMvc mvc = mvc(service);
        String yaounde = "{\"city\":\"YAOUNDE\"}";
        mvc.perform(report(yaounde)).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(report(yaounde)).andExpect(status().isNoContent()).andExpect(content().string(""));
        mvc.perform(report(yaounde)).andExpect(status().isUnauthorized());
        mvc.perform(report(yaounde)).andExpect(status().isServiceUnavailable());
        verify(service, times(4)).report(any(), eq(client), eq("YAOUNDE"));
        when(service.report(any(), eq(client), eq("AUTRE"))).thenReturn(true);
        mvc.perform(report("{\"city\":\"AUTRE\"}")).andExpect(status().isNoContent());
    }

    @Test void theCountsOpenOnlyThroughTheAdministrativeSession() throws Exception {
        var service = mock(ConnectionZones.class);
        var none = new ConnectionZones.Count(0, 0, 0);
        when(service.view(any(), eq(client), any()))
                .thenReturn(new ConnectionZones.View("2026-12-07T08:00:00Z", 30,
                        List.of(new ConnectionZones.CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 2, 5, 9)), none, none, new ConnectionZones.Count(2, 5, 9)))
                .thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.cities[0].drivers").value(2))
                .andExpect(jsonPath("$.cities[0].passengers").value(5))
                .andExpect(jsonPath("$.cities[0].inactive").value(9))
                .andExpect(jsonPath("$.cities[0].accountId").doesNotExist());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones"))).andExpect(status().isForbidden());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones")).queryParam("city", "YAOUNDE")).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/statistics/zones")).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/admin/statistics/zones").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verify(service, times(2)).view(any(), eq(client), any());
        verify(service, never()).report(any(), any(), any());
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
