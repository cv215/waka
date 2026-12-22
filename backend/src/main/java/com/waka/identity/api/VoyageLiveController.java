package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.mobility.voyage.VoyageLiveService;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.UUID;
import java.util.function.BiFunction;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 15 December 2026: the road time of the voyages, and the arrival in real time. The driver alone moves his car;
 * the passengers who paid alone see it. No position time and no arrival time is taken from a phone.
 */
@RestController
public final class VoyageLiveController {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_BODY = 256;
    private final ObjectProvider<VoyageLiveService> services;
    public VoyageLiveController(ObjectProvider<VoyageLiveService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/voyages/{voyageId}/road", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.RoadView> road(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().road(token, client, id));
    }

    /** Two town codes of Ouimoon's list (YAOUNDE, DOUALA…); 404 when no road can be shown between them now. */
    @GetMapping(path = "/api/v1/town-roads/{fromCity}/{toCity}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.TownRoadView> townRoad(@PathVariable String fromCity, @PathVariable String toCity,
            HttpServletRequest request) throws IOException {
        if (!fromCity.matches("[A-Z]{3,20}") || !toCity.matches("[A-Z]{3,20}")) throw LoginRequestReader.invalid();
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().townRoad(token, client, fromCity, toCity));
    }

    /** The driver leaves. Naturally idempotent. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/departures", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> depart(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().depart(token, client, id));
    }

    /** Body {latitude, longitude}: where the driver's car is now. */
    @PutMapping(path = "/api/v1/voyages/{voyageId}/position", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> position(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        GeoPoint at = point(request);
        return call(request, (token, client) -> service().moved(token, client, id, at));
    }

    /** The driver has arrived. Naturally idempotent. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/arrivals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> arrive(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().arrive(token, client, id));
    }

    /**
     * Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une
     * escale »): the driver has reached the stopover {@code index}. The first tap is kept.
     */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/stops/{index}/arrival", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> stopArrived(@PathVariable String voyageId, @PathVariable String index,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        int stop = stopIndex(index);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().stopArrived(token, client, id, stop));
    }

    /** The driver leaves the stopover {@code index}. The first tap is kept. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/stops/{index}/departure", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> stopLeft(@PathVariable String voyageId, @PathVariable String index,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        int stop = stopIndex(index);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().stopLeft(token, client, id, stop));
    }

    /** The driver's own voyage. */
    @GetMapping(path = "/api/v1/driver/voyages/{voyageId}/live", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> mine(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().mine(token, client, id));
    }

    /** The passenger's own paid seat. */
    @GetMapping(path = "/api/v1/voyage-reservations/{reservationId}/live", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.LiveView> follow(@PathVariable String reservationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().follow(token, client, id));
    }

    /** Until when the passenger may contest the payment of his own seat. */
    @GetMapping(path = "/api/v1/voyage-reservations/{reservationId}/dispute-deadline", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageLiveService.DisputeDeadline> disputeDeadline(@PathVariable String reservationId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().disputeDeadline(token, client, id));
    }

    /** One or two digits; the service says which stops are stopovers. */
    private static int stopIndex(String text) {
        if (text == null || !text.matches("[0-9]{1,2}")) throw LoginRequestReader.invalid();
        return Integer.parseInt(text);
    }

    private static GeoPoint point(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        byte[] body = request.getInputStream().readNBytes(MAX_BODY + 1);
        try {
            if (body.length > MAX_BODY) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(body),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                GeoPoint point = QuoteController.point(parser);
                if (parser.nextToken() != null) throw LoginRequestReader.invalid();
                return point;
            } catch (JacksonException | IllegalArgumentException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    private VoyageLiveService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> ResponseEntity<T> call(HttpServletRequest request, BiFunction<char[], String, T> operation) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(VoyageController.invoke(() -> operation.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }
}
