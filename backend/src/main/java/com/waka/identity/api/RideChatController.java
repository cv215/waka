package com.waka.identity.api;

import com.waka.identity.files.FileException;
import com.waka.identity.files.RideChatService;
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
import java.util.function.Supplier;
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
 * Founder, 9 December 2026: the messages of a city ride between its client and its driver (text and photos), so that
 * no phone number has to circulate. Only the ride's two parties; never a public link.
 */
@RestController
public final class RideChatController {
    private static final JsonFactory JSON = new JsonFactory();
    /** 300 characters, each at most a six-byte JSON escape, plus the field name. */
    private static final int MAX_JSON = 2048;
    private final ObjectProvider<RideChatService> services;
    public RideChatController(ObjectProvider<RideChatService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/rides/{rideId}/messages", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<RideChatService.MessageView>> messages(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        MeRequestReader.emptyGet(request);
        return call(request, HttpStatus.OK, (token, client) -> service().messages(token, client, id));
    }

    /** Body {text}; Idempotency-Key. A phone number, a link or an e-mail address: 422 CONTACT_BLOCKED. */
    @PostMapping(path = "/api/v1/rides/{rideId}/messages", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideChatService.MessageView> send(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        UUID key = LoginRequestReader.key(request);
        String text = text(request);
        return call(request, HttpStatus.CREATED, (token, client) -> service().send(token, client, id, key, text));
    }

    /** A JPEG or PNG photo (raw body, 10 MB at most); Idempotency-Key. Re-encoded without metadata. */
    @PostMapping(path = "/api/v1/rides/{rideId}/photos", consumes = { MediaType.IMAGE_JPEG_VALUE, MediaType.IMAGE_PNG_VALUE },
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideChatService.MessageView> photo(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        UUID key = LoginRequestReader.key(request);
        String type = VehiclePhotoController.imageType(request);
        byte[] body = VehiclePhotoController.imageBody(request);
        try {
            return call(request, HttpStatus.CREATED, (token, client) -> service().sendPhoto(token, client, id, key, type, body));
        } finally { Arrays.fill(body, (byte) 0); }
    }

    @GetMapping(path = "/api/v1/rides/{rideId}/messages/{messageId}/photo", produces = MediaType.IMAGE_JPEG_VALUE)
    public ResponseEntity<byte[]> photoContent(@PathVariable String rideId, @PathVariable String messageId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId), message = LoginRequestReader.uuid(messageId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            byte[] jpeg = invoke(() -> service().photo(token, client, id, message)).jpeg();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.IMAGE_JPEG)
                    .header("X-Content-Type-Options", "nosniff")
                    .header("Content-Security-Policy", "default-src 'none'; sandbox").body(jpeg);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Founder, 30 December 2026: the client left something in the car, the driver's phone rings. No body; Idempotency-Key. */
    @PostMapping(path = "/api/v1/rides/{rideId}/rings", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RideChatService.RingView> ring(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        if (request.getQueryString() != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        UUID key = LoginRequestReader.key(request);
        return call(request, HttpStatus.CREATED, (token, client) -> service().ring(token, client, id, key));
    }

    /** The caller's rides that ended less than 30 minutes ago: both parties still reach each other. */
    @GetMapping(path = "/api/v1/me/after-rides", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<RideChatService.AfterRide>> afterRides(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, HttpStatus.OK, (token, client) -> service().afterRides(token, client));
    }

    /** Exactly {"text": "..."}: nothing else is read. */
    private static String text(HttpServletRequest request) throws IOException {
        byte[] bytes = request.getInputStream().readNBytes(MAX_JSON + 1);
        try {
            if (bytes.length > MAX_JSON) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT || parser.nextToken() != JsonToken.PROPERTY_NAME
                        || !"text".equals(parser.getString()) || parser.nextToken() != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                String text = parser.getString();
                if (parser.nextToken() != JsonToken.END_OBJECT || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return text;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private interface Call<T> { T apply(char[] token, String client); }
    private <T> ResponseEntity<T> call(HttpServletRequest request, HttpStatus status, Call<T> call) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.status(status).cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }
    private RideChatService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (FileException error) {
            throw VehiclePhotoController.fileError(error);
        }
    }
}
