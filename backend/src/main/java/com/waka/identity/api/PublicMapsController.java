package com.waka.identity.api;

import com.waka.geo.MapProvider;
import com.waka.geo.MapsChoice;
import com.waka.geo.RouteEngineWatch;
import com.waka.identity.api.PublicPreviewController.Ceiling;
import jakarta.servlet.http.HttpServletRequest;
import java.time.Clock;
import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.function.Function;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin »): without an account, which map the passengers' screens and the drivers'
 * ones show, and the addresses of our map's day and night styles. Never a key, a token or a style identifier: Google's
 * map identifier stays in the build of the site. And the health of our route engine for the outside monitoring: 503 only
 * when a public is on the Ouimoon map and our engine does not answer.
 */
@RestController
public final class PublicMapsController {
    /**
     * Our own day and night styles (20 December 2026), carried by the app and served by our site at these paths: OpenFreeMap's
     * tiles with the streets, the water and the buildings of the founder's own map. The phones use their own copy.
     */
    public static final String DAY_STYLE = "/assets/assets/carte/ouimoon-jour.json";
    public static final String NIGHT_STYLE = "/assets/assets/carte/ouimoon-nuit.json";
    private final Function<MapsChoice.Audience, MapProvider> choice;
    private final BooleanSupplier engine;
    private final AddressLimiter perAddress;
    private final Ceiling ceiling;
    /** Final review of 20 December 2026: the monitoring's address has its own count, never eaten by the phones' route. */
    private final AddressLimiter healthPerAddress;
    /** Security review of 20 December 2026: the monitoring's route has its own ceiling, never eaten by the phones'. */
    private final Ceiling healthCeiling;

    @Autowired
    public PublicMapsController(ObjectProvider<MapsChoice> choices, ObjectProvider<RouteEngineWatch> engines) {
        this(audience -> {
            MapsChoice choice = choices.getIfAvailable();
            return choice == null ? MapProvider.GOOGLE : choice.of(audience);
        }, () -> {
            RouteEngineWatch engine = engines.getIfAvailable();
            return engine != null && engine.answers();
        // Final review of 20 December 2026: a carrier gives one address to many phones, each reading once a minute at most
        // (MapsSetting): 200 of them behind one address, and 10 000 phones at once, still follow the founder's choice.
        }, new AddressLimiter(3_000, Duration.ofMinutes(15), 300_000, Duration.ofDays(1), Clock.systemUTC()),
                new Ceiling(600_000, 6_000_000, Clock.systemUTC()),
                new AddressLimiter(30, Duration.ofMinutes(15), 1_000, Duration.ofDays(1), Clock.systemUTC()),
                new Ceiling(2_000, 20_000, Clock.systemUTC()));
    }

    PublicMapsController(Function<MapsChoice.Audience, MapProvider> choice, BooleanSupplier engine, AddressLimiter perAddress, Ceiling ceiling,
            AddressLimiter healthPerAddress, Ceiling healthCeiling) {
        this.choice = Objects.requireNonNull(choice);
        this.engine = Objects.requireNonNull(engine);
        this.perAddress = Objects.requireNonNull(perAddress);
        this.ceiling = Objects.requireNonNull(ceiling);
        this.healthPerAddress = Objects.requireNonNull(healthPerAddress);
        this.healthCeiling = Objects.requireNonNull(healthCeiling);
    }

    /** Exactly {@code {"passengers", "drivers", "streets": {"day", "night"}}}; read again by the phones every 30 seconds at most. */
    @GetMapping(path = "/api/v1/public/maps", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Object>> maps(HttpServletRequest request) {
        allow(request, perAddress, ceiling);
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("passengers", choice.apply(MapsChoice.Audience.PASSENGERS).wire());
        body.put("drivers", choice.apply(MapsChoice.Audience.DRIVERS).wire());
        Map<String, String> streets = new LinkedHashMap<>();
        streets.put("day", DAY_STYLE);
        streets.put("night", NIGHT_STYLE);
        body.put("streets", streets);
        return ResponseEntity.ok().cacheControl(CacheControl.maxAge(30, TimeUnit.SECONDS)).body(body);
    }

    /** 200 {@code {"ok": true}}; 503 {@code {"ok": false, "reason": "ROUTE_ENGINE_DOWN"}} when a public on Ouimoon has no engine. */
    @GetMapping(path = "/api/v1/health/maps", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Object>> health(HttpServletRequest request) {
        allow(request, healthPerAddress, healthCeiling);
        boolean ours = choice.apply(MapsChoice.Audience.PASSENGERS) == MapProvider.OUIMOON
                || choice.apply(MapsChoice.Audience.DRIVERS) == MapProvider.OUIMOON;
        boolean down = ours && !engine.getAsBoolean();
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("ok", !down);
        if (down) body.put("reason", "ROUTE_ENGINE_DOWN");
        return ResponseEntity.status(down ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.OK).cacheControl(CacheControl.noStore()).body(body);
    }

    private void allow(HttpServletRequest request, AddressLimiter address, Ceiling route) {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        if (!address.allow(request) || !route.allow()) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
    }
}
