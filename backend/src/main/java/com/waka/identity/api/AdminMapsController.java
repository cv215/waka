package com.waka.identity.api;

import com.waka.geo.MapProvider;
import com.waka.geo.MapsChoice;
import com.waka.identity.admin.MapsAdmin;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 20 December 2026 (« Bouton dans l'admin »), HABILITATIONS only: the map of the passengers and the drivers' one,
 * Google or Ouimoon. Problem+json errors, never kept by a cache; without the function, 403 ACTION_NOT_ALLOWED.
 */
@RestController
public final class AdminMapsController {
    private static final String PATH = "/api/v1/admin/maps";
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<MapsAdmin> services;
    public AdminMapsController(ObjectProvider<MapsAdmin> services) { this.services = services; }

    /** Both publics with their map and why the other one is impossible now, our engine, today's Google calls, the changes left. */
    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MapsAdmin.MapsView> maps(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().view(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * {@code audience}: passengers or drivers. Exactly {@code {"provider": "google" | "ouimoon"}}, 256 bytes at most, and an
     * Idempotency-Key; 200 with the maps as GET gives them. 409 MAPS_ENGINE_DOWN, MAPS_PLACES_MISSING or
     * MAPS_GOOGLE_KEY_MISSING when that map cannot work now (after the rights: 403 first); 409 IDEMPOTENCY_KEY_REUSED;
     * 429 RATE_LIMITED with Retry-After beyond 20 changes in 24 hours; 400 for anything else.
     */
    @PutMapping(path = PATH + "/{audience}", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MapsAdmin.MapsView> change(@PathVariable("audience") String audience, HttpServletRequest request) throws IOException {
        MapsChoice.Audience who;
        try { who = MapsChoice.Audience.parse(audience); }
        catch (IllegalArgumentException unknown) { throw LoginRequestReader.invalid(); }
        UUID key = LoginRequestReader.key(request);
        MapProvider provider = read(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = AdminAccessController.invoke(() -> service().change(token, client, adminToken, key, who, provider));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(outcome.maps());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Founder, 20 December 2026 (« permet moi de fermer cette possibilité moi meme depuis mon poste admin »): all of mainland
     * France open or closed. Exactly {@code {"open": true | false}}, 256 bytes at most, and an Idempotency-Key; 200 with the
     * maps as GET gives them (franceOpen, franceChangedAt). 409 IDEMPOTENCY_KEY_REUSED; 429 RATE_LIMITED with Retry-After
     * beyond 20 changes in 24 hours; 403 without HABILITATIONS; 400 for anything else.
     */
    @PutMapping(path = PATH + "/france", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MapsAdmin.MapsView> france(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        boolean open = readOpen(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = AdminAccessController.invoke(() -> service().france(token, client, adminToken, key, open));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(outcome.maps());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Exactly one field, open, holding true or false; anything else is 400, more than 256 bytes 413. */
    private static boolean readOpen(HttpServletRequest request) throws IOException {
        byte[] bytes = small(request);
        Boolean open = null;
        try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
            if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
            while (parser.nextToken() != JsonToken.END_OBJECT) {
                if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                String name = parser.getString();
                JsonToken value = parser.nextToken();
                if (!"open".equals(name) || open != null || (value != JsonToken.VALUE_TRUE && value != JsonToken.VALUE_FALSE)) {
                    throw LoginRequestReader.invalid();
                }
                open = value == JsonToken.VALUE_TRUE;
            }
            if (open == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
            return open;
        } catch (JacksonException | IllegalArgumentException hidden) {
            throw LoginRequestReader.invalid();
        }
    }

    /** No query, no compression, 256 bytes at most (413 beyond). */
    private static byte[] small(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(257);
        if (bytes.length > 256) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        return bytes;
    }

    /** Exactly one field, provider, holding exactly google or ouimoon; anything else is 400, more than 256 bytes 413. */
    private static MapProvider read(HttpServletRequest request) throws IOException {
        byte[] bytes = small(request);
        MapProvider provider = null;
        try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
            if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
            while (parser.nextToken() != JsonToken.END_OBJECT) {
                if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                String name = parser.getString();
                JsonToken value = parser.nextToken();
                if (!"provider".equals(name) || provider != null || value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                provider = MapProvider.parse(parser.getString());
            }
            if (provider == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
            return provider;
        } catch (JacksonException | IllegalArgumentException hidden) {
            throw LoginRequestReader.invalid();
        }
    }

    private MapsAdmin service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
