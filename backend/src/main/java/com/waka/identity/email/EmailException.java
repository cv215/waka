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
        SERVICE_UNAVAILABLE,
        /**
         * Founder, 19 December 2026: the account is suspended (403 ACCOUNT_SUSPENDED). Said only after the right password
         * or a Google proof of the account, never to someone who only knows the address.
         */
        ACCOUNT_SUSPENDED,
        /** K81: the current password, or the Google account given as proof, is not the one of the account (422). */
        WRONG_PROOF,
        /** K81: this account proves itself another way: its password when it has one, else its Google account (409). */
        PROOF_NEEDED,
        /** K81: the new address is the one the account already has (422). */
        EMAIL_UNCHANGED,
        /** K81: the address of the account is already confirmed (409). */
        EMAIL_ALREADY_CONFIRMED,
        /** K81: a member of the team, or somebody invited to it, keeps the address their rights are tied to (409). */
        TEAM_ACCOUNT,
        /** K81: the address changed a moment ago; the withdrawal number waits until then (429, with the wait). */
        PAYOUT_NUMBER_WAIT
    }

    private final Code code;
    private final long retryAfterSeconds;

    public EmailException(Code code) { this(code, 0); }

    /** {@code retryAfterSeconds}: for RATE_LIMITED and PAYOUT_NUMBER_WAIT, the whole seconds to wait (0 when unknown). */
    public EmailException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = code == Code.RATE_LIMITED || code == Code.PAYOUT_NUMBER_WAIT ? Math.max(0, retryAfterSeconds) : 0;
    }

    public Code code() { return code; }

    /** 0 when unknown or not a rate limit. */
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
