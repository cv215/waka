package com.waka.finance;

/**
 * Fixed internal codes for payments, the WAKA credit and withdrawals (R14). WITHDRAWALS_PAUSED (founder, 16 December 2026,
 * « Alerte, blocage si fraude »): the history of the money was touched, no withdrawal leaves until he has looked.
 * WITHDRAWALS_SOON (the same day, « oui affiche le »): the provider has not activated the withdrawals of Ouimoon yet.
 */
public final class PaymentException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND, NOT_PAYABLE, INSUFFICIENT_CREDIT, CREDIT_LIMIT, PHONE_NOT_ACCOUNT, NOT_AUTHENTIC, SERVICE_UNAVAILABLE, WITHDRAWALS_PAUSED, WITHDRAWALS_SOON }
    private final Code code;
    public PaymentException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
