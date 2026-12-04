package com.waka.identity.email;

/** Constant codes only: never an address, a password, a code or a provider message. */
public final class EmailException extends RuntimeException {
    public enum Code {
        /** Malformed address, code or request (400). */
        INVALID_REQUEST,
        /** The password does not follow the rules (422). */
        WEAK_PASSWORD,
        /** Wrong, expired or already used code (401). */
        INVALID_CODE,
        /** Wrong address or password, without saying which (401). */
        INVALID_CREDENTIALS,
        /** Too many codes or failed sign-ins for this address (429). */
        RATE_LIMITED,
        /** The address now opens another account (409). */
        EMAIL_ALREADY_USED,
        /** The withdrawal number already belongs to another account (409). */
        PHONE_ALREADY_USED,
        /** The account has no e-mail address to send a code to (409). */
        NO_EMAIL,
        /** Sending or the database failed, or e-mail is not configured (503). */
        SERVICE_UNAVAILABLE
    }

    private final Code code;

    public EmailException(Code code) {
        super(code.name(), null, false, false);
        this.code = code;
    }

    public Code code() { return code; }
}
