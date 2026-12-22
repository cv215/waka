package com.waka.identity.api;

import com.waka.finance.MonthlyOffers;
import com.waka.identity.admin.AdminException;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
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
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * K88, HTTP boundary: a passenger sends « on » or « off » and nothing else, never whose month it is nor an amount; the
 * budget opens only through the administrative session. Who decides and the amounts are proven on MySQL.
 */
class MonthlyOfferControllerTest {
    private static final String MINE = "/api/v1/me/monthly-offer", TEAM = "/api/v1/admin/monthly-offers";
    private final String client = UUID.randomUUID().toString();
    private final UUID id = UUID.randomUUID();
    private final Instant end = Instant.parse("2027-01-31T23:00:00Z");
    private final MonthlyOffers.View view = new MonthlyOffers.View(true, Instant.parse("2026-12-22T19:00:00Z"),
            List.of(new MonthlyOffers.Month("2027-01", 3, 0, 1140, 100, "shared")), new MonthlyOffers.Offer(100, 2, 1, end), end.plusSeconds(21600));
    private final MonthlyOffers.Campaign campaign = new MonthlyOffers.Campaign("2027-01", "2026-12", id, "pending", 4, 2, 5, 3000, 20, 450, 250, 0, 0, end,
            Instant.parse("2027-01-01T05:00:00Z"), null, true);

    @Test void noAssemblyAndNoSessionFailClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(session(get(MINE))).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get(TEAM))).andExpect(status().isServiceUnavailable());
        mvc.perform(get(MINE)).andExpect(status().isUnauthorized());
        mvc.perform(put(MINE).contentType("application/json").content("{\"consent\":\"on\"}")).andExpect(status().isUnauthorized());
        mvc.perform(session(get(TEAM))).andExpect(status().isUnauthorized());
        mvc.perform(session(post(TEAM + "/" + id + "/decisions")).contentType("application/json").content("{\"decision\":\"accept\"}"))
                .andExpect(status().isUnauthorized());
    }

    @Test void thePassengerReadsTheirOwnMonthAndSaysYesOrNoOnly() throws Exception {
        var service = mock(MonthlyOffers.class);
        when(service.mine(any(), eq(client))).thenReturn(view).thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        when(service.agree(any(), eq(client), anyBoolean())).thenReturn(view);
        MockMvc mvc = mvc(service);
        mvc.perform(session(get(MINE))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.length()").value(5)).andExpect(jsonPath("$.active").value(true))
                .andExpect(jsonPath("$.months[0].month").value("2027-01")).andExpect(jsonPath("$.months[0].spentXaf").value(1140))
                .andExpect(jsonPath("$.months[0].length()").value(6)).andExpect(jsonPath("$.offer.length()").value(4))
                .andExpect(jsonPath("$.offer.ridesLeft").value(1)).andExpect(jsonPath("$.nextAt").exists());
        mvc.perform(session(get(MINE))).andExpect(status().isUnauthorized());
        mvc.perform(session(get(MINE)).queryParam("accountId", UUID.randomUUID().toString())).andExpect(status().isBadRequest());
        mvc.perform(session(put(MINE)).contentType("application/json").content("{\"consent\":\"on\"}")).andExpect(status().isOk());
        mvc.perform(session(put(MINE)).contentType("application/json").content("{\"consent\":\"off\"}")).andExpect(status().isOk());
        verify(service).agree(any(), eq(client), eq(true));
        verify(service).agree(any(), eq(client), eq(false));
        for (String bad : List.of("{\"consent\":\"yes\"}", "{\"consent\":true}", "{\"consent\":\"\"}", "{}", "[]", "",
                "{\"consent\":\"on\",\"accountId\":\"" + UUID.randomUUID() + "\"}", "{\"consent\":\"on\",\"discountXaf\":\"5000\"}")) {
            mvc.perform(session(put(MINE)).contentType("application/json").content(bad)).andExpect(status().isBadRequest());
        }
        verify(service, times(2)).agree(any(), any(), anyBoolean());
    }

    @Test void theBudgetNeedsBothProofsAndOneOfThreeWords() throws Exception {
        var service = mock(MonthlyOffers.class);
        when(service.overview(any(), eq(client), any())).thenReturn(new MonthlyOffers.Overview(4, end.plusSeconds(21600), List.of(campaign)));
        when(service.decide(any(), eq(client), any(), eq(id), eq("accept"))).thenReturn(campaign)
                .thenThrow(new AdminException(AdminException.Code.SUPER_ADMIN_ONLY)).thenThrow(new AdminException(AdminException.Code.ALREADY_DECIDED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get(TEAM))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.agreed").value(4)).andExpect(jsonPath("$.months[0].length()").value(17))
                .andExpect(jsonPath("$.months[0].state").value("pending")).andExpect(jsonPath("$.months[0].mayDecide").value(true));
        mvc.perform(decision(id.toString(), "{\"decision\":\"accept\"}")).andExpect(status().isOk()).andExpect(jsonPath("$.id").value(id.toString()));
        mvc.perform(decision(id.toString(), "{\"decision\":\"accept\"}")).andExpect(status().isForbidden());
        mvc.perform(decision(id.toString(), "{\"decision\":\"accept\"}")).andExpect(status().isConflict());
        for (String bad : List.of("{\"decision\":\"resume\"}", "{\"decision\":\"accept\",\"budgetXaf\":\"900000\"}", "{}", "[]")) {
            mvc.perform(decision(id.toString(), bad)).andExpect(status().isBadRequest());
        }
        mvc.perform(decision("1", "{\"decision\":\"accept\"}")).andExpect(status().isBadRequest());
        verify(service, times(3)).decide(any(), any(), any(), any(), any());
    }

    private MockHttpServletRequestBuilder decision(String offer, String body) {
        return admin(post(TEAM + "/" + offer + "/decisions")).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder session(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + "A".repeat(43)).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return session(request).header("X-Waka-Admin-Session", "B".repeat(43));
    }
    private static MockMvc mvc(MonthlyOffers service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("monthly", service);
        return MockMvcBuilders.standaloneSetup(new MonthlyOfferController(beans.getBeanProvider(MonthlyOffers.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }
}
