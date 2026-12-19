package com.waka.geo;

/**
 * Cost audit of 11 December 2026 (founder: « Réduire les appels »): every paid Google call that leaves the server is
 * counted by kind, and so is every call refused because the day's allowance is spent. Only counts: never a point, a
 * query or an account. A counter that fails never stops the call it counts.
 */
public interface MapsUsage {
    /** The kinds of call, by their code in the database. */
    enum Kind {
        /** Places Autocomplete: suggestions while an address is typed. */
        PLACE_SUGGEST("place_suggest"),
        /** Place Details (location only): the point of a chosen suggestion. */
        PLACE_DETAILS("place_details"),
        /** Places call refused: the day's allowance was spent. */
        PLACE_REFUSED("place_refused"),
        /** Compute Routes for a price: the road distance (and shape) of a trip. */
        ROUTE_QUOTE("route_quote"),
        /** Compute Routes for a road time: pickups and directions while a driver is sought or takes a client. */
        ROUTE_TIME("route_time"),
        /** Compute Routes for a drawn route: the driver's tour and own route. */
        ROUTE_PATH("route_path"),
        /** Routes call refused: the day's allowance was spent. */
        ROUTE_REFUSED("route_refused");

        private final String code;
        Kind(String code) { this.code = code; }
        public String code() { return code; }
    }

    void counted(Kind kind);

    /**
     * Founder, 19 December 2026 (« Les 4 corrections »): the services whose allowance of the UTC day is kept in the database,
     * so that a restart never gives a new one and the founder is told at 80 % and when it is spent.
     */
    enum Service {
        MAPBOX_ROUTES("mapbox_routes"), GOOGLE_ROUTES("google_routes"), GOOGLE_PLACES("google_places");

        private final String code;
        Service(String code) { this.code = code; }
        public String code() { return code; }
    }

    /** What an earlier run of the server already spent of this service's allowance this UTC day; 0 when nothing is known. */
    default int usedToday(Service service, java.time.LocalDate utcDay) { return 0; }

    /** Where this service's allowance of the day stands after a call, or a refusal; must return at once. */
    default void spent(Service service, java.time.LocalDate utcDay, int used, int dailyLimit) { }

    /** Counts nothing (tests, and the server without a Google key). */
    MapsUsage NONE = kind -> { };
}
