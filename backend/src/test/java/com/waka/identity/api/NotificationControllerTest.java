package com.waka.identity.api;

import com.waka.notifications.NotificationService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Clock;
import java.time.Duration;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.not;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K45: the one-click unsubscribe link and the account's reminder switches, with the service played by a mock. */
class NotificationControllerTest {
    private static final String LINK = "Q2hhbXBzLUVseXNlZXMtZGUtWWFvdW5kZS0wMTIzNDU";

    @Test void openingTheLinkChangesNothingAndTheButtonOrTheMailProgramUnsubscribes() throws Exception {
        var service = mock(NotificationService.class);
        MockMvc mvc = mvc(service, 100);
        mvc.perform(get("/api/v1/public/unsubscribe/" + LINK)).andExpect(status().isOk())
                .andExpect(header().string("Content-Security-Policy", containsString("default-src 'none'")))
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().string(containsString("action=\"/api/v1/public/unsubscribe/" + LINK + "\"")))
                .andExpect(content().string(not(containsString("<script"))));
        verifyNoInteractions(service);
        // RFC 8058: what Gmail or Yahoo send.
        mvc.perform(post("/api/v1/public/unsubscribe/" + LINK).contentType(MediaType.APPLICATION_FORM_URLENCODED)
                .content("List-Unsubscribe=One-Click")).andExpect(status().isOk()).andExpect(content().string(containsString("C’est fait")));
        mvc.perform(post("/api/v1/public/unsubscribe/" + LINK)).andExpect(status().isOk());
        verify(service, times(2)).unsubscribe(eq(LINK), any());
    }

    @Test void aWrongOrTooLongLinkIsRefusedBeforeTheServiceAndOneAddressIsLimited() throws Exception {
        var service = mock(NotificationService.class);
        MockMvc mvc = mvc(service, 2);
        mvc.perform(get("/api/v1/public/unsubscribe/court")).andExpect(status().isNotFound()).andExpect(content().string(not(containsString("<form"))));
        mvc.perform(get("/api/v1/public/unsubscribe/" + LINK + "%3Cscript%3E")).andExpect(status().isNotFound());
        mvc.perform(post("/api/v1/public/unsubscribe/court")).andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/public/unsubscribe/" + LINK).contentType(MediaType.TEXT_PLAIN).content("x".repeat(300))).andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/public/unsubscribe/" + LINK)).andExpect(status().isOk());
        mvc.perform(post("/api/v1/public/unsubscribe/" + LINK)).andExpect(status().isTooManyRequests());
        verify(service, times(1)).unsubscribe(anyString(), any());
    }

    @Test void switchesAndPhonesNeedASessionAndStrictBodies() throws Exception {
        var service = mock(NotificationService.class);
        when(service.change(any(), anyString(), any(), any())).thenReturn(new NotificationService.Preferences(true, false, true));
        MockMvc mvc = mvc(service, 100);
        mvc.perform(get("/api/v1/me/notification-preferences")).andExpect(status().isUnauthorized());
        for (String body : new String[] { "{\"pushReminders\":\"oui\",\"emailReminders\":\"\"}", "{\"pushReminders\":true,\"emailReminders\":\"\"}",
                "{\"pushReminders\":\"true\"}", "{\"pushReminders\":\"true\",\"emailReminders\":\"\",\"accountId\":\"x\"}" }) {
            mvc.perform(post("/api/v1/me/notification-preferences").header("Authorization", "Bearer " + "a".repeat(43))
                    .header("X-Waka-Client-Instance", "9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c")
                    .contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(post("/api/v1/me/push-devices").contentType(MediaType.APPLICATION_JSON)
                .content("{\"token\":\"eJ2kP9xQ_RtY:APA91bH-0123456789\",\"platform\":\"android\"}")).andExpect(status().isUnauthorized());
        verify(service, never()).change(any(), anyString(), any(), any());
        verify(service, never()).registerDevice(any(), anyString(), anyString(), anyString());
    }

    private static MockMvc mvc(NotificationService service, int perAddress) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("notifications", service);
        return MockMvcBuilders.standaloneSetup(new NotificationController(beans.getBeanProvider(NotificationService.class),
                new AddressLimiter(perAddress, Duration.ofMinutes(15), perAddress, Duration.ofDays(1), Clock.systemUTC()), Clock.systemUTC()))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
