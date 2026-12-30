package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.DriverFileSteps;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K94 (founder, 25 December 2026): what a driver gives before sending his file. Read by every examiner (ADMISSION), changed
 * by the founder alone; anyone else gets 403 ACTION_NOT_ALLOWED. The driver's app reads the same list on its own route.
 */
@RestController
public final class DriverFileStepsController {
    private static final String ROUTE = "/api/v1/admin/settings/driver-file-steps";
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<DriverFileSteps> services;
    public DriverFileStepsController(ObjectProvider<DriverFileSteps> services) { this.services = services; }

    @GetMapping(path = ROUTE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverFileSteps.View> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return authenticated(request, (token, client, admin) -> service().settings(token, client, admin));
    }

    /** For the driver's app: {@code {"beforeSending": [...]}}, the same for everyone. */
    @GetMapping(path = "/api/v1/me/driver-application/steps", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverFileSteps.Steps> steps(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service().steps(token, MeRequestReader.client(request)));
        } catch (SessionException error) {
            throw refused(error);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {@code {"before": ["brand", ...]}}, known codes, each once, identity and licence among them, and an Idempotency-Key. */
    @PutMapping(path = ROUTE, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverFileSteps.View> change(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        List<String> before = read(request);
        return authenticated(request, (token, client, admin) -> service().change(token, client, admin, key, before));
    }

    private static List<String> read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(2049);
        if (bytes.length > 2048) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
            if (parser.nextToken() != JsonToken.START_OBJECT || parser.nextToken() != JsonToken.PROPERTY_NAME
                    || !"before".equals(parser.getString()) || parser.nextToken() != JsonToken.START_ARRAY) throw LoginRequestReader.invalid();
            List<String> before = new ArrayList<>();
            while (parser.nextToken() != JsonToken.END_ARRAY) {
                if (parser.currentToken() != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                before.add(parser.getString());
            }
            if (parser.nextToken() != JsonToken.END_OBJECT || parser.nextToken() != null) throw LoginRequestReader.invalid();
            return before;
        } catch (JacksonException | IllegalArgumentException hidden) {
            throw LoginRequestReader.invalid();
        }
    }

    private interface Call { DriverFileSteps.View apply(char[] token, String client, char[] adminToken); }

    private static ResponseEntity<DriverFileSteps.View> authenticated(HttpServletRequest request, Call call) {
        char[] token = MeRequestReader.bearer(request), adminToken = null;
        try {
            adminToken = AdminAccessController.adminToken(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(call.apply(token, MeRequestReader.client(request), adminToken));
        } catch (SessionException error) {
            throw refused(error);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        } finally {
            Arrays.fill(token, '\0');
            if (adminToken != null) Arrays.fill(adminToken, '\0');
        }
    }

    private static ResponseStatusException refused(SessionException error) {
        return new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
    }
    private DriverFileSteps service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
