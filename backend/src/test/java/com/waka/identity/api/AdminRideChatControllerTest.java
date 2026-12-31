package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.files.RideCallService;
import com.waka.identity.files.RideChatReview;
import com.waka.identity.files.RideChatService;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * « Écran de lecture » (founder, 9 December 2026): both proofs are needed, the refusals keep their codes, and a photo is
 * served only as a sandboxed JPEG. Who may read, and the audit journal, are proven on MySQL.
 */
class AdminRideChatControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID incident = UUID.randomUUID(), message = UUID.randomUUID();
    private RideChatReview review;
    private MockMvc mvc;

    @BeforeEach void setup() {
        review = mock(RideChatReview.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("review", review);
        mvc = MockMvcBuilders.standaloneSetup(new AdminRideChatController(beans.getBeanProvider(RideChatReview.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theMessagesNeedBothProofsAndRefusalsKeepTheirCodes() throws Exception {
        String path = "/api/v1/admin/incidents/" + incident + "/ride-messages";
        when(review.messages(any(), eq(client), any(), eq(incident)))
                .thenReturn(List.of(new RideChatReview.ReviewMessage(message, "driver", "text", "J'arrive", Instant.EPOCH)));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].by").value("driver")).andExpect(jsonPath("$[0].text").value("J'arrive"));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/incidents/pas-un-id/ride-messages").header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isBadRequest());
        UUID other = UUID.randomUUID();
        when(review.messages(any(), eq(client), any(), eq(other))).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        mvc.perform(get("/api/v1/admin/incidents/" + other + "/ride-messages").header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isForbidden());
        UUID missing = UUID.randomUUID();
        when(review.messages(any(), eq(client), any(), eq(missing))).thenThrow(new AdminException(AdminException.Code.NOT_FOUND));
        mvc.perform(get("/api/v1/admin/incidents/" + missing + "/ride-messages").header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isNotFound());
        verify(review, times(1)).messages(any(), eq(client), any(), eq(incident));
    }

    @Test void theCallsNeedBothProofsToo() throws Exception {
        String path = "/api/v1/admin/incidents/" + incident + "/ride-calls";
        when(review.calls(any(), eq(client), any(), eq(incident)))
                .thenReturn(List.of(new RideCallService.PastCall(Instant.EPOCH, "client", "hung_up", 42)));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].by").value("client")).andExpect(jsonPath("$[0].outcome").value("hung_up"))
                .andExpect(jsonPath("$[0].seconds").value(42)).andExpect(jsonPath("$[0].length()").value(4));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        when(review.calls(any(), eq(client), any(), eq(incident))).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        mvc.perform(get(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken))
                .andExpect(status().isForbidden());
    }

    @Test void aPhotoIsServedOnlyAsASandboxedJpeg() throws Exception {
        when(review.photo(any(), eq(client), any(), eq(incident), eq(message)))
                .thenReturn(new RideChatService.Photo(new byte[] { (byte) 0xFF, (byte) 0xD8 }));
        mvc.perform(get("/api/v1/admin/incidents/" + incident + "/ride-messages/" + message + "/photo").header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isOk())
                .andExpect(header().string("Content-Type", "image/jpeg")).andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", "default-src 'none'; sandbox"))
                .andExpect(header().string("Cache-Control", "no-store"));
    }
}
