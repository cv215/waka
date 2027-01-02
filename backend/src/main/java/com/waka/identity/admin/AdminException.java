package com.waka.identity.admin;

/** Fixed internal codes; never carries a code, a secret, a token or a database cause. */
public final class AdminException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_AUTHORIZED, ENROLLMENT_REQUIRED, ALREADY_ENROLLED, INVALID_SECOND_FACTOR,
        LOCKED, INVALID_ADMIN_SESSION, BOOTSTRAP_ALREADY_DONE, ACCOUNT_NOT_FOUND, SERVICE_UNAVAILABLE,
        SELF_GRANT_FORBIDDEN, LAST_HABILITATIONS_HOLDER, SUPER_ADMIN_ONLY, NOT_FOUND,
        ALREADY_IN_TEAM, ALREADY_INVITED, TOO_MANY_INVITATIONS, POST_NOT_ALLOWED, CODE_TAKEN,
        /** The account cannot be closed now: something under way, money left, or suspended. */
        ACCOUNT_BUSY,
        /** The account is closed or suspended: no money is credited to it. */
        ACCOUNT_NOT_ACTIVE,
        /** K46: a code typed by an agent is wrong, expired or used up. */
        WRONG_CODE,
        /** K46: too many requests by e-mail, for this agent or this address. */
        TOO_MANY_REQUESTS,
        /** K48: a raised e-mail budget outside 1 001 to 10 000 a day, or not a whole number. */
        BUDGET_OUT_OF_RANGE,
        /** The same Idempotency-Key with another request. */
        IDEMPOTENCY_KEY_REUSED,
        /** K48 (review 5, L1): too many raises of the e-mail budget, or the founder cannot be told now; with the wait. */
        RATE_LIMITED,
        /** K49: a payment-dispute window outside 1 to 4 hours, or not a whole number. */
        WINDOW_OUT_OF_RANGE,
        /** Founder, 13 December 2026: an activity-notification setting out of its range, or not a whole number. */
        SETTING_OUT_OF_RANGE,
        /** 15 December 2026: the provider says the opposite of what FINANCE declares about a payment or a withdrawal. */
        PROVIDER_DISAGREES,
        /** 15 December 2026: the provider does not confirm it (waiting, silent); only a super administrator may decide. */
        PROVIDER_UNCONFIRMED,
        /** Founder, 16 December 2026: someone else already accepted or refused it, or it was withdrawn. */
        ALREADY_DECIDED,
        /** 16 December 2026: the doubtful amount is no longer the one read before deciding. */
        AMOUNT_CHANGED,
        /**
         * Founder, 12 December 2026: an account without any function whose address is not verified yet (opened in the app
         * with an address and a password). An invitation only reaches a verified address, so the person confirms it first.
         */
        EMAIL_NOT_VERIFIED,
        /** Founder, 19 December 2026: nobody suspends their own account, nor lifts their own suspension. */
        SELF_SUSPENSION_FORBIDDEN,
        /** Founder, 19 December 2026: nobody suspends the founder (the super administrator). */
        FOUNDER_PROTECTED,
        /** Founder, 19 December 2026: a suspension the founder decided is lifted by the founder only. */
        FOUNDER_ONLY,
        /** The account is already suspended. */
        ALREADY_SUSPENDED,
        /** The account is not suspended: nothing to lift. */
        NOT_SUSPENDED,
        /** Founder, 20 December 2026: the Ouimoon map is not possible now, our route engine does not answer. */
        MAPS_ENGINE_DOWN,
        /** Founder, 20 December 2026: the Ouimoon map is not possible now, the list of our places is missing. */
        MAPS_PLACES_MISSING,
        /** Founder, 20 December 2026: Google's map is not possible now, the server has no Google key. */
        MAPS_GOOGLE_KEY_MISSING,
        /** Founder, 21 December 2026: the prices on sale are no longer those he was looking at. */
        PRICES_CHANGED,
        /** Founder, 21 December 2026: a price would leave half to twice the one of 21 December 2026, or a VIP would cost less than a seat. */
        PRICES_OUT_OF_RANGE,
        /** Founder, 25 December 2026: only an ordinary active account, with nothing under way nor money, becomes an examiner's. */
        EXAMINER_NOT_POSSIBLE,
        /** K119: a prospector needs a Ouimoon account first; none has this address. */
        ACCOUNT_REQUIRED,
        /** K119: that account has no first and last name yet, and drivers and clients must recognise who stands there. */
        ACCOUNT_NAME_MISSING,
        /** K119: the person already has a code, or the code already belongs to somebody else's account. */
        PROSPECTOR_CODE_TAKEN,
        /** K119: this member is on a break: resumed first, changed afterwards. */
        MEMBER_PAUSED,
        /** K119: said to the person herself, when she opens the administration during her break. */
        ACCESS_PAUSED,
        /** K119: the sponsor the founder gives: no open account with this code or number, a person who already has one, a sponsor that cannot be (the
         *  person herself, somebody she sponsors), a ride under way, or a person whose twelve months are over. */
        SPONSOR_NOT_FOUND, SPONSOR_ALREADY_SET, SPONSOR_NOT_POSSIBLE, SPONSOR_RIDE_UNDERWAY, SPONSOR_TOO_LATE }
    private final Code code;
    private final long retryAfterSeconds;
    public AdminException(Code code) { this(code, 0); }
    /** {@code retryAfterSeconds}: for RATE_LIMITED, the whole seconds before trying again (0 when unknown). */
    public AdminException(Code code, long retryAfterSeconds) {
        super(code.name(), null, false, false);
        this.code = code;
        this.retryAfterSeconds = code == Code.RATE_LIMITED ? Math.max(0, retryAfterSeconds) : 0;
    }
    public Code code() { return code; }
    public long retryAfterSeconds() { return retryAfterSeconds; }
}
