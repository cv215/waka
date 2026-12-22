package com.waka.mobility.voyage;

/** Fixed internal codes; never a place, a price list or another driver's identifier. */
public final class VoyageException extends RuntimeException {
    public enum Code { INVALID_REQUEST, DRIVER_NOT_ALLOWED, TOO_MANY_SEATS, NOT_FOUND, OWN_VOYAGE, DEPARTED,
        NOT_ENOUGH_SEATS, ALREADY_BOARDED, WRONG_CODE, NOT_PAID, BOARDING_LOCKED, TOO_EARLY, NOT_ON_ROAD,
        IDEMPOTENCY_KEY_REUSED, SERVICE_UNAVAILABLE,
        // Founder, 22 December 2026: the times calculated from the places chosen.
        UNKNOWN_PLACE, ROUTE_UNAVAILABLE, NO_ROAD, RATE_LIMITED,
        // Audit of 21 December 2026 (K80): seats held without paying, and an absence the server cannot prove.
        UNPAID_WAITING, UNPAID_PAUSE, ABSENCE_NOT_PROVEN,
        // Founder, 22 December 2026: a phone number, a link or an e-mail address in a meeting place.
        CONTACT_BLOCKED }
    private final Code code;
    private final long retryAfterSeconds;
    public VoyageException(Code code) { this(code, 0); }
    /** {@code retryAfterSeconds}: when the same request may be tried again, 0 when nothing says it. */
    public VoyageException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = Math.max(0, retryAfterSeconds);
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
