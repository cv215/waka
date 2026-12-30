package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.ContactNumbers;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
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

/**
 * K100 (founder, 26 December 2026): the number the team can call a person back on, WhatsApp for preference. Each person
 * reads and changes their own; the examiners (ADMISSION) read one at a time. Never kept by a cache.
 */
@RestController
public final class ContactNumberController {
    private static final String MINE = "/api/v1/me/contact-number";
    private interface Asked<T> { T of(ContactNumbers service, char[] token, String client, char[] adminToken); }
    private final ObjectProvider<ContactNumbers> services;
    public ContactNumberController(ObjectProvider<ContactNumbers> services) { this.services = services; }

    @GetMapping(path = MINE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ContactNumbers.View> mine(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return answer(request, false, (service, token, client, none) -> service.mine(token, client));
    }

    /** Exactly {number, whatsapp: "yes" | "no"}. */
    @PutMapping(path = MINE, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ContactNumbers.View> give(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.body(request, Set.of("number", "whatsapp"));
        String number = body.get("number"), whatsapp = body.get("whatsapp");
        if (!"yes".equals(whatsapp) && !"no".equals(whatsapp)) throw LoginRequestReader.invalid();
        return answer(request, false, (service, token, client, none) -> service.give(token, client, number, "yes".equals(whatsapp)));
    }

    @GetMapping(path = "/api/v1/admin/driver-applications/{applicationId}/contact-number", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ContactNumbers.Shown> ofApplication(@PathVariable String applicationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        MeRequestReader.emptyGet(request);
        return answer(request, true, (service, token, client, adminToken) -> service.ofApplication(token, client, adminToken, id));
    }

    @GetMapping(path = "/api/v1/admin/people/{accountId}/contact-number", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ContactNumbers.Shown> ofPerson(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        MeRequestReader.emptyGet(request);
        return answer(request, true, (service, token, client, adminToken) -> service.ofPerson(token, client, adminToken, id));
    }

    private <T> ResponseEntity<T> answer(HttpServletRequest request, boolean team, Asked<T> asked) {
        char[] token = MeRequestReader.bearer(request), adminToken = team ? AdminAccessController.adminToken(request) : new char[0];
        try {
            String client = MeRequestReader.client(request);
            ContactNumbers service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(asked.of(service, token, client, adminToken));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
}
