package com.waka.identity.api;

import com.waka.geo.OwnPlacesProvider;
import com.waka.geo.PlacesProvider;
import jakarta.servlet.http.HttpServletRequest;
import java.time.Clock;
import java.time.Duration;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;

/**
 * The names written on the clients' map, square by square. Public like the map itself: nothing but free data, the same for
 * everyone, read from memory. The phone keeps each square for a day. Only with our own list: Google's places never leave
 * this way. The square asked for is never logged (it says roughly where someone looks).
 */
@RestController
public final class MapPlacesController {
    private static final MediaType TILE = new MediaType("application", "x-protobuf");
    private final ObjectProvider<PlacesProvider> places;
    private final AddressLimiter limiter;

    /** Wide limits: in Cameroon many phones share one address, and a map that moves asks for several squares at once. */
    @Autowired
    public MapPlacesController(ObjectProvider<PlacesProvider> places) {
        this(places, new AddressLimiter(6000, Duration.ofMinutes(15), 100_000, Duration.ofDays(1), Clock.systemUTC()));
    }

    MapPlacesController(ObjectProvider<PlacesProvider> places, AddressLimiter limiter) {
        this.places = places;
        this.limiter = limiter;
    }

    @GetMapping("/api/v1/public/map-places/{zoom:[0-9]{1,2}}/{x:[0-9]{1,6}}/{y:[0-9]{1,6}}")
    public ResponseEntity<byte[]> tile(@PathVariable int zoom, @PathVariable int x, @PathVariable int y, HttpServletRequest request) {
        var provider = places.getIfAvailable();
        // With the Nord of France (18 December 2026) our list sits inside the provider that also asks Google there.
        // Founder, 20 December 2026: whatever map is chosen, our list writes the names of our map.
        if (provider instanceof com.waka.geo.ScreenPlacesProvider screen) provider = screen.own();
        if (provider instanceof com.waka.geo.RegionPlacesProvider region) provider = region.own();
        if (!(provider instanceof OwnPlacesProvider own)) return ResponseEntity.notFound().build();
        if (!limiter.allow(request)) return ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS).cacheControl(CacheControl.noStore()).build();
        byte[] tile;
        try {
            tile = own.tiles().tile(zoom, x, y);
        } catch (IllegalArgumentException invalid) {
            return ResponseEntity.notFound().build();
        }
        var answer = tile.length == 0 ? ResponseEntity.status(HttpStatus.NO_CONTENT) : ResponseEntity.ok().contentType(TILE);
        return answer.cacheControl(CacheControl.maxAge(Duration.ofDays(1)).cachePublic()).body(tile.length == 0 ? null : tile);
    }
}
