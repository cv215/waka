package com.waka.geo;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin »): the two maps. GOOGLE: Google's map, routes and places. OUIMOON:
 * his MapLibre map on OpenFreeMap streets, with the routes of our own engine and our places (never Mapbox).
 */
public enum MapProvider {
    GOOGLE("google"),
    OUIMOON("ouimoon");

    private final String wire;
    MapProvider(String wire) { this.wire = wire; }

    /** The name on the wire, in the database and in the X-Ouimoon-Carte header. */
    public String wire() { return wire; }

    /** The exact name, or {@code IllegalArgumentException("MAP_PROVIDER")}. */
    public static MapProvider parse(String wire) {
        for (MapProvider provider : values()) if (provider.wire.equals(wire)) return provider;
        throw new IllegalArgumentException("MAP_PROVIDER");
    }

    /** The map a screen announces. Without the header (an older app), our map: it never receives Google content. */
    public static MapProvider fromHeader(String value) {
        return value == null ? OUIMOON : parse(value);
    }
}
