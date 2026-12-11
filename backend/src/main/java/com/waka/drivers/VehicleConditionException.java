package com.waka.drivers;

/** Fixed internal codes of the car's condition (founder, 11 December 2026); never carries an account or a database cause. */
public final class VehicleConditionException extends RuntimeException {
    /**
     * DRIVER_NOT_ALLOWED: no approved driver profile with a declared car. TOO_MANY_DECLARATIONS: five declarations in 24
     * hours. ALREADY_DECIDED: the declaration was decided, or replaced by a newer one. NOT_FOUND: unknown, the agent's own,
     * or its driver is no longer an approved driver. NOT_AUTHORIZED / INVALID_ADMIN_SESSION: the administrative checks.
     */
    public enum Code { INVALID_REQUEST, DRIVER_NOT_ALLOWED, TOO_MANY_DECLARATIONS, NOT_FOUND, ALREADY_DECIDED, IDEMPOTENCY_KEY_REUSED,
        NOT_AUTHORIZED, INVALID_ADMIN_SESSION, SERVICE_UNAVAILABLE }
    private final Code code;
    private final long retryAfterSeconds;
    public VehicleConditionException(Code code) { this(code, 0); }
    /** {@code retryAfterSeconds}: when a refused driver may declare again (0 for none). */
    public VehicleConditionException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = Math.max(0, retryAfterSeconds);
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
