package com.waka.identity.api;

import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

/** Internal safe code selector; user-supplied values are never exposed. */
public final class ProfileHttpException extends ResponseStatusException {
    /** 30 days: the longest window of any limit (payment disputes, E5), and the bound of a Retry-After this server sends. */
    static final long MAX_RETRY_AFTER = 2_592_000;
    private final String code;
    private final long retryAfterSeconds;

    public ProfileHttpException(HttpStatus status, String code) { this(status, code, 0); }

    /**
     * A refusal that tells when to try again: {@code retryAfterSeconds} (0 for none) becomes a Retry-After header in
     * whole seconds, at least 1, on a 429 only (simulation of 5 December 2026, E8: the app shows « réessaie dans N minutes »).
     */
    public ProfileHttpException(HttpStatus status, String code, long retryAfterSeconds) {
        super(status);
        this.code = code;
        this.retryAfterSeconds = status == HttpStatus.TOO_MANY_REQUESTS && retryAfterSeconds > 0
                ? Math.min(MAX_RETRY_AFTER, retryAfterSeconds) : 0;
    }

    public String code() { return code; }

    /** 0 when no Retry-After is sent. */
    public long retryAfterSeconds() { return retryAfterSeconds; }

    @Override public HttpHeaders getHeaders() {
        if (retryAfterSeconds == 0) return HttpHeaders.EMPTY;
        HttpHeaders headers = new HttpHeaders();
        headers.set(HttpHeaders.RETRY_AFTER, Long.toString(retryAfterSeconds));
        return headers;
    }
}
