package com.waka.drivers;

/** Fixed internal codes of the voyage seats (founder, 11 December 2026); never carries an account or a database cause. */
public final class VoyageSeatsException extends RuntimeException {
    /**
     * TOO_MANY_SEATS: above the car's authorized capacity, or above 30. NOT_FOUND: unknown file, the agent's own, or its
     * driver is no longer an approved driver with a declared car. DRIVER_NOT_ALLOWED: the caller is no approved driver.
     * NOT_AUTHORIZED / INVALID_ADMIN_SESSION: the administrative checks.
     */
    public enum Code { INVALID_REQUEST, DRIVER_NOT_ALLOWED, TOO_MANY_SEATS, NOT_FOUND, NOT_AUTHORIZED, INVALID_ADMIN_SESSION, SERVICE_UNAVAILABLE }
    private final Code code;
    public VoyageSeatsException(Code code) {
        super(code.name(), null, false, false);
        this.code = code;
    }
    public Code code() { return code; }
}
