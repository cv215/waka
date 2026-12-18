package com.waka.mobility.ride;

/** Fixed internal codes; never a position, a code or another person's identifier. */
public final class RideException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND, DRIVER_NOT_ALLOWED, QUOTE_EXPIRED, PROPOSAL_EXPIRED, CAR_BUSY, NOT_PAID,
        WRONG_CODE, NOT_BOARDED, NOT_ARRIVED, TOO_EARLY, ALREADY_BOARDED, SERVICE_UNAVAILABLE, TOO_FAR, BOARDING_LOCKED,
        /** Meeting point (founder, 9 December 2026). */
        MEETING_CLOSED, MEETING_TOO_FAR, NO_PROPOSAL, PROPOSAL_CHANGED, TOO_MANY_CHANGES,
        /** « Es-tu bien arrivé ? » (founder, 16 December 2026). */
        ARRIVAL_NOT_ASKED, ALREADY_ANSWERED, ANSWER_CLOSED,
        /** The voice guide asked too often by one driver (K70). */
        TOO_MANY_GUIDES }
    private final Code code;
    public RideException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
