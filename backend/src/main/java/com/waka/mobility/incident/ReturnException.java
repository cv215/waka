package com.waka.mobility.incident;

/** A refusal of the paid return of something forgotten ({@link LostItemReturns}), without any detail of the person or the place. */
public final class ReturnException extends RuntimeException {
    public enum Code { INVALID_REQUEST, NOT_FOUND,
        /** Its state no longer allows this: the phone reads it again. */
        RETURN_CHANGED,
        /** « Je l'ai trouvé » without a position, no ride under way and a phone that does not say where it is. */
        POSITION_NEEDED,
        /** The driver's account is closed or suspended. */
        DRIVER_UNAVAILABLE,
        TOO_MANY_PLACES, TOO_MANY_PRICES,
        /** « Juste après sa course en cours »: he ends it first. */
        RIDE_IN_PROGRESS,
        /** His client still has some of the ten minutes. */
        TOO_EARLY,
        WRONG_CODE, CODE_LOCKED,
        /** For the assistance only. */
        DANGER_REPORTED, TRIP_NOT_OVER }
    private final Code code;
    public ReturnException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
