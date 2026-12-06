package com.waka.mobility.incident;

/** Fixed internal codes; never a text, a party's identity or another person's identifier. */
public final class IncidentException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND, NOT_DECIDED, IDEMPOTENCY_KEY_REUSED, CONFLICT_OF_INTEREST, VERSION_CONFLICT,
        NOT_AUTHORIZED, INVALID_ADMIN_SESSION, SERVICE_UNAVAILABLE,
        // E1 and E5 (5 December 2026): reports on a reservation that allows none, and the limits of payment disputes.
        NOT_REPORTABLE, REPORT_WINDOW_CLOSED, NOT_DISPUTABLE, DISPUTE_WINDOW_CLOSED, TEXT_TOO_SHORT, ACKNOWLEDGEMENT_REQUIRED,
        TOO_MANY_REPORTS, TOO_MANY_DISPUTES,
        // Refunds: above what the client paid less what was already given back, a reservation still under way, a final request.
        REFUND_TOO_HIGH, RESERVATION_NOT_ENDED, ALREADY_DECIDED,
        // Second review of E1/E5 (6 December 2026): a refund decided on another category than payment; a client, or a driver
        // at fault, whose account is no longer ACTIVE; a reason code only the server writes (answered as INVALID_REQUEST).
        REFUND_NOT_ALLOWED, ACCOUNT_NOT_ACTIVE, DRIVER_NOT_ACTIVE, REASON_RESERVED,
        // Second review of 6 December 2026 (L-5): a party has written its 20 messages in this incident; review 7 (H1): the
        // incident's text budget or its decisions are spent.
        MESSAGE_LIMIT_REACHED,
        // Review 7 (H1): a text over 1 000 characters or 2 000 UTF-8 bytes.
        TEXT_TOO_LONG,
        // Review 8 (M-1, founder, 6 December 2026): the incident is closed by a final decision (chosen by the agent, or the
        // twentieth): no contest, reply or decision any more.
        DECISION_FINAL,
        // Founder, 6 December 2026 (« Plus d'argent, le reste oui »): a payment dispute of this reservation is closed by a final
        // decision; its payment is not disputed again, whoever asks. The other reports stay possible.
        PAYMENT_DECISION_FINAL }
    private final Code code;
    private final long retryAfterSeconds;
    public IncidentException(Code code) { this(code, 0); }
    /** {@code retryAfterSeconds}: when a limit lets the person try again (0 when not a limit). */
    public IncidentException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = Math.max(0, retryAfterSeconds);
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
