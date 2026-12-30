package com.waka.finance;

/**
 * Fixed internal codes for payments, the WAKA credit and withdrawals (R14). WITHDRAWALS_PAUSED (founder, 16 December 2026,
 * « Alerte, blocage si fraude »): the history of the money was touched, no withdrawal leaves until he has looked.
 * WITHDRAWALS_SOON (the same day, « oui affiche le »): the provider has not activated the withdrawals of Ouimoon yet.
 * TOO_MANY_PAYMENT_REQUESTS (K75, audit of 21 December 2026): too many Mobile Money requests, with the time to wait and
 * without a word on which limit was reached. WITHDRAWAL_TOO_SMALL (K104, 28 December 2026): under the minimum of the moment.
 * WITHDRAWAL_FEE_CHANGED (K108): the fee rose since the person read it; nothing left, they read the new one first.
 */
public final class PaymentException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND, NOT_PAYABLE, INSUFFICIENT_CREDIT, CREDIT_LIMIT, PHONE_NOT_ACCOUNT, NOT_AUTHENTIC, SERVICE_UNAVAILABLE, WITHDRAWALS_PAUSED, WITHDRAWALS_SOON, TOO_MANY_PAYMENT_REQUESTS, WITHDRAWAL_TOO_SMALL, WITHDRAWAL_FEE_CHANGED }
    private final Code code;
    private final long retryAfterSeconds;
    public PaymentException(Code code) { this(code, 0); }
    public PaymentException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = retryAfterSeconds;
    }
    public Code code() { return code; }
    /** Whole seconds before trying again; 0 for a refusal that waiting does not change. */
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
