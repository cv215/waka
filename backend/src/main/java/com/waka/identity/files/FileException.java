package com.waka.identity.files;

/** Fixed internal codes; never carries a file name, a path, file content or a database cause. */
public final class FileException extends RuntimeException {
    public enum Code {
        /** Ride messages (founder, 9 December 2026): a phone number, a link or an e-mail address is refused. */
        CONTACT_BLOCKED,
        INVALID_REQUEST, INVALID_FILE, NOT_FOUND, IDEMPOTENCY_KEY_REUSED, NOT_EDITABLE, SERVICE_UNAVAILABLE,
        NOT_AUTHORIZED, INVALID_ADMIN_SESSION, NOT_APPLICABLE, VEHICLE_REQUIRED, EXPIRED,
        /** Approved driver (founder, 16 December 2026): accepted and still valid, replacing it would cut his access. */
        PIECE_STILL_VALID,
        /** Approved driver: an examiner already has this piece. */
        PIECE_UNDER_REVIEW,
        /** Identity video (founder, 6 December 2026): already accepted, nothing to send again. */
        ALREADY_VERIFIED,
        /** Identity video: five sendings in 24 hours at most. */
        TOO_MANY_ATTEMPTS,
        /** Identity video: another examiner (or another request) has already decided. */
        ALREADY_DECIDED,
        /** Identity video: sent without the explicit consent of the current wording. */
        CONSENT_REQUIRED }
    private final Code code;
    public FileException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
