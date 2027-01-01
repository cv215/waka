package com.waka.identity.api;

import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import com.waka.referrals.PersistentReferralService;
import com.waka.referrals.ReferralException;
import java.time.Instant;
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

/** HTTP boundary of A34 (K22); the R05 rules themselves are covered by the opt-in MySQL test. */
class ReferralControllerTest {
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43);
    private final Instant now = Instant.parse("2026-10-29T10:00:00Z");

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(withClient(get("/api/v1/me/referral"))).andExpect(status().isServiceUnavailable())
                .andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(link("{\"referralCode\":\"ABCDEFGH\"}")).andExpect(status().isServiceUnavailable());
    }

    @Test void malformedCodesAndExtraFieldsAreRefusedBeforeTheService() throws Exception {
        var service = mock(PersistentReferralService.class);
        MockMvc mvc = mvc(service);
        for (String body : new String[] { "{\"referralCode\":\"abcdefgh\"}", "{\"referralCode\":\"ABCDEFG0\"}",
                "{\"referralCode\":\"ABCDEFGHJ\"}", "{\"referralCode\":\"ABCDEFGH\",\"referrerAccountId\":\"x\"}", "{}" }) {
            mvc.perform(link(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(get("/api/v1/me/referral")).andExpect(status().isUnauthorized());
        verifyNoInteractions(service);
    }

    @Test void firstAttachmentIs201SameCodeAgainIs200AndRefusalsAreDistinct() throws Exception {
        var service = mock(PersistentReferralService.class);
        when(service.attach(any(), eq(client), eq("ABCDEFGH")))
                .thenReturn(new PersistentReferralService.LinkageView(now, true))
                .thenReturn(new PersistentReferralService.LinkageView(now, false))
                .thenThrow(new ReferralException(ReferralException.Code.SELF_REFERRAL))
                .thenThrow(new ReferralException(ReferralException.Code.CODE_NOT_RECOGNIZED))
                .thenThrow(new ReferralException(ReferralException.Code.REFERRER_ALREADY_SET));
        when(service.mine(any(), eq(client))).thenReturn(new PersistentReferralService.ReferralView("ABCDEFGH", false, null, 130, 2, 45,
                Instant.parse("2026-10-29T23:00:00Z"), 4));
        MockMvc mvc = mvc(service);
        String body = "{\"referralCode\":\"ABCDEFGH\"}";
        mvc.perform(link(body)).andExpect(status().isCreated()).andExpect(jsonPath("$.referrerAccountId").doesNotExist());
        mvc.perform(link(body)).andExpect(status().isOk());
        mvc.perform(link(body)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("SELF_REFERRAL"));
        mvc.perform(link(body)).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("CODE_NOT_RECOGNIZED"));
        mvc.perform(link(body)).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("REFERRER_ALREADY_SET"));
        mvc.perform(withClient(get("/api/v1/me/referral"))).andExpect(status().isOk())
                .andExpect(jsonPath("$.referralCode").value("ABCDEFGH")).andExpect(jsonPath("$.referrerAttached").value(false))
                .andExpect(jsonPath("$.bonusesXaf").value(130)).andExpect(jsonPath("$.bonusCount").value(2))
                // Founder, 6 December 2026: the held bonuses, the next payout (Douala midnight, in UTC) and the window in force.
                .andExpect(jsonPath("$.pendingXaf").value(45)).andExpect(jsonPath("$.nextPayoutAt").value("2026-10-29T23:00:00Z"))
                .andExpect(jsonPath("$.validationHours").value(4))
                .andExpect(jsonPath("$.referees").doesNotExist())
                // An app of before K119 refuses a field it does not know: its page « Parrainage » would stay empty.
                .andExpect(jsonPath("$.length()").value(8));
        mvc.perform(withClient(get("/api/v1/me/referral?prospecteurs"))).andExpect(status().isOk()).andExpect(jsonPath("$.length()").value(9))
                .andExpect(jsonPath("$.replaced").value(false));
        mvc.perform(withClient(get("/api/v1/me/referral?autre"))).andExpect(status().isBadRequest());
    }

    /** K109 (founder, 30 December 2026): whether a sponsor's code can still be given, and whether to ask for it. */
    @Test void theInvitationSaysWhetherToAskAndKeepsOnlyTheTwoAnswersOfTheApp() throws Exception {
        var service = mock(PersistentReferralService.class);
        when(service.invitation(any(), eq(client))).thenReturn(new PersistentReferralService.InvitationView(true, true));
        when(service.answerInvitation(any(), eq(client), eq("NONE"))).thenReturn(new PersistentReferralService.InvitationView(true, false));
        MockMvc mvc = mvc(service);
        mvc.perform(withClient(get("/api/v1/me/referral-invitation"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.open").value(true)).andExpect(jsonPath("$.ask").value(true)).andExpect(jsonPath("$.length()").value(2));
        mvc.perform(invitation("{\"answer\":\"NONE\"}")).andExpect(status().isOk()).andExpect(jsonPath("$.ask").value(false));
        for (String body : new String[] { "{\"answer\":\"none\"}", "{\"answer\":\"YES\"}", "{\"answer\":\"NONE\",\"accountId\":\"x\"}", "{}" }) {
            mvc.perform(invitation(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(get("/api/v1/me/referral-invitation")).andExpect(status().isUnauthorized());
        verify(service, times(1)).answerInvitation(any(), any(), any());
        mvc(null).perform(withClient(get("/api/v1/me/referral-invitation"))).andExpect(status().isServiceUnavailable());
    }

    /** K117 (founder, 31 December 2026): what a sponsor's code brings, while the team runs that offer. */
    @Test void theAdvantageSaysWhatACodeBringsOrNothing() throws Exception {
        var service = mock(PersistentReferralService.class);
        when(service.advantage(any(), eq(client))).thenReturn(new PersistentReferralService.AdvantageView(50, 5, now, true))
                .thenReturn(new PersistentReferralService.AdvantageView(null, null, null, false));
        MockMvc mvc = mvc(service);
        mvc.perform(withClient(get("/api/v1/me/referral-advantage"))).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"discountXaf\":50,\"rides\":5,\"endsAt\":\"2026-10-29T10:00:00Z\",\"invite\":true}", org.springframework.test.json.JsonCompareMode.STRICT));
        mvc.perform(withClient(get("/api/v1/me/referral-advantage"))).andExpect(status().isOk())
                .andExpect(content().json("{\"discountXaf\":null,\"rides\":null,\"endsAt\":null,\"invite\":false}", org.springframework.test.json.JsonCompareMode.STRICT));
        mvc.perform(get("/api/v1/me/referral-advantage")).andExpect(status().isUnauthorized());
        mvc.perform(withClient(get("/api/v1/me/referral-advantage?account=x"))).andExpect(status().isBadRequest());
        verify(service, times(2)).advantage(any(), any());
        mvc(null).perform(withClient(get("/api/v1/me/referral-advantage"))).andExpect(status().isServiceUnavailable());
    }

    private MockHttpServletRequestBuilder invitation(String body) {
        return withClient(post("/api/v1/me/referral-invitation")).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder link(String body) {
        return withClient(post("/api/v1/me/referral-linkages")).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder withClient(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static MockMvc mvc(PersistentReferralService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("referrals", service);
        return MockMvcBuilders.standaloneSetup(new ReferralController(beans.getBeanProvider(PersistentReferralService.class)))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
