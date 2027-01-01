package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.admin.AdminException;
import com.waka.mobility.incident.LostItemReturns;
import com.waka.mobility.incident.LostItemReturns.ReturnView;
import com.waka.mobility.incident.ReturnException;
import com.waka.mobility.quote.QuoteException;
import com.waka.operations.api.ApiExceptionHandler;
import java.math.BigDecimal;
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

/** K116: the routes of a paid return read exactly what they announce, never a price, and need a session. The rules are proven on MySQL. */
class ReturnControllerTest {
    private final String phone = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID id = UUID.randomUUID(), incident = UUID.randomUUID();
    private final GeoPoint home = new GeoPoint(new BigDecimal("3.835217"), new BigDecimal("11.489463"));
    private LostItemReturns returns;
    private MockMvc mvc;

    @BeforeEach void setup() {
        returns = mock(LostItemReturns.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("returns", returns);
        var provider = beans.getBeanProvider(LostItemReturns.class);
        mvc = MockMvcBuilders.standaloneSetup(new ReturnController(provider), new AdminReturnController(provider)).setControllerAdvice(new ApiExceptionHandler()).build();
    }
    private MockHttpServletRequestBuilder signed(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", phone);
    }
    private MockHttpServletRequestBuilder sent(String path, String body) { return signed(post(path)).contentType(MediaType.APPLICATION_JSON).content(body); }
    private MockHttpServletRequestBuilder team(MockHttpServletRequestBuilder request) { return signed(request).header("X-Waka-Admin-Session", adminToken); }
    private ReturnView asked() {
        return new ReturnView(id, incident, "ride", UUID.randomUUID(), "client", "asked", null, Instant.EPOCH, Instant.EPOCH, null, null, null, null, null, null, null, null, null,
                null, null, null, null, null);
    }

    @Test void whatIsNotTheirsIsAbsentAndNotNull() throws Exception {
        when(returns.mine(any(), eq(phone))).thenReturn(List.of(asked()));
        when(returns.look(any(), eq(phone), eq(id))).thenReturn(asked());
        mvc.perform(signed(get("/api/v1/me/returns"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$[0].returnId").value(id.toString()));
        mvc.perform(signed(get("/api/v1/returns/" + id))).andExpect(status().isOk()).andExpect(jsonPath("$.state").value("asked"))
                .andExpect(jsonPath("$.length()").value(8)).andExpect(jsonPath("$.driverPosition").doesNotExist()).andExpect(jsonPath("$.code").doesNotExist());
        mvc.perform(signed(get("/api/v1/returns/pas-un-id"))).andExpect(status().isBadRequest());
        mvc.perform(signed(get("/api/v1/returns/" + id + "?as=driver"))).andExpect(status().isBadRequest());
    }

    /** « C'est l'application qui va se charger de calculer »: a phone that sends a price, a distance or a part is refused. */
    @Test void aPriceIsAskedForWithAPlaceAndNothingElse() throws Exception {
        String path = "/api/v1/returns/" + id + "/prices", place = "\"latitude\":3.835217,\"longitude\":11.489463";
        when(returns.price(any(), eq(phone), eq(id), eq(home))).thenReturn(asked());
        mvc.perform(sent(path, "{" + place + "}")).andExpect(status().isOk());
        for (String more : new String[] { "priceXaf\":100", "price\":100", "distanceMetres\":10", "driverXaf\":1", "latitude\":3.8" }) {
            mvc.perform(sent(path, "{" + place + ",\"" + more + "}")).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "{}", "[]", "", "{\"latitude\":3.8}", "{\"latitude\":\"3.8\",\"longitude\":11.4}", "{\"latitude\":93.8,\"longitude\":11.4}",
                "{\"latitude\":3.8e0,\"longitude\":11.4}", "{\"latitude\":3.83521712345,\"longitude\":11.4}", "{\"latitude\":null,\"longitude\":11.4}", "{" + place + "} x" }) {
            mvc.perform(sent(path, body)).andExpect(status().isBadRequest());
        }
        mvc.perform(sent(path, "{" + place + ",\"x\":\"" + "a".repeat(1100) + "\"}")).andExpect(status().is(413));
        verify(returns, times(1)).price(any(), anyString(), any(), any());
    }

    @Test void theDriverAnswersAndActsWithTheAnnouncedFieldsOnly() throws Exception {
        String answers = "/api/v1/returns/" + id + "/driver-answers", actions = "/api/v1/returns/" + id + "/driver-actions";
        when(returns.answer(any(), eq(phone), eq(id), anyBoolean(), any())).thenReturn(asked());
        when(returns.driverAction(any(), eq(phone), eq(id), anyString(), any())).thenReturn(asked());
        mvc.perform(sent(answers, "{\"found\":true}")).andExpect(status().isOk());
        mvc.perform(sent(answers, "{\"found\":true,\"latitude\":3.835217,\"longitude\":11.489463}")).andExpect(status().isOk());
        verify(returns).answer(any(), eq(phone), eq(id), eq(true), eq(home));
        for (String body : new String[] { "{\"found\":\"true\"}", "{\"found\":1}", "{\"found\":true,\"latitude\":3.8}", "{\"found\":false,\"latitude\":3.8,\"longitude\":11.4}", "{\"found\":true,\"found\":false}" }) {
            mvc.perform(sent(answers, body)).andExpect(status().isBadRequest());
        }
        mvc.perform(sent(actions, "{\"action\":\"hand_over\",\"code\":\"123456\"}")).andExpect(status().isOk());
        verify(returns).driverAction(any(), eq(phone), eq(id), eq("hand_over"), eq("123456"));
        mvc.perform(sent(actions, "{\"action\":\"hand_over\",\"code\":123456}")).andExpect(status().isBadRequest());
        mvc.perform(sent("/api/v1/returns/" + id + "/client-actions", "{\"action\":\"cancel\",\"code\":\"123456\"}")).andExpect(status().isBadRequest());
    }

    @Test void eachRefusalHasItsCode() throws Exception {
        Object[][] all = {{ReturnException.Code.INVALID_REQUEST, 400}, {ReturnException.Code.NOT_FOUND, 404}, {ReturnException.Code.RETURN_CHANGED, 409}, {ReturnException.Code.POSITION_NEEDED, 422},
                {ReturnException.Code.DRIVER_UNAVAILABLE, 409}, {ReturnException.Code.TOO_MANY_PLACES, 429}, {ReturnException.Code.TOO_MANY_PRICES, 429}, {ReturnException.Code.RIDE_IN_PROGRESS, 409},
                {ReturnException.Code.TOO_EARLY, 409}, {ReturnException.Code.WRONG_CODE, 422}, {ReturnException.Code.CODE_LOCKED, 409}, {ReturnException.Code.DANGER_REPORTED, 409}, {ReturnException.Code.TRIP_NOT_OVER, 409},
                {ReturnException.Code.DRIVER_RETURNING, 409}, {ReturnException.Code.PAYMENT_PENDING, 409}, {ReturnException.Code.RETURN_IN_PROGRESS, 409}};
        org.junit.jupiter.api.Assertions.assertEquals(ReturnException.Code.values().length, all.length);
        for (Object[] one : all) {
            doThrow(new ReturnException((ReturnException.Code) one[0])).when(returns).look(any(), anyString(), any());
            String said = one[0] == ReturnException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : one[0].toString();
            mvc.perform(signed(get("/api/v1/returns/" + id))).andExpect(status().is((Integer) one[1])).andExpect(content().string(org.hamcrest.Matchers.containsString(said)));
        }
        doThrow(new QuoteException(QuoteException.Code.NO_ROUTE)).when(returns).price(any(), anyString(), any(), any());
        mvc.perform(sent("/api/v1/returns/" + id + "/prices", "{\"latitude\":3.8,\"longitude\":11.4}")).andExpect(status().is(422)).andExpect(content().string(org.hamcrest.Matchers.containsString("NO_ROUTE")));
    }

    @Test void withoutASessionNothingIsAsked() throws Exception {
        for (String path : new String[] { "/api/v1/me/returns", "/api/v1/returns/" + id, "/api/v1/returns/" + id + "/driver-way", "/api/v1/admin/returns" }) {
            mvc.perform(get(path).header("X-Waka-Client-Instance", phone)).andExpect(status().isUnauthorized());
        }
        for (String path : new String[] { "driver-answers|{\"found\":true}", "prices|{\"latitude\":3.8,\"longitude\":11.4}", "driver-actions|{\"action\":\"leave\"}", "client-actions|{\"action\":\"cancel\"}" }) {
            String[] one = path.split("\\|");
            mvc.perform(post("/api/v1/returns/" + id + "/" + one[0]).header("X-Waka-Client-Instance", phone).contentType(MediaType.APPLICATION_JSON).content(one[1])).andExpect(status().isUnauthorized());
        }
        // Signed in, but not as the team.
        mvc.perform(signed(get("/api/v1/admin/returns"))).andExpect(status().is4xxClientError());
        mvc.perform(sent("/api/v1/admin/returns/" + id + "/decisions", "{\"outcome\":\"client\",\"reasonCode\":\"NEVER_CAME\"}")).andExpect(status().is4xxClientError());
        verifyNoInteractions(returns);
    }

    @Test void theAssistanceGivesItsReasonEachTime() throws Exception {
        String open = "/api/v1/admin/incidents/" + incident + "/returns", answer = "/api/v1/admin/returns/" + id + "/answers", decide = "/api/v1/admin/returns/" + id + "/decisions";
        mvc.perform(team(get("/api/v1/admin/returns"))).andExpect(status().isOk());
        mvc.perform(team(post(open)).contentType(MediaType.APPLICATION_JSON).content("{\"reasonCode\":\"ASKED_BY_THE_CLIENT\"}")).andExpect(status().isOk());
        verify(returns).openFor(any(), eq(phone), any(), eq(incident), eq("ASKED_BY_THE_CLIENT"));
        mvc.perform(team(post(answer)).contentType(MediaType.APPLICATION_JSON).content("{\"found\":true,\"latitude\":3.835217,\"longitude\":11.489463,\"reasonCode\":\"CALLED_THE_DRIVER\"}")).andExpect(status().isOk());
        verify(returns).answerFor(any(), eq(phone), any(), eq(id), eq(true), eq(home), eq("CALLED_THE_DRIVER"));
        mvc.perform(team(post(decide)).contentType(MediaType.APPLICATION_JSON).content("{\"outcome\":\"driver\",\"reasonCode\":\"HANDED_OVER\"}")).andExpect(status().isOk());
        verify(returns).decide(any(), eq(phone), any(), eq(id), eq("driver"), eq("HANDED_OVER"));
        for (String path : new String[] { open + "|{}", answer + "|{\"found\":true}", decide + "|{\"outcome\":\"driver\"}", decide + "|{\"outcome\":\"driver\",\"reasonCode\":\"HANDED_OVER\",\"amountXaf\":5}" }) {
            String[] one = path.split("\\|");
            mvc.perform(team(post(one[0])).contentType(MediaType.APPLICATION_JSON).content(one[1])).andExpect(status().isBadRequest());
        }
        doThrow(new ReturnException(ReturnException.Code.RETURN_CHANGED)).when(returns).decide(any(), anyString(), any(), any(), anyString(), anyString());
        mvc.perform(team(post(decide)).contentType(MediaType.APPLICATION_JSON).content("{\"outcome\":\"driver\",\"reasonCode\":\"HANDED_OVER\"}")).andExpect(status().isConflict())
                .andExpect(content().string(org.hamcrest.Matchers.containsString("RETURN_CHANGED")));
        doThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED)).when(returns).followed(any(), anyString(), any());
        mvc.perform(team(get("/api/v1/admin/returns"))).andExpect(status().isForbidden());
    }
}
