package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.Commercials;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import com.waka.referrals.ReferralException;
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
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of K92; the rules and the roles are covered by the opt-in MySQL test. */
class CommercialControllerTest {
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43), id = UUID.randomUUID().toString();
    private final Instant now = Instant.parse("2026-12-24T10:00:00Z");

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(person(get("/api/v1/me/welcome"))).andExpect(status().isServiceUnavailable()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(team(get("/api/v1/admin/commercials/months/2026-12"))).andExpect(status().isServiceUnavailable());
    }

    @Test void malformedRequestsNeverReachTheService() throws Exception {
        var service = mock(Commercials.class);
        MockMvc mvc = mvc(service);
        for (String body : new String[] { "{}", "{\"source\":\"RADIO\"}", "{\"source\":\"FRIEND\",\"accountId\":\"" + id + "\"}" }) {
            mvc.perform(json(person(post("/api/v1/me/welcome")), body)).andExpect(status().isBadRequest());
        }
        for (String path : List.of("/api/v1/me/commercial", "/api/v1/me/commercial/lookups")) {
            for (String body : new String[] { "{}", "{\"code\":\"abcdef\"}", "{\"code\":\"ABCDEFGH\"}", "{\"code\":\"ABCDE0\"}", "{\"code\":\"ABCDEF\",\"accountId\":\"" + id + "\"}" }) {
                mvc.perform(json(person(post(path)), body)).andExpect(status().isBadRequest());
            }
            mvc.perform(json(post(path), "{\"code\":\"ABCDEF\"}")).andExpect(status().isUnauthorized());
        }
        mvc.perform(json(team(post("/api/v1/admin/commercials/" + id + "/changes")), "{\"action\":\"delete\"}")).andExpect(status().isBadRequest());
        mvc.perform(json(team(post("/api/v1/admin/commercials/1/changes")), "{\"action\":\"stop\"}")).andExpect(status().isBadRequest());
        // K119: nobody is created without an account any more.
        mvc.perform(json(team(post("/api/v1/admin/commercials")), "{\"commercialId\":\"" + id + "\",\"name\":\"Emile Mbarga\",\"city\":\"DOUALA\"}"))
                .andExpect(status().is4xxClientError());
        for (String more : new String[] { "\"side\":\"BOTH\"", "\"named\":\"yes\"", "\"commercialId\":\"" + id + "\"" }) {
            mvc.perform(json(person(post("/api/v1/me/commercial")), "{\"code\":\"ABCDEF\"," + more + "}")).andExpect(status().isBadRequest());
        }
        // A prospector says nothing of whose people he reads.
        mvc.perform(team(get("/api/v1/admin/prospecting?account=" + id))).andExpect(status().isBadRequest());
        mvc.perform(person(get("/api/v1/admin/prospecting"))).andExpect(status().is4xxClientError());
        // An ordinary session, without the administrative one.
        mvc.perform(person(get("/api/v1/admin/commercials/months/2026-12"))).andExpect(status().is4xxClientError());
        mvc.perform(person(get("/api/v1/admin/commercials/" + id + "/drivers"))).andExpect(status().is4xxClientError());
        verifyNoInteractions(service);
    }

    @Test void aPersonReadsAShortNameOnlyAndEachRefusalIsDistinct() throws Exception {
        var service = mock(Commercials.class);
        when(service.welcome(any(), eq(client))).thenReturn(new Commercials.WelcomeView(true, null, null, true, false));
        when(service.look(any(), eq(client), eq("ABCDEF"))).thenReturn(new Commercials.CommercialName("Emile M.", "YAOUNDE"));
        when(service.attach(any(), eq(client), eq("ABCDEF"), isNull(), eq(false))).thenReturn(new Commercials.LinkView("Emile M.", now, true))
                .thenThrow(new ReferralException(ReferralException.Code.CODE_NOT_RECOGNIZED))
                .thenThrow(new ReferralException(ReferralException.Code.WINDOW_CLOSED))
                .thenThrow(new ReferralException(ReferralException.Code.REFERRER_ALREADY_SET))
                .thenThrow(new ReferralException(ReferralException.Code.TOO_MANY_ATTEMPTS));
        MockMvc mvc = mvc(service);
        mvc.perform(person(get("/api/v1/me/welcome"))).andExpect(status().isOk()).andExpect(jsonPath("$.ask").value(true))
                .andExpect(jsonPath("$.codeOpen").value(true)).andExpect(header().string("Cache-Control", "no-store"))
                // An app of before K119 reads these four fields and refuses a fifth: the whole question would be lost for it.
                .andExpect(jsonPath("$.length()").value(4));
        mvc.perform(person(get("/api/v1/me/welcome?prospecteurs"))).andExpect(status().isOk()).andExpect(jsonPath("$.length()").value(5))
                .andExpect(jsonPath("$.clientOpen").value(false));
        mvc.perform(person(get("/api/v1/me/welcome?autre"))).andExpect(status().isBadRequest());
        when(service.answer(any(), eq(client), eq("FRIEND"))).thenReturn(new Commercials.WelcomeView(false, "FRIEND", null, true, true));
        mvc.perform(json(person(post("/api/v1/me/welcome")), "{\"source\":\"FRIEND\"}")).andExpect(status().isOk()).andExpect(jsonPath("$.length()").value(4));
        String body = "{\"code\":\"ABCDEF\"}";
        mvc.perform(json(person(post("/api/v1/me/commercial/lookups")), body)).andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("Emile M.")).andExpect(jsonPath("$.id").doesNotExist());
        MockHttpServletRequestBuilder attach = json(person(post("/api/v1/me/commercial")), body);
        mvc.perform(attach).andExpect(status().isOk()).andExpect(jsonPath("$.created").value(true));
        mvc.perform(attach).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("CODE_NOT_RECOGNIZED"));
        mvc.perform(attach).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("WINDOW_CLOSED"));
        mvc.perform(attach).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("REFERRER_ALREADY_SET"));
        mvc.perform(attach).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_ATTEMPTS"));
        // An app of today says which side it is; nothing else is understood.
        when(service.attach(any(), eq(client), eq("ABCDEF"), eq(Commercials.Side.CLIENT), eq(true))).thenReturn(new Commercials.LinkView("Emile M.", now, true));
        mvc.perform(json(person(post("/api/v1/me/commercial")), "{\"code\":\"ABCDEF\",\"side\":\"CLIENT\",\"named\":\"true\"}")).andExpect(status().isOk());
        for (String wrong : new String[] { "\"side\":\"GUEST\"", "\"side\":\"\"", "\"side\":null", "\"named\":\"yes\"", "\"account\":\"" + id + "\"" }) {
            mvc.perform(json(person(post("/api/v1/me/commercial")), "{\"code\":\"ABCDEF\"," + wrong + "}")).andExpect(status().isBadRequest());
        }
    }

    @Test void withoutTheRightTheTeamIsRefused() throws Exception {
        var service = mock(Commercials.class);
        when(service.month(any(), eq(client), any(), eq("2026-12"))).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        when(service.drivers(any(), eq(client), any(), eq(UUID.fromString(id)))).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        MockMvc mvc = mvc(service);
        mvc.perform(team(get("/api/v1/admin/commercials/months/2026-12"))).andExpect(status().isForbidden());
        mvc.perform(team(get("/api/v1/admin/commercials/" + id + "/drivers"))).andExpect(status().isForbidden());
    }

    private static MockHttpServletRequestBuilder json(MockHttpServletRequestBuilder builder, String body) {
        return builder.contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder person(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder team(MockHttpServletRequestBuilder builder) {
        return person(builder).header("X-Waka-Admin-Session", "B".repeat(43));
    }
    private static MockMvc mvc(Commercials service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("commercials", service);
        return MockMvcBuilders.standaloneSetup(new CommercialController(beans.getBeanProvider(Commercials.class)))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
