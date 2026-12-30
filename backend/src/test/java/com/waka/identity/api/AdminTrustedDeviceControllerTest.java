package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import jakarta.servlet.http.Cookie;
import java.time.Clock;
import java.time.Duration;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.allOf;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.not;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of the trusted devices; tokens, rotation and expiry are covered by the MySQL test. */
class AdminTrustedDeviceControllerTest {
    private static final String ORIGIN = "https://admin.ouimoon.com";
    /** The app's web version, in the same shared list (review 7, L5): never accepted on these routes. */
    private static final String APP = "https://ouimoon.com";
    private final String client = UUID.randomUUID().toString().replace("-", "");
    private final String token = "A".repeat(43), adminToken = "B".repeat(43), device = "C".repeat(43);

    @Test void anotherSiteOrNoOriginIsRefusedBeforeTheService() throws Exception {
        var service = mock(PersistentAdminService.class);
        MockMvc mvc = mvc(service, 30);
        for (String origin : new String[] { null, APP, "https://ouimoon.com.evil.example", "https://evil.example", "null" }) {
            var resume = resume().cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device));
            var trust = admin(post(AdminTrustedDeviceController.PATH));
            var forget = post(AdminTrustedDeviceController.PATH + "/current/revocations").cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device));
            if (origin != null) { resume.header("Origin", origin); trust.header("Origin", origin); forget.header("Origin", origin); }
            mvc.perform(resume).andExpect(status().isForbidden());
            mvc.perform(trust).andExpect(status().isForbidden());
            mvc.perform(forget).andExpect(status().isForbidden());
        }
        verifyNoInteractions(service);
    }

    @Test void noMalformedOrDuplicatedCookieReachesTheService() throws Exception {
        var service = mock(PersistentAdminService.class);
        MockMvc mvc = mvc(service, 30);
        mvc.perform(resume().header("Origin", ORIGIN)).andExpect(status().isUnauthorized());
        mvc.perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, "short")))
                .andExpect(status().isUnauthorized());
        mvc.perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device),
                new Cookie(AdminTrustedDeviceController.COOKIE, "D".repeat(43)))).andExpect(status().isUnauthorized());
        // Extra fields in the body are refused too.
        mvc.perform(post(AdminTrustedDeviceController.PATH + "/resumptions").header("Origin", ORIGIN).contentType(MediaType.APPLICATION_JSON)
                .content("{\"clientInstanceRef\":\"" + client + "\",\"accountId\":\"x\"}")
                .cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void theCookieIsHttpOnlySecureStrictAndLimitedToTheDeviceRoutes() throws Exception {
        var service = mock(PersistentAdminService.class);
        when(service.trustDevice(any(), any(), any(), any())).thenReturn(device.toCharArray());
        mvc(service, 30).perform(admin(post(AdminTrustedDeviceController.PATH)).header("Origin", ORIGIN).header("User-Agent", "Chrome"))
                .andExpect(status().isCreated())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(header().string("Set-Cookie", allOf(containsString(AdminTrustedDeviceController.COOKIE + "=" + device),
                        containsString("HttpOnly"), containsString("Secure"), containsString("SameSite=Strict"),
                        containsString("Path=/api/v1/admin/trusted-devices"), containsString("Max-Age=" + Duration.ofDays(90).toSeconds()),
                        not(containsString("Domain")))))
                .andExpect(content().string(""));
    }

    @Test void aRefusedDeviceErasesTheCookieAndABusyServerKeepsIt() throws Exception {
        var service = mock(PersistentAdminService.class);
        when(service.resume(any(), any())).thenThrow(new AdminException(AdminException.Code.INVALID_ADMIN_SESSION));
        mvc(service, 30).perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device)))
                .andExpect(status().isUnauthorized())
                .andExpect(header().string("Set-Cookie", allOf(containsString(AdminTrustedDeviceController.COOKIE + "="), containsString("Max-Age=0"))));
        var busy = mock(PersistentAdminService.class);
        when(busy.resume(any(), any())).thenThrow(new AdminException(AdminException.Code.SERVICE_UNAVAILABLE));
        mvc(busy, 30).perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device)))
                .andExpect(status().isServiceUnavailable())
                .andExpect(header().doesNotExist("Set-Cookie"));
    }

    @Test void signingOutErasesTheCookieEvenWithoutOne() throws Exception {
        var service = mock(PersistentAdminService.class);
        mvc(service, 30).perform(post(AdminTrustedDeviceController.PATH + "/current/revocations").header("Origin", ORIGIN))
                .andExpect(status().isNoContent())
                .andExpect(header().string("Set-Cookie", containsString("Max-Age=0")));
        verifyNoInteractions(service);
    }

    @Test void repeatedResumptionsFromOneAddressAreLimited() throws Exception {
        var service = mock(PersistentAdminService.class);
        when(service.resume(any(), any())).thenThrow(new AdminException(AdminException.Code.INVALID_ADMIN_SESSION));
        MockMvc mvc = mvc(service, 3);
        for (int i = 0; i < 3; i++) {
            mvc.perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device)))
                    .andExpect(status().isUnauthorized());
        }
        mvc.perform(resume().header("Origin", ORIGIN).cookie(new Cookie(AdminTrustedDeviceController.COOKIE, device)))
                .andExpect(status().isTooManyRequests());
        verify(service, times(3)).resume(any(), any());
    }

    private MockHttpServletRequestBuilder resume() {
        return post(AdminTrustedDeviceController.PATH + "/resumptions").contentType(MediaType.APPLICATION_JSON)
                .content("{\"clientInstanceRef\":\"" + client + "\"}");
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header(AdminAccessController.ADMIN_HEADER, adminToken);
    }
    private static MockMvc mvc(PersistentAdminService service, int limit) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("admin", service);
        var limiter = new AddressLimiter(limit, Duration.ofMinutes(15), Math.max(limit, 300), Duration.ofDays(1), Clock.systemUTC());
        return MockMvcBuilders.standaloneSetup(new AdminTrustedDeviceController(beans.getBeanProvider(PersistentAdminService.class),
                        ORIGIN + "," + APP, "", limiter))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
