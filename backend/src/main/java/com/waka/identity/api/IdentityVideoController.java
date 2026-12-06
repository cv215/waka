package com.waka.identity.api;

import com.waka.identity.files.FileException;
import com.waka.identity.files.IdentityVideoService;
import com.waka.identity.files.VideoSanitizer;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.List;
import java.util.Set;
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

/**
 * Identity video (founder, 6 December 2026). The owner sends the raw video ({@code video/mp4}, {@code video/quicktime}
 * or {@code video/webm}, 10 MiB at most) with an {@code Idempotency-Key} and the consent header; examiners list,
 * watch (never by a public link, never cached) and decide.
 */
@RestController
public final class IdentityVideoController {
    static final String CONSENT = "X-Waka-Consent";
    private final ObjectProvider<IdentityVideoService> services;
    public IdentityVideoController(ObjectProvider<IdentityVideoService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/identity-video", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<IdentityVideoService.Status> status(HttpServletRequest request) throws IOException {
        noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().status(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/identity-video", consumes = { "video/mp4", "video/quicktime", "video/webm" },
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<IdentityVideoService.Status> upload(HttpServletRequest request) throws IOException {
        noQuery(request);
        UUID key = LoginRequestReader.key(request);
        String type = LoginRequestReader.singleHeader(request, "Content-Type");
        if (!VideoSanitizer.TYPES.contains(type)) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        String consent = consent(request);
        announced(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            // Security review of 7 December (point 4): the session and the quota before a single byte of the video is read.
            invoke(() -> { service().admit(token, client, key); return null; });
            byte[] body = body(request);
            try {
                var status = invoke(() -> service().upload(token, client, key, consent, type, body));
                return ResponseEntity.status(status.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED)
                        .cacheControl(CacheControl.noStore()).body(status);
            } finally { Arrays.fill(body, (byte) 0); }
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/identity-videos", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<IdentityVideoService.QueueItem>> queue(HttpServletRequest request) throws IOException {
        noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().queue(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/identity-videos/{videoId}/content", produces = { "video/mp4", "video/webm" })
    public ResponseEntity<byte[]> content(@PathVariable String videoId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(videoId);
        noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var content = invoke(() -> service().examinationContent(token, client, adminToken, id));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .contentType(MediaType.parseMediaType("webm".equals(content.container()) ? "video/webm" : "video/mp4"))
                    .header("X-Content-Type-Options", "nosniff")
                    .header("Content-Security-Policy", "default-src 'none'; sandbox")
                    .header("Content-Disposition", "inline").body(content.bytes());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @PostMapping(path = "/api/v1/admin/identity-videos/{videoId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<IdentityVideoService.Decision> decide(@PathVariable String videoId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(videoId);
        noQuery(request);
        UUID key = LoginRequestReader.key(request);
        var fields = LoginRequestReader.body(request, Set.of("action", "reasonCode"));
        String reason = fields.get("reasonCode").isEmpty() ? null : fields.get("reasonCode");
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().decide(token, client, adminToken, id, key, fields.get("action"), reason)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** No parameter in the address: whose video it is comes from the session alone. */
    static void noQuery(HttpServletRequest request) {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
    }
    private static String consent(HttpServletRequest request) {
        Enumeration<String> values = request.getHeaders(CONSENT);
        if (values == null || !values.hasMoreElements()) return null;
        String value = values.nextElement();
        if (values.hasMoreElements() || value.length() > 64) throw LoginRequestReader.invalid();
        return value;
    }
    /** What the request announces, checked without reading it. */
    private static void announced(HttpServletRequest request) {
        Enumeration<String> encodings = request.getHeaders("Content-Encoding");
        if (encodings != null && encodings.hasMoreElements()) {
            String value = encodings.nextElement();
            if (encodings.hasMoreElements() || !"identity".equalsIgnoreCase(value)) {
                throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
            }
        }
        long declared = request.getContentLengthLong();
        if (declared > VideoSanitizer.MAX_BYTES) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
    }
    private static byte[] body(HttpServletRequest request) throws IOException {
        byte[] body = request.getInputStream().readNBytes(VideoSanitizer.MAX_BYTES + 1);
        if (body.length > VideoSanitizer.MAX_BYTES) {
            Arrays.fill(body, (byte) 0);
            throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        }
        return body;
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
    private IdentityVideoService service() {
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
