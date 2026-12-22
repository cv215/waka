package com.waka.identity.api;

import com.waka.mobility.voyage.VoyageMeetingService;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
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

/**
 * Founder, 22 December 2026: where the passengers of a voyage join the car, together at a stop or at home. The driver of the
 * voyage and the passenger of the paid seat alone; anybody else gets 404.
 */
@RestController
public final class VoyageMeetingController {
    private final ObjectProvider<VoyageMeetingService> services;
    public VoyageMeetingController(ObjectProvider<VoyageMeetingService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/driver/voyages/{voyageId}/meetings", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.DriverView> mine(@PathVariable String voyageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().mine(token, client, id));
    }

    /** Body {place}: where the driver waits at stop {@code index}. */
    @PutMapping(path = "/api/v1/driver/voyages/{voyageId}/meetings/{index}", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.DriverView> meet(@PathVariable String voyageId, @PathVariable String index, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        if (!index.matches("[0-5]")) throw LoginRequestReader.invalid();
        String place = PlaceController.read(request, Set.of("place"), Set.of()).get("place");
        return call(request, (token, client) -> service().meet(token, client, id, Integer.parseInt(index), place));
    }

    /** Body {answer: "accept", pickupAt} or {answer: "refuse"}; pickupAt is an ISO instant in UTC. */
    @PostMapping(path = "/api/v1/driver/voyages/{voyageId}/pickups/{reservationId}", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.DriverView> answer(@PathVariable String voyageId, @PathVariable String reservationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId), seat = LoginRequestReader.uuid(reservationId);
        Map<String, String> body = PlaceController.read(request, Set.of("answer"), Set.of("pickupAt"));
        boolean accept = "accept".equals(body.get("answer"));
        if (!accept && !"refuse".equals(body.get("answer")) || accept == (body.get("pickupAt") == null)) throw LoginRequestReader.invalid();
        Instant at;
        try { at = accept ? Instant.parse(body.get("pickupAt")) : null; } catch (DateTimeParseException wrong) { throw LoginRequestReader.invalid(); }
        return call(request, (token, client) -> service().answer(token, client, id, seat, accept, at));
    }

    @GetMapping(path = "/api/v1/voyage-reservations/{reservationId}/meeting", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.PassengerView> of(@PathVariable String reservationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().of(token, client, id));
    }

    /** Body {place}: the passenger asks to be picked up there. */
    @PostMapping(path = "/api/v1/voyage-reservations/{reservationId}/pickup", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.PassengerView> ask(@PathVariable String reservationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        String place = PlaceController.read(request, Set.of("place"), Set.of()).get("place");
        return call(request, (token, client) -> service().ask(token, client, id, place));
    }

    @PostMapping(path = "/api/v1/voyage-reservations/{reservationId}/pickup/withdrawal", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageMeetingService.PassengerView> withdraw(@PathVariable String reservationId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().withdraw(token, client, id));
    }

    private VoyageMeetingService service() {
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
