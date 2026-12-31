package com.waka.identity.api;

import com.waka.identity.files.CallException;
import com.waka.identity.files.RideCallService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K112 (founder, 30 and 31 December 2026): the voice call between a city ride's client and its driver, over the internet. These
 * routes only put the two phones in touch; the voice itself never comes here. Every answer is for this person and this phone.
 */
@RestController
public final class RideCallController {
    private static final JsonFactory JSON = new JsonFactory();
    /** 12 000 characters, and the ends of their lines written as JSON escapes. */
    private static final int MAX_JSON = 16_384;
    private final ObjectProvider<RideCallService> services;
    public RideCallController(ObjectProvider<RideCallService> services) { this.services = services; }

    /** The other phone rings. No body; Idempotency-Key. */
    @PostMapping(path = "/api/v1/rides/{rideId}/calls", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallView> place(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        noBody(request);
        UUID key = LoginRequestReader.key(request);
        return call(request, HttpStatus.CREATED, (token, phone) -> service().place(token, phone, id, key));
    }

    /** The calls of this ride that are over: who called, when, how it ended, how long. */
    @GetMapping(path = "/api/v1/rides/{rideId}/calls", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<RideCallService.PastCall>> past(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        MeRequestReader.emptyGet(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().past(token, phone, id));
    }

    /** What rings or goes on for this phone, and whether voice calls exist here. */
    @GetMapping(path = "/api/v1/me/call", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallNow> now(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().now(token, phone));
    }

    @GetMapping(path = "/api/v1/calls/{callId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallView> look(@PathVariable String callId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(callId);
        MeRequestReader.emptyGet(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().look(token, phone, id));
    }

    @PostMapping(path = "/api/v1/calls/{callId}/answers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallView> answer(@PathVariable String callId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(callId);
        noBody(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().answer(token, phone, id));
    }

    /** Body {description}: what this phone says to the other to connect; anything but one voice through our relay is a 400. */
    @PostMapping(path = "/api/v1/calls/{callId}/descriptions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallView> describe(@PathVariable String callId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(callId);
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String description = description(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().describe(token, phone, id, description));
    }

    @PostMapping(path = "/api/v1/calls/{callId}/ends", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideCallService.CallView> end(@PathVariable String callId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(callId);
        noBody(request);
        return call(request, HttpStatus.OK, (token, phone) -> service().end(token, phone, id));
    }

    private static void noBody(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
    }

    /** Exactly {"description": "..."}: nothing else is read. */
    private static String description(HttpServletRequest request) throws IOException {
        byte[] bytes = request.getInputStream().readNBytes(MAX_JSON + 1);
        try {
            if (bytes.length > MAX_JSON) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT || parser.nextToken() != JsonToken.PROPERTY_NAME
                        || !"description".equals(parser.getString()) || parser.nextToken() != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                String description = parser.getString();
                if (parser.nextToken() != JsonToken.END_OBJECT || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return description;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private interface Call<T> { T apply(char[] token, String phone); }
    private static <T> ResponseEntity<T> call(HttpServletRequest request, HttpStatus status, Call<T> call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            return ResponseEntity.status(status).cacheControl(CacheControl.noStore()).body(call.apply(token, MeRequestReader.client(request)));
        } catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (CallException error) {
            throw switch (error.code()) {
                case INVALID_REQUEST -> LoginRequestReader.invalid();
                case NOT_FOUND -> new ProfileHttpException(HttpStatus.NOT_FOUND, "RESOURCE_NOT_FOUND");
                case CALL_TOO_SOON -> new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, error.code().name());
                case CALLS_OFF -> new ProfileHttpException(HttpStatus.SERVICE_UNAVAILABLE, error.code().name());
                default -> new ProfileHttpException(HttpStatus.CONFLICT, error.code().name());
            };
        } finally { Arrays.fill(token, '\0'); }
    }
    private RideCallService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
