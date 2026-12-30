package com.waka.identity.api;

import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import com.waka.identity.session.SessionException;
import com.waka.notifications.ScreenSignals;
import com.waka.notifications.ScreenSignals.Part;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.UUID;
import java.util.function.Function;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockAsyncContext;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 15 December 2026: {@code POST /api/v1/me/changes} keeps one question of a phone open until something of its own
 * account changes. The answer names the parts of the screen to read again, and nothing else.
 */
class ChangesControllerTest {
    private static final String ROUTE = "/api/v1/me/changes";
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID aline = UUID.randomUUID(), paul = UUID.randomUUID();
    private final ScreenSignals signals = new ScreenSignals();
    private PersistentSessionService sessions;
    private MockMvc mvc;

    @BeforeEach void setup() {
        sessions = mock(PersistentSessionService.class);
        signedIn(aline);
        when(sessions.stillOpen(any())).thenReturn(true);
        mvc = mvc(sessions, signals);
    }
    private static MockMvc mvc(PersistentSessionService sessions, ScreenSignals signals) { return mvc(sessions, signals, Runnable::run); }
    private static MockMvc mvc(PersistentSessionService sessions, ScreenSignals signals, java.util.concurrent.Executor answers) {
        var beans = new DefaultListableBeanFactory();
        if (sessions != null) beans.registerSingleton("sessions", sessions);
        if (signals != null) beans.registerSingleton("signals", signals);
        return MockMvcBuilders.standaloneSetup(new ChangesController(beans.getBeanProvider(PersistentSessionService.class),
                beans.getBeanProvider(ScreenSignals.class), answers)).setControllerAdvice(new ApiExceptionHandler()).build();
    }
    private void signedIn(UUID account) {
        Instant now = Instant.parse("2026-12-15T21:00:00Z");
        doAnswer(call -> ((Function<AuthenticatedSession, ?>) call.getArgument(2))
                .apply(new AuthenticatedSession(account, UUID.randomUUID(), now.plusSeconds(9000), now.plusSeconds(900), now)))
                .when(sessions).withAuthenticatedGlance(any(), anyString(), any());
    }
    private MockHttpServletRequestBuilder ask(String since) {
        return post(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .contentType(MediaType.APPLICATION_JSON).content("{\"since\":\"" + since + "\"}");
    }
    private static String next(MvcResult answered) throws Exception {
        return answered.getResponse().getContentAsString().replaceAll(".*\"next\":\"([^\"]+)\".*", "$1");
    }
    private String mark() throws Exception { return next(mvc.perform(asyncDispatch(mvc.perform(ask("")).andReturn())).andReturn()); }

    @Test void theFirstQuestionIsAnsweredAtOnce() throws Exception {
        mvc.perform(asyncDispatch(mvc.perform(ask("")).andExpect(request().asyncStarted()).andReturn()))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.next").isString())
                .andExpect(jsonPath("$.parts.length()").value(Part.values().length));
    }

    /**
     * Security review, 16 December 2026: the few threads that tell the news are everybody's. Somebody asking « since the
     * beginning » over and over is answered without them, so he never delays the news of the others.
     */
    @Test void aQuestionAnsweredAtOnceDoesNotUseTheThreadsThatTellTheNews() throws Exception {
        var told = new java.util.ArrayList<Runnable>();
        var busy = mvc(sessions, signals, told::add);
        for (int i = 0; i < 50; i++) busy.perform(asyncDispatch(busy.perform(ask("")).andReturn())).andExpect(status().isOk());
        assertEquals(0, told.size());
        var waiting = busy.perform(ask(mark())).andReturn();
        signals.changed(aline, Part.RIDES);
        assertEquals(1, told.size());
        told.getFirst().run();
        busy.perform(asyncDispatch(waiting)).andExpect(status().isOk()).andExpect(jsonPath("$.parts[0]").value("rides"));
    }

    @Test void theQuestionStaysOpenUntilSomethingOfThisAccountChangesAndTheAnswerNamesNobody() throws Exception {
        var waiting = mvc.perform(ask(mark())).andExpect(request().asyncStarted()).andReturn();
        signals.changed(paul, Part.RIDES);
        assertEquals(1, signals.lines(), "another account's change answers nothing here");
        signals.changed(aline, Part.PROPOSALS);
        String body = mvc.perform(asyncDispatch(waiting)).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store")).andReturn().getResponse().getContentAsString();
        assertTrue(body.matches("\\{\"next\":\"[0-9a-f]{16}\\.[0-9]+\",\"parts\":\\[\"proposals\"]}"), body);
        assertFalse(body.contains(aline.toString()));
    }

    @Test void afterTwentyFiveSecondsNothingChangedAndThePlaceIsGivenBack() throws Exception {
        String mark = mark();
        var waiting = mvc.perform(ask(mark)).andExpect(request().asyncStarted()).andReturn();
        var context = (MockAsyncContext) waiting.getRequest().getAsyncContext();
        assertEquals(ScreenSignals.HOLD.toMillis(), context.getTimeout());
        for (var listener : context.getListeners()) listener.onTimeout(new jakarta.servlet.AsyncEvent(context));
        mvc.perform(asyncDispatch(waiting)).andExpect(status().isOk())
                .andExpect(content().json("{\"next\":\"" + mark + "\",\"parts\":[]}"));
        assertEquals(0, signals.lines());
    }

    @Test void aPhoneThatLeavesGivesItsPlaceBack() throws Exception {
        var waiting = mvc.perform(ask(mark())).andReturn();
        var context = (MockAsyncContext) waiting.getRequest().getAsyncContext();
        assertEquals(1, signals.lines());
        for (var listener : context.getListeners()) listener.onError(new jakarta.servlet.AsyncEvent(context, new java.io.IOException("gone")));
        for (var listener : context.getListeners()) listener.onComplete(new jakarta.servlet.AsyncEvent(context));
        assertEquals(0, signals.lines());
    }

    @Test void aSessionEndedWhileItWaitsHearsNothing() throws Exception {
        var waiting = mvc.perform(ask(mark())).andReturn();
        when(sessions.stillOpen(any())).thenReturn(false);
        signals.changed(aline, Part.RIDES);
        String body = mvc.perform(asyncDispatch(waiting)).andExpect(status().isUnauthorized()).andReturn().getResponse().getContentAsString();
        assertFalse(body.contains("parts"));
    }

    @Test void aServerThatCannotCheckTheSessionSaysSoAndTellsNothing() throws Exception {
        var waiting = mvc.perform(ask(mark())).andReturn();
        when(sessions.stillOpen(any())).thenThrow(new SessionException(SessionException.Code.SERVICE_UNAVAILABLE));
        signals.changed(aline, Part.RIDES);
        mvc.perform(asyncDispatch(waiting)).andExpect(status().isServiceUnavailable());
    }

    @Test void onlyASessionMayListenAndTheAccountIsItsOwn() throws Exception {
        mvc.perform(post(ROUTE).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content("{\"since\":\"\"}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(post(ROUTE).header("Authorization", bearer).contentType(MediaType.APPLICATION_JSON).content("{\"since\":\"\"}"))
                .andExpect(status().isUnauthorized());
        // Neither an account nor anything else can be named.
        mvc.perform(ask("").queryParam("accountId", paul.toString())).andExpect(status().isBadRequest());
        mvc.perform(post(ROUTE).header("Authorization", bearer).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON)
                .content("{\"since\":\"\",\"accountId\":\"" + paul + "\"}")).andExpect(status().isBadRequest());
        verifyNoInteractions(sessions);
        doThrow(new SessionException(SessionException.Code.INVALID_SESSION)).when(sessions).withAuthenticatedGlance(any(), anyString(), any());
        mvc.perform(ask("")).andExpect(status().isUnauthorized());
        assertEquals(0, signals.lines());
    }

    @Test void aWrongMarkIsRefusedBeforeAnyWork() throws Exception {
        for (String wrong : new String[] { "x", "0123456789abcdef", "0123456789abcdef.-1", "' OR 1=1", "0123456789abcdef.12345678901234567890" })
            mvc.perform(ask(wrong)).andExpect(status().isBadRequest());
        verifyNoInteractions(sessions);
    }

    @Test void theFourthQuestionOfAnAccountIsRefusedAndSaysWhenToComeBack() throws Exception {
        String mark = mark();
        for (int i = 0; i < ScreenSignals.LINES_PER_ACCOUNT; i++) mvc.perform(ask(mark)).andExpect(request().asyncStarted());
        mvc.perform(ask(mark)).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "30"))
                .andExpect(jsonPath("$.code").value("TOO_MANY_LISTENING"));
        signedIn(paul);
        mvc.perform(ask(mark())).andExpect(request().asyncStarted());
    }

    @Test void aServerThatDoesNotListenSaysSo() throws Exception {
        mvc(sessions, null).perform(ask("")).andExpect(status().isServiceUnavailable());
        mvc(null, signals).perform(ask("")).andExpect(status().isServiceUnavailable());
    }
}
