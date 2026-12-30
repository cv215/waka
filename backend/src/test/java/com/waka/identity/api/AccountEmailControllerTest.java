package com.waka.identity.api;

import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.email.EmailException;
import com.waka.identity.session.EmailAccounts;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/** K81: what the routes of the account's address accept, refuse and say. The rules themselves are tried on real MySQL. */
class AccountEmailControllerTest {
    private static final String OWN = "/api/v1/me/email", CONFIRM = "/api/v1/me/email-confirmations", CHANGE = "/api/v1/me/email-changes";
    private static final String TOKEN = "a".repeat(43), BODY = "{\"email\":\"paul.etoa@gmail.com\",\"password\":\"Soleil de Kribi 7\"}";
    private final UUID id = UUID.randomUUID();
    private EmailAccounts emails;
    private GoogleSignInService google;
    private MockMvc mvc;

    @BeforeEach void setup() {
        emails = mock(EmailAccounts.class);
        google = mock(GoogleSignInService.class);
        when(emails.startAddressConfirmation(any(), anyString(), anyString())).thenReturn(id);
        when(emails.startAddressChange(any(), anyString(), anyString(), any(char[].class), anyString())).thenReturn(id);
        when(google.startAddressChange(any(), anyString(), anyString(), anyString(), anyString())).thenReturn(id);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("emailAccounts", emails);
        beans.registerSingleton("googleSignIn", google);
        Clock clock = Clock.fixed(Instant.parse("2026-12-22T09:00:00Z"), ZoneOffset.UTC);
        mvc = MockMvcBuilders.standaloneSetup(new AccountEmailController(beans.getBeanProvider(EmailAccounts.class), beans.getBeanProvider(GoogleSignInService.class),
                new CodeRequestLimiter("RATE_LIMITED", clock, 2, 5, 60, 600), new CodeRequestLimiter("RATE_LIMITED", clock, 2, 5, 60, 600),
                new CodeRequestLimiter("RATE_LIMITED", clock, 3, 5, 60, 600))).setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theAddressIsToldToItsOwnAccountAndNeverKept() throws Exception {
        when(emails.ownAddress(any(), anyString())).thenReturn(new EmailAccounts.OwnAddress("paul.etoa@gmial.com", false, true, EmailAccounts.Proof.PASSWORD, null));
        send(get(OWN)).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"email\":\"paul.etoa@gmial.com\",\"confirmed\":false,\"changeable\":true,\"proof\":\"password\",\"payoutNumberFrom\":null}",
                        org.springframework.test.json.JsonCompareMode.STRICT));
        when(emails.ownAddress(any(), anyString())).thenReturn(new EmailAccounts.OwnAddress("paul.etoa@gmail.com", true, true, EmailAccounts.Proof.GOOGLE,
                Instant.parse("2026-12-24T09:00:00Z")));
        send(get(OWN)).andExpect(jsonPath("$.proof").value("google")).andExpect(jsonPath("$.payoutNumberFrom").value("2026-12-24T09:00:00Z"));
        // No parameter names an account.
        send(get(OWN + "?accountId=" + UUID.randomUUID())).andExpect(status().isBadRequest());
        assertFalse(new AccountEmailController.OwnEmail("paul.etoa@gmail.com", true, true, null, null).toString().contains("@"));
    }

    @Test void withoutASessionNothingIsReadCountedOrSent() throws Exception {
        for (var request : new MockHttpServletRequestBuilder[] { get(OWN), post(CONFIRM).content("{}"), post(CHANGE).content(BODY),
                post(CONFIRM + "/" + id + "/verifications").content("{\"code\":\"123456\"}"), post(CHANGE + "/" + id + "/verifications").content("{\"code\":\"123456\"}") }) {
            mvc.perform(request.contentType(MediaType.APPLICATION_JSON)).andExpect(status().isUnauthorized()).andExpect(header().string("Cache-Control", "no-store"));
        }
        when(emails.ownAddress(any(), anyString())).thenThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS));
        send(get(OWN)).andExpect(status().isUnauthorized());
        doThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS)).when(emails).authenticate(any(), anyString());
        for (int i = 0; i < 4; i++) send(post(CHANGE).content(BODY)).andExpect(status().isUnauthorized());
        verify(emails, never()).startAddressChange(any(), anyString(), anyString(), any(char[].class), anyString());
    }

    @Test void aChangeTakesOneProofAndNothingElse() throws Exception {
        send(post(CHANGE).content(BODY)).andExpect(status().isAccepted()).andExpect(jsonPath("$.codeId").value(id.toString()))
                .andExpect(header().string("Cache-Control", "no-store"));
        send(post(CHANGE).content("{\"email\":\"paul.etoa@gmail.com\",\"idToken\":\"" + "e".repeat(4096) + "\"}")).andExpect(status().isAccepted());
        verify(google).startAddressChange(any(), anyString(), eq("paul.etoa@gmail.com"), eq("e".repeat(4096)), anyString());
        for (String bad : new String[] { "", "{}", "[]", "{\"email\":\"paul.etoa@gmail.com\"}", "{\"password\":\"Soleil de Kribi 7\"}",
                "{\"email\":\"paul.etoa@gmail.com\",\"password\":\"\"}", "{\"email\":\"paul.etoa@gmail.com\",\"password\":\"x\",\"idToken\":\"y\"}",
                "{\"email\":\"paul.etoa@gmail.com\",\"password\":\"x\",\"accountId\":\"" + id + "\"}", "{\"email\":\"paul.etoa@gmail.com\",\"password\":12345678}",
                "{\"email\":\"" + "a".repeat(321) + "\",\"password\":\"x\"}", "{\"email\":\"paul.etoa@gmail.com\",\"password\":\"" + "x".repeat(513) + "\"}" }) {
            send(post(CHANGE).content(bad)).andExpect(status().isBadRequest());
        }
        send(post(CHANGE).content("{\"email\":\"" + "a".repeat(9000) + "\",\"password\":\"x\"}")).andExpect(status().isContentTooLarge());
        verify(emails, times(1)).startAddressChange(any(), anyString(), anyString(), any(char[].class), anyString());
    }

    @Test void aRefusalSaysWhyAndNeverSignsThePersonOut() throws Exception {
        for (var refused : new Object[][] { { EmailException.Code.WRONG_PROOF, 422 }, { EmailException.Code.EMAIL_UNCHANGED, 422 }, { EmailException.Code.TEAM_ACCOUNT, 409 },
                { EmailException.Code.PROOF_NEEDED, 409 }, { EmailException.Code.NO_EMAIL, 409 }, { EmailException.Code.EMAIL_ALREADY_USED, 409 },
                { EmailException.Code.EMAIL_ALREADY_CONFIRMED, 409 } }) {
            var code = (EmailException.Code) refused[0];
            when(emails.ownAddress(any(), anyString())).thenThrow(new EmailException(code));
            send(get(OWN)).andExpect(status().is((int) refused[1])).andExpect(jsonPath("$.code").value(code.name())).andExpect(header().string("Cache-Control", "no-store"));
            org.mockito.Mockito.reset(emails);
        }
        when(google.startAddressChange(any(), anyString(), anyString(), anyString(), anyString())).thenThrow(new GoogleSignInService.Refused());
        send(post(CHANGE).content("{\"email\":\"paul.etoa@gmail.com\",\"idToken\":\"faux\"}")).andExpect(status().isUnprocessableContent())
                .andExpect(jsonPath("$.code").value("WRONG_PROOF"));
        doThrow(new EmailException(EmailException.Code.INVALID_CODE)).when(emails).confirmAddressChange(any(), anyString(), any(), any());
        send(post(CHANGE + "/" + id + "/verifications").content("{\"code\":\"123456\"}")).andExpect(status().isUnprocessableContent())
                .andExpect(jsonPath("$.code").value("WRONG_CODE"));
        doThrow(new EmailException(EmailException.Code.RATE_LIMITED, 600)).when(emails).confirmAddress(any(), anyString(), any(), any());
        send(post(CONFIRM + "/" + id + "/verifications").content("{\"code\":\"123456\"}")).andExpect(status().isTooManyRequests())
                .andExpect(header().string("Retry-After", "600")).andExpect(jsonPath("$.code").value("RATE_LIMITED"));
    }

    @Test void theRequestsOfOneDeviceAreLimited() throws Exception {
        for (int i = 0; i < 2; i++) send(post(CONFIRM).content("{}")).andExpect(status().isAccepted());
        send(post(CONFIRM).content("{}")).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "900"));
        for (int i = 0; i < 2; i++) send(post(CHANGE).content(BODY)).andExpect(status().isAccepted());
        send(post(CHANGE).content(BODY)).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "900"));
        for (int i = 0; i < 3; i++) send(post(CHANGE + "/" + id + "/verifications").content("{\"code\":\"123456\"}")).andExpect(status().isNoContent())
                .andExpect(header().string("Cache-Control", "no-store"));
        send(post(CONFIRM + "/" + id + "/verifications").content("{\"code\":\"123456\"}")).andExpect(status().isTooManyRequests());
        for (String bad : new String[] { "{\"code\":\"12345\"}", "{\"code\":\"abcdef\"}", "{}", "{\"code\":\"123456\",\"email\":\"x@y.cm\"}" }) {
            send(post(CHANGE + "/" + id + "/verifications").content(bad)).andExpect(status().isBadRequest());
        }
        send(post(CHANGE + "/pas-un-code/verifications").content("{\"code\":\"123456\"}")).andExpect(status().isBadRequest());
    }

    private ResultActions send(MockHttpServletRequestBuilder request) throws Exception {
        return mvc.perform(request.contentType(MediaType.APPLICATION_JSON).header("Authorization", "Bearer " + TOKEN)
                .header("X-Waka-Client-Instance", "telephone-de-paul-etoa").header("X-Forwarded-For", "203.0.113.7"));
    }
}
