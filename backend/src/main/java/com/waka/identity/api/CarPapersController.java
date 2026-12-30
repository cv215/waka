package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.CarPapers;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** K99 (founder, 26 December 2026): the examiners (ADMISSION) read the expired papers of the approved drivers' cars. */
@RestController
public final class CarPapersController {
    private final ObjectProvider<CarPapers> services;
    public CarPapersController(ObjectProvider<CarPapers> services) { this.services = services; }

    @GetMapping(path = "/api/v1/admin/expired-car-papers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<CarPapers.Expired>> expired(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        LoginRequestReader.singleHeader(request, "Authorization");
        if (request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            CarPapers service = services.getIfAvailable();
            if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.expired(token, client, adminToken));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
}
