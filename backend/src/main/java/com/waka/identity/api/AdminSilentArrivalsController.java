package com.waka.identity.api;

import com.waka.identity.admission.ContactNumbers;
import com.waka.mobility.ride.SilentArrivals;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** K118: ASSISTANCE reads the rides whose client does not say whether they arrived, and how to write to that client. */
@RestController
public final class AdminSilentArrivalsController {
    private final ObjectProvider<SilentArrivals> arrivals;
    public AdminSilentArrivalsController(ObjectProvider<SilentArrivals> arrivals) { this.arrivals = arrivals; }

    @GetMapping(path = "/api/v1/admin/silent-arrivals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<SilentArrivals.SilentRide>> waiting(HttpServletRequest request) throws IOException {
        return read(request, (token, client, adminToken) -> () -> service().waiting(token, client, adminToken));
    }

    /** 200 {number, whatsapp, givenAt}, all null without a number; 404 once the ride no longer waits; 429 past the day's limit. */
    @GetMapping(path = "/api/v1/admin/silent-arrivals/{rideId}/contact", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ContactNumbers.Shown> contact(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        return read(request, (token, client, adminToken) -> () -> service().contact(token, client, adminToken, id));
    }

    private interface Reading<T> { Supplier<T> with(char[] token, String client, char[] adminToken); }
    private <T> ResponseEntity<T> read(HttpServletRequest request, Reading<T> reading) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            T answer = AdminAccessController.invoke(reading.with(token, MeRequestReader.client(request), adminToken));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(answer);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private SilentArrivals service() {
        var service = arrivals.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
