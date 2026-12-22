package com.waka.identity.api;

import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.email.EmailException;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/** K81: what POST /me/google-links accepts, and what each refusal answers. The rule itself is tried on real MySQL. */
class GoogleLinkControllerTest {
    private static final String LINK = "/api/v1/me/google-links";
    private GoogleSignInService google;
    private MockMvc mvc;

    @BeforeEach void setup() {
        google = mock(GoogleSignInService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("googleSignIn", google);
        mvc = MockMvcBuilders.standaloneSetup(new GoogleSignInController(beans.getBeanProvider(GoogleSignInService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void thePasswordGoesWithTheGoogleProofAndNothingElseDoes() throws Exception {
        char[][] given = new char[1][];
        doAnswer(call -> { given[0] = ((char[]) call.getArgument(2)).clone(); return null; }).when(google).linkGoogle(any(), anyString(), any(char[].class), anyString());
        send("{\"idToken\":\"" + "e".repeat(4096) + "\",\"password\":\"Soleil de Kribi 7\"}").andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        assertArrayEquals("Soleil de Kribi 7".toCharArray(), given[0]);
        // An app installed before asks for no password: an account without one still links with this.
        send("{\"idToken\":\"jeton\"}").andExpect(status().isNoContent());
        verify(google).linkGoogle(any(), anyString(), isNull(), eq("jeton"));
        org.mockito.Mockito.clearInvocations(google);
        for (String bad : new String[] { "", "{}", "{\"password\":\"Soleil de Kribi 7\"}", "{\"idToken\":\"jeton\",\"password\":\"\"}",
                "{\"idToken\":\"jeton\",\"password\":\"" + "x".repeat(513) + "\"}", "{\"idToken\":\"jeton\",\"password\":null}",
                "{\"idToken\":\"jeton\",\"password\":\"x\",\"accountId\":\"" + UUID.randomUUID() + "\"}" }) {
            send(bad).andExpect(status().isBadRequest());
        }
        mvc.perform(post(LINK).contentType(MediaType.APPLICATION_JSON).content("{\"idToken\":\"jeton\"}")).andExpect(status().isUnauthorized());
        verify(google, never()).linkGoogle(any(), anyString(), any(), anyString());
    }

    @Test void eachRefusalIsOneTheInstalledAppsCanRead() throws Exception {
        refused(new EmailException(EmailException.Code.WRONG_PROOF), 422, "WRONG_PROOF");
        // An app installed before reads « Service momentanément indisponible. Réessaie plus tard. » on a 503: every other
        // answer would tell it something false about the Google account or the person's own.
        refused(new EmailException(EmailException.Code.PROOF_NEEDED), 503, "PROOF_NEEDED");
        refused(new EmailException(EmailException.Code.RATE_LIMITED, 600), 429, "RATE_LIMITED").andExpect(header().string("Retry-After", "600"));
        for (var other : new Object[][] { { SessionException.Code.GOOGLE_ALREADY_USED, 409 }, { SessionException.Code.ALREADY_LINKED, 422 },
                { SessionException.Code.INVALID_SESSION, 401 } }) {
            doThrow(new SessionException((SessionException.Code) other[0])).when(google).linkGoogle(any(), anyString(), any(), anyString());
            send("{\"idToken\":\"jeton\",\"password\":\"x\"}").andExpect(status().is((int) other[1]));
        }
        doThrow(new GoogleSignInService.Refused()).when(google).linkGoogle(any(), anyString(), any(), anyString());
        send("{\"idToken\":\"faux\",\"password\":\"x\"}").andExpect(status().isUnauthorized());
    }

    private ResultActions refused(EmailException refusal, int status, String code) throws Exception {
        doThrow(refusal).when(google).linkGoogle(any(), anyString(), any(), anyString());
        return send("{\"idToken\":\"jeton\",\"password\":\"x\"}").andExpect(status().is(status)).andExpect(jsonPath("$.code").value(code))
                .andExpect(header().string("Cache-Control", "no-store"));
    }

    private ResultActions send(String body) throws Exception {
        return mvc.perform(post(LINK).content(body).contentType(MediaType.APPLICATION_JSON).header("Authorization", "Bearer " + "a".repeat(43))
                .header("X-Waka-Client-Instance", "telephone-de-paul-etoa"));
    }
}
