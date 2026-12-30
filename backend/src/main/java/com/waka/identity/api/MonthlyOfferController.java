package com.waka.identity.api;

import com.waka.finance.MonthlyOffers;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Set;
import java.util.UUID;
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
 * K88: « Mes offres sur mesure ». A passenger reads their own month and offer, and turns it on or off; the team reads the
 * totals, and the founder answers for the month's budget. Nobody ever sends an amount nor whose month it is.
 */
@RestController
public final class MonthlyOfferController {
    private static final Set<String> ANSWERS = Set.of("on", "off"), DECISIONS = Set.of("accept", "refuse", "stop");
    private final ObjectProvider<MonthlyOffers> services;
    public MonthlyOfferController(ObjectProvider<MonthlyOffers> services) { this.services = services; }

    @GetMapping(path = "/api/v1/me/monthly-offer", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MonthlyOffers.View> mine(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return own(request, (service, token, client) -> service.mine(token, client));
    }

    /** Body {consent: on|off}: the caller's own agreement. */
    @PutMapping(path = "/api/v1/me/monthly-offer", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MonthlyOffers.View> agree(HttpServletRequest request) throws IOException {
        String consent = LoginRequestReader.body(request, Set.of("consent")).get("consent");
        if (!ANSWERS.contains(consent)) throw LoginRequestReader.invalid();
        return own(request, (service, token, client) -> service.agree(token, client, "on".equals(consent)));
    }

    @GetMapping(path = "/api/v1/admin/monthly-offers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MonthlyOffers.Overview> overview(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return admin(request, (token, client, adminToken) -> service().overview(token, client, adminToken));
    }

    /** Body {decision: accept|refuse|stop}: the founder's answer about the month's budget. */
    @PostMapping(path = "/api/v1/admin/monthly-offers/{offerId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MonthlyOffers.Campaign> decide(@PathVariable String offerId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(offerId);
        String decision = LoginRequestReader.body(request, Set.of("decision")).get("decision");
        if (!DECISIONS.contains(decision)) throw LoginRequestReader.invalid();
        return admin(request, (token, client, adminToken) -> service().decide(token, client, adminToken, id, decision));
    }

    private interface Own { MonthlyOffers.View apply(MonthlyOffers service, char[] token, String client); }
    private ResponseEntity<MonthlyOffers.View> own(HttpServletRequest request, Own call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(call.apply(service(), token, client));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } finally { Arrays.fill(token, '\0'); }
    }
    private interface Team<T> { T apply(char[] token, String client, char[] adminToken); }
    private static <T> ResponseEntity<T> admin(HttpServletRequest request, Team<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(AdminAccessController.invoke(() -> call.apply(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private MonthlyOffers service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
