package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.notifications.ActivityNotifications;
import com.waka.notifications.NotificationService;
import com.waka.notifications.WebPushSender;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Clock;
import java.time.Duration;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 13 December 2026: what the app tells the server for the activity notifications (language, routes looked
 * for, notifications opened) and the website's public key. Points 2, 5 and 7: a session for each (401 otherwise, before
 * any work), exactly the expected fields, an id that is a real id, a limit per address. The services are mocks.
 */
class ActivityNotificationControllerTest {
    private static final String TOKEN = "a".repeat(43), CLIENT = "9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c";
    private static final String ID = "0f8e7d6c-5b4a-4392-8170-6f5e4d3c2b1a";

    @Test void everyRouteNeedsASessionAndTheServiceSeesNothingWithoutOne() throws Exception {
        var notifications = mock(NotificationService.class);
        var activities = mock(ActivityNotifications.class);
        doThrow(new SessionException(SessionException.Code.INVALID_SESSION)).when(activities).opened(any(), anyString(), any());
        MockMvc mvc = mvc(notifications, activities, null, 100);
        mvc.perform(put("/api/v1/me/notification-language").contentType(MediaType.APPLICATION_JSON).content("{\"language\":\"en\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/v1/me/voyage-interests").contentType(MediaType.APPLICATION_JSON).content("{\"from\":\"DOUALA\",\"to\":\"YAOUNDE\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(post("/api/v1/me/activity-notifications/opened").contentType(MediaType.APPLICATION_JSON).content("{\"id\":\"" + ID + "\"}"))
                .andExpect(status().isUnauthorized());
        verifyNoInteractions(notifications, activities);
        // A session that is not (or no longer) valid: 401 from the service, nothing done.
        mvc.perform(signed(post("/api/v1/me/activity-notifications/opened")).content("{\"id\":\"" + ID + "\"}")).andExpect(status().isUnauthorized());
    }

    @Test void exactlyTheExpectedFieldsAndARealIdOrNothingReachesTheService() throws Exception {
        var notifications = mock(NotificationService.class);
        var activities = mock(ActivityNotifications.class);
        MockMvc mvc = mvc(notifications, activities, null, 100);
        for (String body : new String[] { "{\"language\":\"en\",\"accountId\":\"" + ID + "\"}", "{}", "{\"language\":1}", "[\"en\"]" }) {
            mvc.perform(signed(put("/api/v1/me/notification-language")).content(body)).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "{\"from\":\"DOUALA\"}", "{\"from\":\"DOUALA\",\"to\":\"YAOUNDE\",\"account\":\"x\"}", "{\"from\":[\"DOUALA\"],\"to\":\"YAOUNDE\"}" }) {
            mvc.perform(signed(post("/api/v1/me/voyage-interests")).content(body)).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "{\"id\":\"1\"}", "{\"id\":\"" + ID.toUpperCase() + "\"}", "{\"id\":\"" + ID + "\",\"account\":\"x\"}",
                "{\"id\":\"' OR 1=1 --\"}", "{\"id\":\"<script>\"}" }) {
            mvc.perform(signed(post("/api/v1/me/activity-notifications/opened")).content(body)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(notifications, activities);

        mvc.perform(signed(put("/api/v1/me/notification-language")).content("{\"language\":\"en\"}")).andExpect(status().isNoContent())
                .andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(signed(post("/api/v1/me/voyage-interests")).content("{\"from\":\"DOUALA\",\"to\":\"YAOUNDE\"}")).andExpect(status().isNoContent());
        mvc.perform(signed(post("/api/v1/me/activity-notifications/opened")).content("{\"id\":\"" + ID + "\"}")).andExpect(status().isNoContent());
        verify(notifications).changeLanguage(any(), eq(CLIENT), eq("en"));
        verify(activities).rememberRoute(any(), eq(CLIENT), eq("DOUALA"), eq("YAOUNDE"));
        verify(activities).opened(any(), eq(CLIENT), eq(UUID.fromString(ID)));
    }

    @Test void oneAddressIsLimitedAndThePublicKeyIsPublicOnly() throws Exception {
        var webPush = mock(WebPushSender.class);
        when(webPush.publicKey()).thenReturn("B" + "x".repeat(86));
        MockMvc mvc = mvc(mock(NotificationService.class), mock(ActivityNotifications.class), webPush, 2);
        mvc.perform(signed(post("/api/v1/me/activity-notifications/opened")).content("{\"id\":\"" + ID + "\"}")).andExpect(status().isNoContent());
        mvc.perform(signed(post("/api/v1/me/voyage-interests")).content("{\"from\":\"DOUALA\",\"to\":\"KRIBI\"}")).andExpect(status().isNoContent());
        mvc.perform(signed(put("/api/v1/me/notification-language")).content("{\"language\":\"fr\"}")).andExpect(status().isTooManyRequests());
        // Second security review of 13 December 2026: turning the notifications off is never held back by the shared limit.
        mvc.perform(signed(post("/api/v1/me/notification-preferences")).content("{\"pushReminders\":\"false\",\"emailReminders\":\"\"}"))
                .andExpect(result -> assertNotEquals(429, result.getResponse().getStatus()));

        mvc.perform(get("/api/v1/public/web-push-key")).andExpect(status().isOk()).andExpect(jsonPath("$.publicKey").value("B" + "x".repeat(86)))
                .andExpect(header().string("Cache-Control", "no-store")) // the app reads no other answer
                .andExpect(jsonPath("$.*").isArray()).andExpect(jsonPath("$.length()").value(1));
        mvc.perform(get("/api/v1/public/web-push-key").queryParam("x", "1").contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isBadRequest());
        MockMvc without = mvc(mock(NotificationService.class), mock(ActivityNotifications.class), null, 2);
        without.perform(get("/api/v1/public/web-push-key")).andExpect(status().isServiceUnavailable());
    }

    /**
     * Founder, 14 December 2026: « M'envoyer une notification maintenant ». A session first (401, nothing done), exactly
     * {token}, then one answer per outcome: 204, 404, 429, 502; 503 without a push service.
     */
    @Test void theTrialNeedsASessionAndATokenOnlyAndAnswersByOutcome() throws Exception {
        String trial = "/api/v1/me/activity-notifications/trial", body = "{\"token\":\"eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001\"}";
        var notifications = mock(NotificationService.class);
        when(notifications.pushConfigured()).thenReturn(true);
        var activities = mock(ActivityNotifications.class);
        MockMvc mvc = mvc(notifications, activities, null, 100);
        mvc.perform(post(trial).contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isUnauthorized());
        for (String wrong : new String[] { "{}", "{\"token\":\"eJ2kP9xQ_RtY\",\"account\":\"" + ID + "\"}", "[\"x\"]", "{\"token\":1}" }) {
            mvc.perform(signed(post(trial)).content(wrong)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(activities);

        when(activities.trial(any(), eq(CLIENT), anyString())).thenReturn(ActivityNotifications.Trial.SENT, ActivityNotifications.Trial.NOT_REGISTERED,
                ActivityNotifications.Trial.TOO_MANY, ActivityNotifications.Trial.FAILED);
        mvc.perform(signed(post(trial)).content(body)).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(signed(post(trial)).content(body)).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("NOT_REGISTERED"));
        mvc.perform(signed(post(trial)).content(body)).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_TRIALS"));
        mvc.perform(signed(post(trial)).content(body)).andExpect(status().isBadGateway()).andExpect(jsonPath("$.code").value("PUSH_FAILED"));
        verify(activities, times(4)).trial(any(), eq(CLIENT), eq("eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001"));

        when(notifications.pushConfigured()).thenReturn(false);
        mvc.perform(signed(post(trial)).content(body)).andExpect(status().isServiceUnavailable());
        verify(activities, times(4)).trial(any(), anyString(), anyString());
    }

    private static MockHttpServletRequestBuilder signed(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + TOKEN).header("X-Waka-Client-Instance", CLIENT).contentType(MediaType.APPLICATION_JSON);
    }

    private static MockMvc mvc(NotificationService notifications, ActivityNotifications activities, WebPushSender webPush, int perAddress) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("notifications", notifications);
        beans.registerSingleton("activities", activities);
        if (webPush != null) beans.registerSingleton("webPush", webPush);
        var limiter = new AddressLimiter(perAddress, Duration.ofMinutes(15), perAddress, Duration.ofDays(1), Clock.systemUTC());
        return MockMvcBuilders.standaloneSetup(new NotificationController(beans.getBeanProvider(NotificationService.class),
                beans.getBeanProvider(ActivityNotifications.class), beans.getBeanProvider(WebPushSender.class),
                new AddressLimiter(100, Duration.ofMinutes(15), 100, Duration.ofDays(1), Clock.systemUTC()), limiter, Clock.systemUTC()))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
