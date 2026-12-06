package com.waka.identity.api;

import com.waka.identity.admin.AdminActiveByCity;
import com.waka.identity.files.FileException;
import com.waka.identity.files.IdentityVideoService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * HTTP boundary of the identity video (security points 1, 2, 12): refusals before the service, private serving.
 * Storage, quota, isolation and erasure are covered by the opt-in MySQL test.
 */
class IdentityVideoControllerTest {
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);
    private final UUID video = UUID.randomUUID();
    private final byte[] body = { 0, 0, 0, 24, 'f', 't', 'y', 'p' };

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(upload("video/mp4")).andExpect(status().isServiceUnavailable());
        mvc.perform(admin(get("/api/v1/admin/identity-videos"))).andExpect(status().isServiceUnavailable());
        mvc.perform(get("/api/v1/identity-video")).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/identity-videos").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
    }

    @Test void boundaryRefusalsHappenBeforeTheService() throws Exception {
        var service = mock(IdentityVideoService.class);
        MockMvc mvc = mvc(service);
        mvc.perform(upload("image/jpeg")).andExpect(status().isUnsupportedMediaType());
        mvc.perform(upload("application/octet-stream")).andExpect(status().isUnsupportedMediaType());
        mvc.perform(upload("video/x-msvideo")).andExpect(status().isUnsupportedMediaType());
        mvc.perform(upload("video/mp4").header("Content-Encoding", "gzip")).andExpect(status().isUnsupportedMediaType());
        mvc.perform(upload("video/mp4").queryParam("accountId", UUID.randomUUID().toString())).andExpect(status().isBadRequest());
        mvc.perform(post("/api/v1/identity-video").contentType("video/mp4").content(body).header(IdentityVideoController.CONSENT, "identity-video-v1")
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)).andExpect(status().isBadRequest());
        mvc.perform(upload("video/mp4").header(IdentityVideoController.CONSENT, "x".repeat(65))).andExpect(status().isBadRequest());
        mvc.perform(upload("video/mp4").content(new byte[10 * 1024 * 1024 + 1])).andExpect(status().isPayloadTooLarge());
        mvc.perform(admin(get("/api/v1/admin/identity-videos/not-a-uuid/content"))).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/identity-videos")).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/identity-videos")).queryParam("accountId", UUID.randomUUID().toString())).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/identity-videos/" + video + "/content")).queryParam("as", "owner")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/identity-video").queryParam("accountId", UUID.randomUUID().toString())
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)).andExpect(status().isBadRequest());
        mvc.perform(decision("accept", "").queryParam("reasonCode", "CARD_UNREADABLE")).andExpect(status().isBadRequest());
        mvc.perform(admin(post("/api/v1/admin/identity-videos/" + video + "/decisions")).contentType("application/json")
                .header("Idempotency-Key", UUID.randomUUID().toString())
                .content("{\"action\":\"accept\",\"reasonCode\":\"\",\"accountId\":\"x\"}")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/admin/identity-videos").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", "short")).andExpect(status().isUnauthorized());
        verifyNoInteractions(service);
    }

    /** Security review of 7 December (point 4): an unknown caller, or one over the limit, never has the video read. */
    @Test void theSessionAndTheQuotaComeBeforeTheVideoIsRead() throws Exception {
        var service = mock(IdentityVideoService.class);
        doThrow(new com.waka.identity.session.SessionException(com.waka.identity.session.SessionException.Code.INVALID_SESSION))
                .doThrow(new FileException(FileException.Code.TOO_MANY_ATTEMPTS))
                .when(service).admit(any(), eq(client), any(UUID.class));
        MockMvc mvc = mvc(service);
        mvc.perform(upload("video/webm").content(new byte[10 * 1024 * 1024])).andExpect(status().isUnauthorized());
        mvc.perform(upload("video/webm")).andExpect(status().isTooManyRequests());
        verify(service, times(2)).admit(any(), eq(client), any(UUID.class));
        verify(service, never()).upload(any(), any(), any(), any(), any(), any());
    }

    @Test void sentVideoAnswersCreatedThenReplayAndRefusalsAreSafe() throws Exception {
        var service = mock(IdentityVideoService.class);
        var sent = new IdentityVideoService.Status("received", video, null, null, Instant.EPOCH, null, 4, false);
        var replay = new IdentityVideoService.Status("received", video, null, null, Instant.EPOCH, null, 4, true);
        when(service.upload(any(), eq(client), any(UUID.class), eq("identity-video-v1"), eq("video/webm"), any()))
                .thenReturn(sent).thenReturn(replay)
                .thenThrow(new FileException(FileException.Code.INVALID_FILE))
                .thenThrow(new FileException(FileException.Code.TOO_MANY_ATTEMPTS))
                .thenThrow(new FileException(FileException.Code.ALREADY_VERIFIED));
        when(service.upload(any(), eq(client), any(UUID.class), eq(null), eq("video/webm"), any()))
                .thenThrow(new FileException(FileException.Code.CONSENT_REQUIRED));
        MockMvc mvc = mvc(service);
        mvc.perform(upload("video/webm")).andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.state").value("received"));
        mvc.perform(upload("video/webm")).andExpect(status().isOk());
        mvc.perform(upload("video/webm")).andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("FILE_REJECTED"));
        mvc.perform(upload("video/webm")).andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_ATTEMPTS"));
        mvc.perform(upload("video/webm")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ALREADY_VERIFIED"));
        mvc.perform(post("/api/v1/identity-video").contentType("video/webm").content(body)
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", UUID.randomUUID().toString()))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("CONSENT_REQUIRED"));
    }

    @Test void examinersWatchPrivatelyAndRefusalsDoNotLeak() throws Exception {
        var service = mock(IdentityVideoService.class);
        when(service.examinationContent(any(), eq(client), any(), eq(video)))
                .thenReturn(new IdentityVideoService.Content("webm", body))
                .thenThrow(new FileException(FileException.Code.NOT_FOUND))
                .thenThrow(new FileException(FileException.Code.NOT_AUTHORIZED));
        when(service.decide(any(), eq(client), any(), eq(video), any(UUID.class), eq("refuse"), eq(null)))
                .thenThrow(new FileException(FileException.Code.INVALID_REQUEST));
        when(service.decide(any(), eq(client), any(), eq(video), any(UUID.class), eq("accept"), eq(null)))
                .thenThrow(new FileException(FileException.Code.ALREADY_DECIDED));
        MockMvc mvc = mvc(service);
        mvc.perform(admin(get("/api/v1/admin/identity-videos/" + video + "/content"))).andExpect(status().isOk())
                .andExpect(header().string("Content-Type", "video/webm"))
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", "default-src 'none'; sandbox"))
                .andExpect(content().bytes(body));
        mvc.perform(admin(get("/api/v1/admin/identity-videos/" + video + "/content"))).andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        mvc.perform(admin(get("/api/v1/admin/identity-videos/" + video + "/content"))).andExpect(status().isForbidden());
        mvc.perform(decision("refuse", "")).andExpect(status().isBadRequest());
        mvc.perform(decision("accept", "")).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ALREADY_DECIDED"));
    }

    @Test void citiesRouteFailsClosedWithoutItsService() throws Exception {
        var beans = new DefaultListableBeanFactory();
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new AdminCitiesController(beans.getBeanProvider(AdminActiveByCity.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
        mvc.perform(admin(get("/api/v1/admin/statistics/cities"))).andExpect(status().isServiceUnavailable());
        mvc.perform(get("/api/v1/admin/statistics/cities")).andExpect(status().isUnauthorized());
        mvc.perform(admin(get("/api/v1/admin/statistics/cities")).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(admin(get("/api/v1/admin/statistics/cities")).queryParam("city", "YAOUNDE")).andExpect(status().isBadRequest());
    }

    private MockHttpServletRequestBuilder upload(String type) {
        return post("/api/v1/identity-video").contentType(type).content(body)
                .header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", UUID.randomUUID().toString()).header(IdentityVideoController.CONSENT, "identity-video-v1");
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder decision(String action, String reason) {
        return admin(post("/api/v1/admin/identity-videos/" + video + "/decisions")).contentType("application/json")
                .header("Idempotency-Key", UUID.randomUUID().toString())
                .content("{\"action\":\"" + action + "\",\"reasonCode\":\"" + reason + "\"}");
    }
    private static MockMvc mvc(IdentityVideoService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("videos", service);
        return MockMvcBuilders.standaloneSetup(new IdentityVideoController(beans.getBeanProvider(IdentityVideoService.class)))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
