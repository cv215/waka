package com.waka.geo;

import java.util.Objects;
import java.util.function.Supplier;

/**
 * Founder, 20 December 2026: the map the screen of the current request shows, as its X-Ouimoon-Carte header says. Google's
 * lines and places may only be shown on Google's map (its terms, 3.2.3): without a word from the screen (an older app, a
 * task of the server itself), our map, which never receives them.
 */
public final class MapScreen {
    private static final ThreadLocal<MapProvider> SCREEN = new ThreadLocal<>();

    private MapScreen() { }

    public static MapProvider current() {
        MapProvider screen = SCREEN.get();
        return screen == null ? MapProvider.OUIMOON : screen;
    }

    /** Runs {@code work} for a screen that shows {@code screen}, then gives back the screen that was there. */
    public static <T> T showing(MapProvider screen, Supplier<T> work) {
        Objects.requireNonNull(screen);
        MapProvider before = SCREEN.get();
        SCREEN.set(screen);
        try {
            return work.get();
        } finally {
            if (before == null) SCREEN.remove(); else SCREEN.set(before);
        }
    }
}
