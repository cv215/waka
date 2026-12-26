package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.notifications.OrderedRideNotices;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** K102 (founder, 26 December 2026): the driver's own switch for « une course vient d'être commandée ». */
@RestController
public final class OrderedRideNoticeController {
    private static final String PATH = "/api/v1/driver/order-alert-settings";
    private interface Asked { boolean of(OrderedRideNotices service, char[] token, String client); }
    private final ObjectProvider<OrderedRideNotices> services;
    public OrderedRideNoticeController(ObjectProvider<OrderedRideNotices> services) { this.services = services; }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Boolean>> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return answer(request, OrderedRideNotices::on);
    }

    /** Exactly {orderAlerts: "on" | "off"}. */
    @PutMapping(path = PATH, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Boolean>> change(HttpServletRequest request) throws IOException {
        String value = LoginRequestReader.body(request, Set.of("orderAlerts")).get("orderAlerts");
        if (!"on".equals(value) && !"off".equals(value)) throw LoginRequestReader.invalid();
        return answer(request, (service, token, client) -> service.change(token, client, "on".equals(value)));
    }

    private ResponseEntity<Map<String, Boolean>> answer(HttpServletRequest request, Asked asked) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            OrderedRideNotices service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("orderAlerts", asked.of(service, token, client)));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } finally { Arrays.fill(token, '\0'); }
    }
}
