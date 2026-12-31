package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.TeamChat;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.hasSize;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * K114 (founder, 31 December 2026): the messages of the team. Each route reads exactly its fields, needs both sessions, says
 * no account and is never kept by a cache. Who reaches which conversation is proven on MySQL (TeamChatMySqlVerificationTest).
 */
class TeamChatControllerTest {
    private static final String ROOT = "/api/v1/admin/team-chat";
    private final String client = UUID.randomUUID().toString(), token = "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID id = UUID.randomUUID(), message = UUID.randomUUID(), key = UUID.randomUUID();
    private final Instant at = Instant.parse("2026-12-31T16:30:00.123456Z");
    private final TeamChat.MessageView text = new TeamChat.MessageView(message, 12, "Amina", "Marketing", false, "text", "Bonjour", null, null, at, null, true, false);
    private final TeamChat.MessageView photo = new TeamChat.MessageView(message, 13, "Fondateur", null, true, "photo", null, 1200, 800, at, null, true, false);
    private TeamChat service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(TeamChat.class);
        mvc = mvc(service);
    }
    private static MockMvc mvc(TeamChat service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("teamChat", service);
        return MockMvcBuilders.standaloneSetup(new TeamChatController(beans.getBeanProvider(TeamChat.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private MockHttpServletRequestBuilder agent(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder json(String path, String body) { return agent(post(path)).contentType(MediaType.APPLICATION_JSON).content(body); }
    private MockHttpServletRequestBuilder send(String body) { return json(ROOT + "/" + id + "/messages", body).header("Idempotency-Key", key); }
    private MockHttpServletRequestBuilder picture(MediaType type, byte[] body) {
        return agent(post(ROOT + "/" + id + "/pictures")).contentType(type).content(body).header("Idempotency-Key", key);
    }

    @Test void theListAndTheMessagesGiveExactlyTheirFields() throws Exception {
        when(service.home(any(), eq(client), any())).thenReturn(new TeamChat.Home(List.of(new TeamChat.ConversationView(id, "team", "Toute l’équipe", null,
                List.of(new TeamChat.PersonView("Amina", "Marketing", true)), 2, new TeamChat.LastView("text", "Bonjour", "Amina", false, at))), true));
        mvc.perform(agent(get(ROOT))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.*", hasSize(2)))
                .andExpect(jsonPath("$.removesAny").value(true)).andExpect(jsonPath("$.conversations[0].*", hasSize(7)))
                .andExpect(jsonPath("$.conversations[0].people[0].*", hasSize(3))).andExpect(jsonPath("$.conversations[0].last.at").value("2026-12-31T16:30:00.123456Z"));
        assertEquals(List.of("name", "post", "you"), names(TeamChat.PersonView.class), "neither an account nor an address");
        assertEquals(List.of("id", "seq", "by", "post", "mine", "kind", "text", "width", "height", "at", "removedBy", "removable", "idempotentReplay"), names(TeamChat.MessageView.class));
        when(service.unread(any(), eq(client), any())).thenReturn(new TeamChat.Unread(4));
        mvc.perform(agent(get(ROOT + "/unread"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.count").value(4));
        when(service.messages(any(), eq(client), any(), eq(id), isNull(), isNull())).thenReturn(new TeamChat.MessagesView("12-2-0", List.of(text), true));
        mvc.perform(agent(get(ROOT + "/" + id + "/messages"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(3))).andExpect(jsonPath("$.stamp").value("12-2-0")).andExpect(jsonPath("$.messages[0].text").value("Bonjour"));
        mvc.perform(agent(get(ROOT + "/" + id + "/messages?known=12-2-0"))).andExpect(status().isNoContent()).andExpect(header().string("Cache-Control", "no-store"));
        verify(service).messages(any(), eq(client), any(), eq(id), isNull(), eq("12-2-0"));
        when(service.messages(any(), eq(client), any(), eq(id), eq(12L), isNull())).thenReturn(new TeamChat.MessagesView("12-2-0", List.of(), false));
        mvc.perform(agent(get(ROOT + "/" + id + "/messages?before=12"))).andExpect(status().isOk());
        for (String path : List.of("?account=" + id, "/unread?account=" + id, "/" + id + "/messages?before=0", "/" + id + "/messages?before=-1", "/" + id + "/messages?before=1&known=1-1-1",
                "/" + id + "/messages?known=x", "/" + id + "/messages?before=12345678901234567890", "/autre/messages", "/" + id.toString().toUpperCase(java.util.Locale.ROOT) + "x/messages")) {
            mvc.perform(agent(get(ROOT + path))).andExpect(status().isBadRequest());
        }
    }

    @Test void aMessageIsItsTextAndNothingElse() throws Exception {
        when(service.send(any(), eq(client), any(), eq(id), eq(key), eq("Bonjour \"toi\" <b>"))).thenReturn(text);
        mvc.perform(send("{\"text\":\"Bonjour \\\"toi\\\" <b>\"}")).andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.id").value(message.toString())).andExpect(jsonPath("$.by").value("Amina"));
        String longest = "\\u00e9".repeat(TeamChat.MAX_TEXT);
        when(service.send(any(), any(), any(), any(), any(), eq("é".repeat(TeamChat.MAX_TEXT)))).thenReturn(text);
        mvc.perform(send("{\"text\":\"" + longest + "\"}")).andExpect(status().isCreated());
        for (String body : List.of("", "{}", "[]", "{\"text\":12}", "{\"text\":null}", "{\"text\":\"a\",\"author\":\"" + id + "\"}", "{\"text\":\"a\",\"text\":\"b\"}"))
            mvc.perform(send(body)).andExpect(status().isBadRequest());
        mvc.perform(send("{\"text\":\"" + "a".repeat(27_000) + "\"}")).andExpect(status().is4xxClientError());
        mvc.perform(json(ROOT + "/" + id + "/messages", "{\"text\":\"a\"}")).andExpect(status().isBadRequest());
        mvc.perform(json(ROOT + "/" + id + "/messages", "{\"text\":\"a\"}").header("Idempotency-Key", "1")).andExpect(status().isBadRequest());
        mvc.perform(agent(post(ROOT + "/" + id + "/messages")).contentType(MediaType.APPLICATION_FORM_URLENCODED).content("text=a").header("Idempotency-Key", key))
                .andExpect(status().isUnsupportedMediaType());
        verify(service, times(2)).send(any(), any(), any(), any(), any(), any());
    }

    @Test void aPictureIsSentRawAndGivenBackWhereNothingCanRun() throws Exception {
        byte[] body = { (byte) 0xFF, (byte) 0xD8, 1, 2, 3 };
        when(service.sendPicture(any(), eq(client), any(), eq(id), eq(key), eq("image/jpeg"), any())).thenReturn(photo);
        mvc.perform(picture(MediaType.IMAGE_JPEG, body)).andExpect(status().isCreated()).andExpect(jsonPath("$.width").value(1200));
        for (MediaType wrong : List.of(MediaType.IMAGE_GIF, MediaType.valueOf("image/svg+xml"), MediaType.TEXT_HTML, MediaType.APPLICATION_OCTET_STREAM))
            mvc.perform(picture(wrong, body)).andExpect(status().isUnsupportedMediaType());
        mvc.perform(picture(MediaType.IMAGE_JPEG, new byte[10 * 1024 * 1024 + 1])).andExpect(status().is4xxClientError());
        verify(service, times(1)).sendPicture(any(), any(), any(), any(), any(), any(), any());
        when(service.picture(any(), eq(client), any(), eq(id), eq(message))).thenReturn(new TeamChat.Picture(body));
        mvc.perform(agent(get(ROOT + "/" + id + "/messages/" + message + "/picture"))).andExpect(status().isOk()).andExpect(content().contentType(MediaType.IMAGE_JPEG))
                .andExpect(content().bytes(body)).andExpect(header().string("Cache-Control", "no-store")).andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", containsString("sandbox")));
    }

    @Test void readingAndTakingBack() throws Exception {
        mvc.perform(json(ROOT + "/" + id + "/reads", "{\"upTo\":\"12\"}")).andExpect(status().isNoContent());
        verify(service).read(any(), eq(client), any(), eq(id), eq(12L));
        for (String body : List.of("{}", "{\"upTo\":12}", "{\"upTo\":\"0\"}", "{\"upTo\":\"-3\"}", "{\"upTo\":\"tout\"}", "{\"upTo\":\"9999999999999999999\"}", "{\"upTo\":\"1\",\"account\":\"" + id + "\"}"))
            mvc.perform(json(ROOT + "/" + id + "/reads", body)).andExpect(status().isBadRequest());
        when(service.remove(any(), eq(client), any(), eq(id), eq(message))).thenReturn(text);
        mvc.perform(agent(post(ROOT + "/" + id + "/messages/" + message + "/removals"))).andExpect(status().isOk());
        mvc.perform(json(ROOT + "/" + id + "/messages/" + message + "/removals", "{\"author\":\"" + id + "\"}")).andExpect(status().isBadRequest());
        mvc.perform(agent(post(ROOT + "/" + id + "/messages/" + message + "/removals?by=" + id))).andExpect(status().isBadRequest());
        verify(service, times(1)).remove(any(), any(), any(), any(), any());
    }

    @Test void aRefusalSaysWhyAndNothingMore() throws Exception {
        for (var refusal : List.of(java.util.Map.entry(AdminException.Code.NOT_FOUND, 404), java.util.Map.entry(AdminException.Code.NOT_AUTHORIZED, 403),
                java.util.Map.entry(AdminException.Code.TOO_MANY_REQUESTS, 429), java.util.Map.entry(AdminException.Code.IDEMPOTENCY_KEY_REUSED, 409),
                java.util.Map.entry(AdminException.Code.INVALID_REQUEST, 400), java.util.Map.entry(AdminException.Code.SERVICE_UNAVAILABLE, 503))) {
            doThrow(new AdminException(refusal.getKey())).when(service).send(any(), any(), any(), any(), any(), any());
            mvc.perform(send("{\"text\":\"Bonjour\"}")).andExpect(status().is(refusal.getValue())).andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
        }
        mvc.perform(get(ROOT)).andExpect(status().isUnauthorized());
        mvc.perform(get(ROOT).header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)).andExpect(status().is4xxClientError());
        mvc(null).perform(agent(get(ROOT))).andExpect(status().isServiceUnavailable());
    }

    private static List<String> names(Class<?> record) { return Arrays.stream(record.getRecordComponents()).map(java.lang.reflect.RecordComponent::getName).toList(); }
}
