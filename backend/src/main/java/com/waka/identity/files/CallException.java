package com.waka.identity.files;

/** Why a voice call is refused (K112); never carries a name, an address or what the phones say to each other. */
public final class CallException extends RuntimeException {
    public enum Code {
        INVALID_REQUEST, NOT_FOUND,
        /** The ride is not paid yet, or over for more than thirty minutes, or a danger was reported; or the call itself is over. */
        CALL_CLOSED,
        /** One of the two is already in a call. */
        CALL_BUSY,
        /** The last call was not answered less than a minute ago. */
        CALL_TOO_SOON,
        /** All the calls of this ride are used up. */
        CALLS_USED_UP,
        /** No relay on this server: no voice call. */
        CALLS_OFF }
    private final Code code;
    public CallException(Code code) { super(code.name(), null, false, false); this.code = code; }
    public Code code() { return code; }
}
