package com.waka.finance;

/** Refusals of the client side of the launch offers; the administration side uses AdminException. */
public final class PromotionException extends RuntimeException {
    public enum Code { INVALID_REQUEST, CODE_NOT_RECOGNIZED, TOO_MANY_ATTEMPTS, SERVICE_UNAVAILABLE }
    private final Code code;
    public PromotionException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
