package com.waka.mobility.road;

/** Fixed internal codes; never carries a position, an account or a database cause. */
public final class RoadReportException extends RuntimeException {
    /** TOO_FAR_FROM_REPORT: offline, position too old, or more than a kilometre from the place (review of 10 December 2026). */
    public enum Code { INVALID_REQUEST, NOT_FOUND, DRIVER_NOT_ALLOWED, TOO_MANY_REQUESTS, TOO_FAR_FROM_REPORT }
    private final Code code;
    private final long retryAfterSeconds;
    public RoadReportException(Code code) { this(code, 0); }
    /** {@code retryAfterSeconds}: when a refused driver may try again (0 for none). */
    public RoadReportException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = Math.max(0, retryAfterSeconds);
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
