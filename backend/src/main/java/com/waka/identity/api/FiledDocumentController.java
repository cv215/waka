package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.FiledDocuments;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * K101 (founder, 26 December 2026): the documents sent, filed by lot (drivers, clients), town and person, for the examiners
 * (ADMISSION). The content itself opens by the routes that already check and journal it. Never kept by a cache.
 */
@RestController
public final class FiledDocumentController {
    private static final String LOTS = "/api/v1/admin/filed-documents";
    private interface Asked<T> { T of(FiledDocuments service, char[] token, String client, char[] adminToken); }
    private final ObjectProvider<FiledDocuments> services;
    public FiledDocumentController(ObjectProvider<FiledDocuments> services) { this.services = services; }

    @GetMapping(path = LOTS, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FiledDocuments.Folders> folders(HttpServletRequest request) throws IOException {
        return answer(request, FiledDocuments::folders);
    }

    @GetMapping(path = LOTS + "/{lot}/{city}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FiledDocuments.People> people(@PathVariable String lot, @PathVariable String city, HttpServletRequest request) throws IOException {
        return answer(request, (service, token, client, adminToken) -> service.people(token, client, adminToken, lot, city));
    }

    @GetMapping(path = "/api/v1/admin/people/{accountId}/filed-documents", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FiledDocuments.Sheet> of(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        return answer(request, (service, token, client, adminToken) -> service.of(token, client, adminToken, id));
    }

    private <T> ResponseEntity<T> answer(HttpServletRequest request, Asked<T> asked) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            FiledDocuments service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(asked.of(service, token, client, adminToken));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
}
