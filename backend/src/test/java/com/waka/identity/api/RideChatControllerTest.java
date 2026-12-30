package com.waka.identity.api;

import com.waka.identity.files.FileException;
import com.waka.identity.files.RideChatService;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 9 December 2026: the ride message routes read exactly a text (or an image), need a session and an
 * Idempotency-Key, and serve a photo only as a sandboxed JPEG. Who may read and write is proven on MySQL.
 */
class RideChatControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID ride = UUID.randomUUID(), key = UUID.randomUUID();
    private RideChatService chat;
    private MockMvc mvc;

    @BeforeEach void setup() {
        chat = mock(RideChatService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("chat", chat);
        mvc = MockMvcBuilders.standaloneSetup(new RideChatController(beans.getBeanProvider(RideChatService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private org.springframework.test.web.servlet.ResultActions text(String body) throws Exception {
        return mvc.perform(post("/api/v1/rides/" + ride + "/messages").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", key.toString()).contentType(MediaType.APPLICATION_JSON).content(body));
    }

    @Test void aTextIsExactlyOneFieldAndItsRefusalsHaveTheirCodes() throws Exception {
        when(chat.send(any(), eq(client), eq(ride), eq(key), eq("J'arrive")))
                .thenReturn(new RideChatService.MessageView(UUID.randomUUID(), "client", "text", "J'arrive", Instant.EPOCH, true, false));
        text("{\"text\":\"J'arrive\"}").andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"));
        for (String body : new String[] { "{}", "{\"text\":1}", "{\"text\":\"a\",\"by\":\"driver\"}", "[\"a\"]", "{\"text\":\"a\"} x" }) {
            text(body).andExpect(status().isBadRequest());
        }
        text("{\"text\":\"" + "a".repeat(2100) + "\"}").andExpect(status().is(413));
        when(chat.send(any(), anyString(), any(), any(), eq("Appelle-moi"))).thenThrow(new FileException(FileException.Code.CONTACT_BLOCKED));
        text("{\"text\":\"Appelle-moi\"}").andExpect(status().isUnprocessableContent())
                .andExpect(content().string(org.hamcrest.Matchers.containsString("CONTACT_BLOCKED")));
        mvc.perform(post("/api/v1/rides/" + ride + "/messages").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{\"text\":\"Bonjour\"}")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/rides/" + ride + "/messages").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verify(chat, never()).send(any(), anyString(), any(), any(), eq("Bonjour"));
    }

    @Test void aPhotoIsServedOnlyAsASandboxedJpegAndOnlyAnImageIsSent() throws Exception {
        UUID message = UUID.randomUUID();
        when(chat.photo(any(), eq(client), eq(ride), eq(message))).thenReturn(new RideChatService.Photo(new byte[] { (byte) 0xFF, (byte) 0xD8 }));
        mvc.perform(get("/api/v1/rides/" + ride + "/messages/" + message + "/photo").header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isOk())
                .andExpect(header().string("Content-Type", "image/jpeg")).andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", "default-src 'none'; sandbox"))
                .andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(post("/api/v1/rides/" + ride + "/photos").header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", key.toString()).contentType("text/html").content("<script>")).andExpect(status().isUnsupportedMediaType());
        verify(chat, never()).sendPhoto(any(), anyString(), any(), any(), anyString(), any());
    }
}
