package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.SessionException;
import com.waka.mobility.road.PersistentRoadReportService;
import com.waka.mobility.road.RoadReportException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.math.BigDecimal;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 10 December 2026: road events reported by drivers and seen by drivers only (traffic jam, accident, road
 * check, speed camera). No reporter, account or vote ever appears in an answer.
 */
@RestController
public final class RoadReportController {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_JSON = 256;
    /** Plain decimal degrees, at most six decimals, as for the driver's presence. */
    private static final String DEGREES = "-?(0|[1-9][0-9]{0,2})(\\.[0-9]{1,6})?";
    private final ObjectProvider<PersistentRoadReportService> services;
    public RoadReportController(ObjectProvider<PersistentRoadReportService> services) { this.services = services; }

    /** Exactly {kind, latitude, longitude}: 201 with a new report, 200 with the existing one it confirmed. */
    @PostMapping(path = "/api/v1/driver/road-reports", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRoadReportService.ReportView> report(HttpServletRequest request) throws IOException {
        Map<String, Object> body = read(request);
        if (!(body.get("kind") instanceof String kind) || !PersistentRoadReportService.KINDS.contains(kind)) throw LoginRequestReader.invalid();
        GeoPoint where = point((BigDecimal) body.get("latitude"), (BigDecimal) body.get("longitude"));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var reported = invoke(() -> service().report(token, client, kind, where));
            return ResponseEntity.status(reported.created() ? HttpStatus.CREATED : HttpStatus.OK).cacheControl(CacheControl.noStore())
                    .body(reported.report());
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Body exactly {}: « Plus là », once per driver. 204; 404 for an unknown, ended or expired report. */
    @PostMapping(path = "/api/v1/driver/road-reports/{reportId}/gone", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> gone(@PathVariable String reportId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reportId);
        LoginRequestReader.body(request, Set.of());
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            invoke(() -> { service().gone(token, client, id); return Boolean.TRUE; });
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {@code ?latitude=..&longitude=..} (either order), no body: active reports within 15 km, nearest first. */
    @GetMapping(path = "/api/v1/driver/road-reports", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRoadReportService.ReportView>> around(HttpServletRequest request) throws IOException {
        GeoPoint centre = query(request.getQueryString());
        // The query is this route's only input (emptyGet would refuse it): no body, no other encoding.
        Enumeration<String> encodings = request.getHeaders("Content-Encoding");
        if ((encodings != null && encodings.hasMoreElements()) || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().around(token, client, centre)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** {@code latitude=X&longitude=Y} in either order, each once, plain decimals: nothing else. */
    static GeoPoint query(String query) {
        if (query == null || query.length() > 64) throw LoginRequestReader.invalid();
        String[] parts = query.split("&", -1);
        if (parts.length != 2) throw LoginRequestReader.invalid();
        Map<String, String> values = new HashMap<>();
        for (String part : parts) {
            int equals = part.indexOf('=');
            if (equals <= 0) throw LoginRequestReader.invalid();
            String name = part.substring(0, equals), value = part.substring(equals + 1);
            if (!("latitude".equals(name) || "longitude".equals(name)) || values.containsKey(name) || !value.matches(DEGREES)) {
                throw LoginRequestReader.invalid();
            }
            values.put(name, value);
        }
        return point(new BigDecimal(values.get("latitude")), new BigDecimal(values.get("longitude")));
    }

    private static GeoPoint point(BigDecimal latitude, BigDecimal longitude) {
        try { return new GeoPoint(latitude, longitude); } catch (IllegalArgumentException | NullPointerException hidden) { throw LoginRequestReader.invalid(); }
    }

    /** Exactly {"kind": "...", "latitude": n, "longitude": n}; any other field, type or repetition is 400. */
    private static Map<String, Object> read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        String charset = request.getCharacterEncoding();
        if (charset != null && !"UTF-8".equalsIgnoreCase(charset)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(MAX_JSON + 1);
        try {
            if (bytes.length > MAX_JSON) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (fields.containsKey(name)) throw LoginRequestReader.invalid();
                    if ("kind".equals(name)) {
                        if (value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                        fields.put(name, parser.getString());
                    } else if ("latitude".equals(name) || "longitude".equals(name)) {
                        if ((value != JsonToken.VALUE_NUMBER_FLOAT && value != JsonToken.VALUE_NUMBER_INT)
                                || !parser.getText().matches(DEGREES)) throw LoginRequestReader.invalid();
                        fields.put(name, new BigDecimal(parser.getText()));
                    } else {
                        throw LoginRequestReader.invalid();
                    }
                }
                if (!fields.keySet().equals(Set.of("kind", "latitude", "longitude")) || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return fields;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private PersistentRoadReportService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (RoadReportException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case DRIVER_NOT_ALLOWED -> HttpStatus.FORBIDDEN;
                case TOO_MANY_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
                case TOO_FAR_FROM_REPORT -> HttpStatus.UNPROCESSABLE_ENTITY;
            };
            throw new ProfileHttpException(status, error.code() == RoadReportException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name(),
                    error.retryAfterSeconds());
        }
    }
}
