package com.waka.notifications;

import java.time.Instant;

/**
 * Will it rain soon in a town of Ouimoon's list? For the « Moments de la ville » notifications (founder, 13 December
 * 2026): a rain message is sent only when a real forecast says so.
 */
public interface RainForecast {
    /** No forecast: never rain. */
    RainForecast NONE = (city, now) -> false;

    /** True when rain is expected in this town within the next hours; false when not, or when the forecast is unknown. Never throws. */
    boolean rainSoon(String cityCode, Instant now);
}
