package com.waka.identity.api;

import com.waka.identity.files.CallException;
import com.waka.identity.files.CallRelay;
import com.waka.identity.files.RideCallService;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K112: the routes of a voice call read exactly what they announce and need a session. Who may call is proven on MySQL. */
class RideCallControllerTest {
    private final String phone = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID ride = UUID.randomUUID(), key = UUID.randomUUID(), id = UUID.randomUUID();
    private RideCallService calls;
    private MockMvc mvc;

    @BeforeEach void setup() {
        calls = mock(RideCallService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("calls", calls);
        mvc = MockMvcBuilders.standaloneSetup(new RideCallController(beans.getBeanProvider(RideCallService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }
    private MockHttpServletRequestBuilder signed(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", phone);
    }
    private RideCallService.CallView view(CallRelay.Access relay) {
        return new RideCallService.CallView(id, ride, true, "driver", "Paul", "ringing", null, Instant.EPOCH, null, relay);
    }

    @Test void aCallTakesNoBodyAndNeedsItsKeyAndASession() throws Exception {
        String path = "/api/v1/rides/" + ride + "/calls";
        when(calls.place(any(), eq(phone), eq(ride), eq(key))).thenReturn(view(new CallRelay.Access(List.of("turn:relais.exemple.cm:3478?transport=udp"), "1:a", "b")));
        mvc.perform(signed(post(path)).header("Idempotency-Key", key.toString())).andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.relay.username").value("1:a")).andExpect(jsonPath("$.otherFirstName").value("Paul"));
        mvc.perform(signed(post(path))).andExpect(status().isBadRequest());
        mvc.perform(signed(post(path + "?to=paul")).header("Idempotency-Key", key.toString())).andExpect(status().isBadRequest());
        mvc.perform(signed(post(path)).header("Idempotency-Key", key.toString()).contentType(MediaType.APPLICATION_JSON).content("{\"to\":\"x\"}")).andExpect(status().isBadRequest());
        mvc.perform(post(path).header("X-Waka-Client-Instance", phone).header("Idempotency-Key", key.toString())).andExpect(status().isUnauthorized());
        for (String open : new String[] { "/api/v1/me/call", "/api/v1/calls/" + id, path }) mvc.perform(get(open).header("X-Waka-Client-Instance", phone)).andExpect(status().isUnauthorized());
        for (String step : new String[] { "answers", "ends" }) mvc.perform(post("/api/v1/calls/" + id + "/" + step).header("X-Waka-Client-Instance", phone)).andExpect(status().isUnauthorized());
    }

    @Test void eachRefusalHasItsCode() throws Exception {
        Object[][] all = {{CallException.Code.NOT_FOUND, 404, "RESOURCE_NOT_FOUND"}, {CallException.Code.CALL_CLOSED, 409, "CALL_CLOSED"}, {CallException.Code.CALL_BUSY, 409, "CALL_BUSY"},
                {CallException.Code.CALL_TOO_SOON, 429, "CALL_TOO_SOON"}, {CallException.Code.CALLS_USED_UP, 409, "CALLS_USED_UP"}, {CallException.Code.CALLS_OFF, 503, "CALLS_OFF"}};
        for (Object[] one : all) {
            doThrow(new CallException((CallException.Code) one[0])).when(calls).place(any(), anyString(), any(), any());
            mvc.perform(signed(post("/api/v1/rides/" + ride + "/calls")).header("Idempotency-Key", key.toString())).andExpect(status().is((Integer) one[1]))
                    .andExpect(content().string(org.hamcrest.Matchers.containsString((String) one[2])));
        }
    }

    @Test void aDescriptionIsExactlyOneField() throws Exception {
        String path = "/api/v1/calls/" + id + "/descriptions";
        when(calls.describe(any(), eq(phone), eq(id), eq("v=0\r\n"))).thenReturn(view(null));
        mvc.perform(signed(post(path)).contentType(MediaType.APPLICATION_JSON).content("{\"description\":\"v=0\\r\\n\"}")).andExpect(status().isOk())
                .andExpect(jsonPath("$.relay").isEmpty());
        for (String body : new String[] { "{}", "{\"description\":1}", "{\"description\":\"v=0\",\"to\":\"x\"}", "[\"v=0\"]", "{\"description\":\"v=0\"} x" }) {
            mvc.perform(signed(post(path)).contentType(MediaType.APPLICATION_JSON).content(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(signed(post(path)).contentType(MediaType.APPLICATION_JSON).content("{\"description\":\"" + "a".repeat(17_000) + "\"}")).andExpect(status().is(413));
        mvc.perform(signed(post(path)).contentType("text/plain").content("v=0")).andExpect(status().isUnsupportedMediaType());
        verify(calls, times(1)).describe(any(), anyString(), any(), anyString());
    }

    @Test void answerEndAndNowReadNothing() throws Exception {
        when(calls.now(any(), eq(phone))).thenReturn(new RideCallService.CallNow(true, null));
        mvc.perform(signed(get("/api/v1/me/call"))).andExpect(status().isOk()).andExpect(jsonPath("$.ready").value(true)).andExpect(jsonPath("$.call").isEmpty());
        for (String step : new String[] { "answers", "ends" }) {
            mvc.perform(signed(post("/api/v1/calls/" + id + "/" + step)).contentType(MediaType.APPLICATION_JSON).content("{\"x\":1}")).andExpect(status().isBadRequest());
        }
        mvc.perform(signed(get("/api/v1/calls/pas-un-id"))).andExpect(status().isBadRequest());
    }
}
