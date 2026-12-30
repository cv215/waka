package com.waka.identity.files;

/**
 * E6, media library: fixed internal codes; never carries a file name, a path, file content or a database cause.
 * {@link #retryAfterSeconds()} is set only on TOO_MANY_REQUESTS: the seconds until the next Douala day.
 */
public final class MediaException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_AUTHORIZED, INVALID_ADMIN_SESSION, NOT_FOUND, POST_NOT_ALLOWED,
        UNSUPPORTED_MEDIA, MEDIA_TOO_LARGE, IMAGE_TOO_BIG, TOO_MANY_REQUESTS, MEDIA_LIBRARY_FULL, IDEMPOTENCY_KEY_REUSED,
        SERVICE_UNAVAILABLE }
    private final Code code;
    private final long retryAfterSeconds;

    public MediaException(Code code) { this(code, 0); }
    public MediaException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = code == Code.TOO_MANY_REQUESTS ? Math.max(0, retryAfterSeconds) : 0;
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
