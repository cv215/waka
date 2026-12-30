package com.waka.identity.api;

import com.waka.identity.email.EmailException;
import com.waka.identity.session.EmailAccounts;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 19 December 2026: a suspended account that signs in with its right password gets 403 ACCOUNT_SUSPENDED in the
 * usual problem+json body, which the app turns into its message; a wrong password stays 401 INVALID_CREDENTIALS. The
 * server's side (right password first, nothing opened) is proven on MySQL.
 */
class SuspendedSignInControllerTest {
    @Test void theAppIsToldTheAccountIsSuspendedWithItsOwnCode() throws Exception {
        var emails = mock(EmailAccounts.class);
        when(emails.signIn(eq("paul.etoa@gmail.com"), any(), anyString())).thenThrow(new EmailException(EmailException.Code.ACCOUNT_SUSPENDED));
        when(emails.signIn(eq("amina.nkoulou@yahoo.fr"), any(), anyString())).thenThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS));
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("emailAccounts", emails);
        Clock clock = Clock.fixed(Instant.parse("2026-12-19T20:00:00Z"), ZoneOffset.UTC);
        CodeRequestLimiter limiter = new CodeRequestLimiter("RATE_LIMITED", clock, CodeRequestLimiter.SIGN_IN_DEVICE_SHORT,
                CodeRequestLimiter.SIGN_IN_DEVICE_DAILY, CodeRequestLimiter.SIGN_IN_ADDRESS_SHORT, CodeRequestLimiter.SIGN_IN_ADDRESS_DAILY);
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new EmailSignInController(beans.getBeanProvider(EmailAccounts.class), limiter, limiter,
                limiter, limiter, limiter, limiter)).setControllerAdvice(new ApiExceptionHandler()).build();
        mvc.perform(post("/api/v1/auth/email-sessions").header("X-Forwarded-For", "203.0.113.7").contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"paul.etoa@gmail.com\",\"password\":\"Ndole-du-dimanche-2026\",\"clientInstanceRef\":\"" + UUID.randomUUID() + "\"}"))
                .andExpect(status().isForbidden()).andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.code").value("ACCOUNT_SUSPENDED")).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(post("/api/v1/auth/email-sessions").header("X-Forwarded-For", "203.0.113.7").contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"amina.nkoulou@yahoo.fr\",\"password\":\"Ndole-du-dimanche-2026\",\"clientInstanceRef\":\"" + UUID.randomUUID() + "\"}"))
                .andExpect(status().isUnauthorized());
    }
}
