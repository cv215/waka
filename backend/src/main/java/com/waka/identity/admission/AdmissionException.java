package com.waka.identity.admission;

/** Fixed internal codes; never carries a field value, a plate or a database cause. */
public final class AdmissionException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND, APPLICATION_ALREADY_OPEN, VERSION_CONFLICT,
        IDEMPOTENCY_KEY_REUSED, REPLAY_EXPIRED, SERVICE_UNAVAILABLE, NOT_EDITABLE, INCOMPLETE,
        REQUIREMENTS_NOT_QUALIFIED, APPROVAL_NOT_AVAILABLE, CONFLICT_OF_INTEREST, NOT_AUTHORIZED, INVALID_ADMIN_SESSION,
        /** A vehicle without any value would erase the one already declared (simulation of 5 December 2026, E4). */
        VEHICLE_EMPTY,
        /** A vehicle without its registration would erase the declared plate (security review, 6 December 2026). */
        REGISTRATION_CLEARED,
        /** Founder, 6 December 2026: no driver is approved before their identity video is accepted. */
        IDENTITY_VIDEO_REQUIRED }
    private final Code code;
    public AdmissionException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
