package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.KeyFilePieces;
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
 * K90 (founder, 24 December 2026): the pieces the daily reminder of a driver file names first. Read by every examiner
 * (ADMISSION), changed by the founder, the deputy and the chief examiner; anyone else gets 403 ACTION_NOT_ALLOWED.
 */
@RestController
public final class KeyFilePiecesController {
    private static final String ROUTE = "/api/v1/admin/settings/key-file-pieces";
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<KeyFilePieces> services;
    public KeyFilePiecesController(ObjectProvider<KeyFilePieces> services) { this.services = services; }

    @GetMapping(path = ROUTE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<KeyFilePieces.View> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return authenticated(request, (token, client, admin) -> service().settings(token, client, admin));
    }

    /** Exactly {@code {"pieces": ["IDENTITY", ...]}}, known codes, each once, in order, and an Idempotency-Key. */
    @PutMapping(path = ROUTE, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<KeyFilePieces.View> change(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        List<String> pieces = read(request);
        return authenticated(request, (token, client, admin) -> service().change(token, client, admin, key, pieces));
    }

    private static List<String> read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(1025);
        if (bytes.length > 1024) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
            if (parser.nextToken() != JsonToken.START_OBJECT || parser.nextToken() != JsonToken.PROPERTY_NAME
                    || !"pieces".equals(parser.getString()) || parser.nextToken() != JsonToken.START_ARRAY) throw LoginRequestReader.invalid();
            List<String> pieces = new ArrayList<>();
            while (parser.nextToken() != JsonToken.END_ARRAY) {
                if (parser.currentToken() != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                pieces.add(parser.getString());
            }
            if (parser.nextToken() != JsonToken.END_OBJECT || parser.nextToken() != null) throw LoginRequestReader.invalid();
            return pieces;
        } catch (JacksonException | IllegalArgumentException hidden) {
            throw LoginRequestReader.invalid();
        }
    }

    private interface Call { KeyFilePieces.View apply(char[] token, String client, char[] adminToken); }

    private static ResponseEntity<KeyFilePieces.View> authenticated(HttpServletRequest request, Call call) {
        char[] token = MeRequestReader.bearer(request), adminToken = null;
        try {
            adminToken = AdminAccessController.adminToken(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(call.apply(token, MeRequestReader.client(request), adminToken));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        } finally {
            Arrays.fill(token, '\0');
            if (adminToken != null) Arrays.fill(adminToken, '\0');
        }
    }

    private KeyFilePieces service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
