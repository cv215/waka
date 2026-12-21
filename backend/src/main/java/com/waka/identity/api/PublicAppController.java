package com.waka.identity.api;

import com.waka.controls.AppControls;
import com.waka.controls.AppService;
import com.waka.identity.api.PublicPreviewController.Ceiling;
import jakarta.servlet.http.HttpServletRequest;
import java.time.Clock;
import java.time.Duration;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;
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
 * K77 (founder, 21 December 2026): what the phones follow, without an account: the Android builds asked for, the services on
 * hold, his messages and the subscription as it is asked for. Nothing personal and nothing secret; the services refuse by
 * themselves whatever the phones show.
 */
@RestController
public final class PublicAppController {
    private final Supplier<AppControls.View> controls;
    private final AddressLimiter perAddress;
    private final Ceiling ceiling;

    @Autowired
    public PublicAppController(ObjectProvider<AppControls> controls) {
        this(() -> {
            AppControls service = controls.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return service.view();
            // A carrier gives one address to many phones, each reading once a minute at most, as for the maps.
        }, new AddressLimiter(3_000, Duration.ofMinutes(15), 300_000, Duration.ofDays(1), Clock.systemUTC()),
                new Ceiling(600_000, 6_000_000, Clock.systemUTC()));
    }

    PublicAppController(Supplier<AppControls.View> controls, AddressLimiter perAddress, Ceiling ceiling) {
        this.controls = Objects.requireNonNull(controls);
        this.perAddress = Objects.requireNonNull(perAddress);
        this.ceiling = Objects.requireNonNull(ceiling);
    }

    /** {@code {"android": {"client", "driver"}, "paused": [...], "announcements": [...], "subscription": {...}}}. */
    @GetMapping(path = "/api/v1/public/app", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Object>> app(HttpServletRequest request) {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        if (!perAddress.allow(request) || !ceiling.allow()) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        AppControls.View view = controls.get();
        Map<String, Object> android = new LinkedHashMap<>(), subscription = new LinkedHashMap<>(), body = new LinkedHashMap<>();
        for (String app : AppControls.APPS) {
            var build = view.build(app);
            android.put(app, Map.of("minimum", build.minimum(), "latest", build.latest()));
        }
        body.put("android", android);
        body.put("paused", Arrays.stream(AppService.values()).filter(view.paused()::contains).map(AppService::wire).toList());
        body.put("announcements", view.messages());
        subscription.put("active", view.subscription().active());
        subscription.put("startsAt", view.subscription().startsAt());
        subscription.put("trialUntil", view.subscription().trialUntil());
        subscription.put("priceXaf", view.subscription().priceXaf());
        subscription.put("trialDays", view.subscription().trialDays());
        body.put("subscription", subscription);
        return ResponseEntity.ok().cacheControl(CacheControl.maxAge(30, TimeUnit.SECONDS)).body(body);
    }
}
