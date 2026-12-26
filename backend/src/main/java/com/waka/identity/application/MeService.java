package com.waka.identity.application;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Predicate;

/** Minimal account view derived from one authenticated session transaction. */
public final class MeService {
    private final PersistentSessionService sessions;
    private final Predicate<UUID> examiners;

    public MeService(PersistentSessionService sessions) { this(sessions, account -> false); }

    /** {@code examiners}: the accounts of Google Play's examiner (founder, 25 December 2026). */
    public MeService(PersistentSessionService sessions, Predicate<UUID> examiners) {
        this.sessions = Objects.requireNonNull(sessions);
        this.examiners = Objects.requireNonNull(examiners);
    }

    public MeView read(char[] token, String client) {
        var session = sessions.withAuthenticatedRead(token, client, read -> read);
        // CLIENT is the base right of an ACTIVE account, not a D02 grant or driver admission.
        return new MeView(session.accountId(), session.sessionId(), session.absoluteExpiresAt(),
                session.idleExpiresAt(), "ACTIVE", List.of("CLIENT"), session.serverTime(),
                examiners.test(session.accountId()) ? true : null);
    }

    @Override public String toString() { return "MeService[REDACTED]"; }

    /**
     * {@code examiner}: true for an examiner's account, whose app then shows a simulated ride. Absent for everybody else: an
     * app installed before 26 December 2026 refuses an answer with a field it does not know.
     */
    public record MeView(UUID accountId, UUID sessionId, Instant absoluteExpiresAt,
            Instant idleExpiresAt, String accountState, List<String> roles, Instant serverTime,
            @JsonInclude(JsonInclude.Include.NON_NULL) Boolean examiner) { }
}
