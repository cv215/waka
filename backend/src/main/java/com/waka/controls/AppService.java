package com.waka.controls;

/** Founder, 21 December 2026 (« Les trois blocs »): what he may put on hold from the administration. */
public enum AppService {
    /** New city rides: a price, a search. */
    RIDES("rides"),
    /** The same, for the whole car only. */
    VIP("vip"),
    /** New voyages and new bookings. */
    VOYAGES("voyages"),
    /** New accounts; signing in always works. */
    SIGN_UPS("sign_ups"),
    /** Money put in the credit by Mobile Money; paying a ride or a seat always works. */
    TOP_UPS("top_ups"),
    WITHDRAWALS("withdrawals");

    private final String wire;
    AppService(String wire) { this.wire = wire; }
    public String wire() { return wire; }

    public static AppService parse(String value) {
        for (AppService service : values()) if (service.wire.equals(value)) return service;
        throw new IllegalArgumentException("UNKNOWN_SERVICE");
    }
}
