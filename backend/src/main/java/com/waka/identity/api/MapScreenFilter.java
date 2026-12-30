package com.waka.identity.api;

import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.MapsChoice;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.util.Objects;
import java.util.function.BooleanSupplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.server.ResponseStatusException;

/**
 * Founder, 20 December 2026: each request says once which map its screen shows (X-Ouimoon-Carte: google or ouimoon), for
 * the whole request. A wrong value is refused (400) before anything is read; no header means our map. Security review of
 * the same day: « google » is only believed while a public is on Google's map; otherwise the request gets our lines and
 * places, and no Google call is made for it.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE + 10)
public final class MapScreenFilter extends OncePerRequestFilter {
    private final BooleanSupplier googleShown;

    /** Without the maps' choice (a route tried alone): a screen may announce Google. */
    public MapScreenFilter() { this(() -> true); }

    @Autowired
    public MapScreenFilter(ObjectProvider<MapsChoice> choices) {
        this(() -> {
            MapsChoice choice = choices.getIfAvailable();
            return choice == null || choice.of(MapsChoice.Audience.PASSENGERS) == MapProvider.GOOGLE
                    || choice.of(MapsChoice.Audience.DRIVERS) == MapProvider.GOOGLE;
        });
    }

    MapScreenFilter(BooleanSupplier googleShown) { this.googleShown = Objects.requireNonNull(googleShown); }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        MapProvider screen;
        try {
            screen = MeRequestReader.mapScreen(request);
        } catch (ResponseStatusException wrong) {
            response.sendError(HttpServletResponse.SC_BAD_REQUEST);
            return;
        }
        if (screen == MapProvider.GOOGLE && !googleShown.getAsBoolean()) screen = MapProvider.OUIMOON;
        MapProvider shown = screen;
        try {
            MapScreen.showing(shown, () -> {
                try {
                    chain.doFilter(request, response);
                } catch (IOException | ServletException failed) {
                    throw new Carried(failed);
                }
                return null;
            });
        } catch (Carried carried) {
            if (carried.getCause() instanceof IOException io) throw io;
            throw (ServletException) carried.getCause();
        }
    }

    private static final class Carried extends RuntimeException {
        Carried(Exception cause) { super(cause.getMessage(), cause, false, false); }
    }
}
