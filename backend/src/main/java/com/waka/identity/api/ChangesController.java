package com.waka.identity.api;

import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import com.waka.identity.session.SessionException;
import com.waka.notifications.ScreenSignals;
import jakarta.annotation.PreDestroy;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.context.request.async.DeferredResult;
import org.springframework.web.server.ResponseStatusException;

/**
 * Founder, 15 December 2026 (« Oui, après l'installation »): a phone asks once and is answered when something of its own
 * account changes, instead of reading its screens every four seconds. The answer names the parts of the screen to read
 * again through their usual routes, and nothing else.
 * <p>The session is checked when the question arrives, again before something is told later, and at the next question, 25
 * seconds later at most. No thread and no database connection waits with the phone.
 */
@RestController
public final class ChangesController {
    /** What a phone hears: the mark to come back with, and {@code rides}, {@code proposals} and/or {@code calls} (none: nothing changed). */
    public record Changes(String next, List<String> parts) { }
    /** All the places are taken: the phone reads its screens by itself meanwhile. */
    private static final int COME_BACK_SECONDS = 30;
    private final ObjectProvider<PersistentSessionService> sessions;
    private final ObjectProvider<ScreenSignals> signals;
    private final Executor answers;

    /** Two threads check the sessions before answering: a change never makes the person who made it wait. */
    @Autowired
    public ChangesController(ObjectProvider<PersistentSessionService> sessions, ObjectProvider<ScreenSignals> signals) {
        this(sessions, signals, Executors.newFixedThreadPool(2, work -> {
            Thread thread = new Thread(work, "screen-changes");
            thread.setDaemon(true);
            return thread;
        }));
    }
    ChangesController(ObjectProvider<PersistentSessionService> sessions, ObjectProvider<ScreenSignals> signals, Executor answers) {
        this.sessions = sessions;
        this.signals = signals;
        this.answers = answers;
    }

    /** Body {since}: empty the first time, then the {@code next} of the answer before. */
    @PostMapping(path = "/api/v1/me/changes", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public DeferredResult<ResponseEntity<Changes>> changes(HttpServletRequest request) throws IOException {
        String since = LoginRequestReader.body(request, Set.of("since")).get("since");
        if (!since.isEmpty() && !ScreenSignals.isMark(since)) throw LoginRequestReader.invalid();
        ScreenSignals hub = there(signals);
        PersistentSessionService people = there(sessions);
        AuthenticatedSession session = signedIn(people, request);
        // Nothing within the time: the same mark, so a change arriving at that very moment is told at the next question.
        var answer = new DeferredResult<ResponseEntity<Changes>>(ScreenSignals.HOLD.toMillis(), () -> ok(new Changes(since, List.of())));
        ScreenSignals.Line line;
        // Answered at once: on this phone's own thread, its session has just been checked. Later: by the few threads of
        // everybody, with the session checked again. Nobody asking over and over delays the news of the others.
        try {
            line = hub.listen(session.accountId(), since.isEmpty() ? null : since, news -> answer.setResult(ok(changes(news))),
                    news -> answers.execute(() -> tell(people, session, news, answer)));
        } catch (ScreenSignals.Full full) {
            throw new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "TOO_MANY_LISTENING", COME_BACK_SECONDS);
        }
        // Answered, out of time or gone: the place is given back.
        if (line != null) answer.onCompletion(line::leave);
        return answer;
    }

    private static void tell(PersistentSessionService people, AuthenticatedSession session, ScreenSignals.News news,
            DeferredResult<ResponseEntity<Changes>> answer) {
        try {
            if (people.stillOpen(session)) answer.setResult(ok(changes(news)));
            else answer.setErrorResult(new ResponseStatusException(HttpStatus.UNAUTHORIZED));
        } catch (RuntimeException unavailable) {
            answer.setErrorResult(new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE));
        }
    }
    private static Changes changes(ScreenSignals.News news) {
        return new Changes(news.next(), news.parts().stream().sorted().map(part -> part.name().toLowerCase(Locale.ROOT)).toList());
    }
    private static AuthenticatedSession signedIn(PersistentSessionService people, HttpServletRequest request) {
        char[] token = MeRequestReader.bearer(request);
        try {
            return people.withAuthenticatedGlance(token, MeRequestReader.client(request), session -> session);
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } finally { Arrays.fill(token, '\0'); }
    }
    private static ResponseEntity<Changes> ok(Changes changes) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(changes);
    }
    private static <T> T there(ObjectProvider<T> provider) {
        T found = provider.getIfAvailable();
        if (found == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return found;
    }

    @PreDestroy void stop() { if (answers instanceof ExecutorService own) own.shutdownNow(); }
}
