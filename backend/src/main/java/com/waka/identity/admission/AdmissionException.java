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
        IDENTITY_VIDEO_REQUIRED,
        /** Founder, 13 December 2026: a withdrawal concerns an approved driver only. */
        NOT_APPROVED,
        /** A withdrawal already waits for this driver. */
        WITHDRAWAL_PENDING,
        /** The withdrawal was already decided, by someone else or otherwise. */
        ALREADY_DECIDED,
        /** Founder, 16 December 2026: a piece sent after the approval and expired meanwhile is never accepted. */
        PIECE_EXPIRED,
        /** Founder, 16 December 2026: an identity document or a licence is accepted with the end date read on it. */
        END_DATE_REQUIRED,
        /** Security review, 13 December 2026: twenty requests waiting per examiner, so the shared list stays readable. */
        TOO_MANY_PENDING,
        /** Founder, 26 December 2026: a file sent for the first time needs the number the team can call the person back on. */
        CONTACT_NUMBER_REQUIRED,
        /** Too many changes of one's own number, or too many numbers read by one examiner, in a day. */
        TOO_MANY_REQUESTS }
    private final Code code;
    public AdmissionException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
