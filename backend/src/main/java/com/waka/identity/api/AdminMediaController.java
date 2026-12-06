package com.waka.identity.api;

import com.waka.identity.files.MediaException;
import com.waka.identity.files.MediaLibrary;
import com.waka.identity.files.MediaSanitizer;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.List;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.multipart.MultipartFile;
import org.springframework.web.multipart.MultipartHttpServletRequest;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.web.util.WebUtils;

/**
 * E6 (founder, 5 December 2026), MEDIA: the shared media library. Upload in multipart/form-data with exactly the parts
 * {@code file} (one file) and {@code name} (one text), and an Idempotency-Key. The content is only ever a download:
 * attachment, nosniff, sandbox, never kept by a cache.
 */
@RestController
public final class AdminMediaController {
    static final String PATH = "/api/v1/admin/media";
    private final ObjectProvider<MediaLibrary> services;
    public AdminMediaController(ObjectProvider<MediaLibrary> services) { this.services = services; }

    @GetMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<MediaLibrary.MediaView>> list(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().list(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 201 with the new file, or 200 with the same file when the same key, name and bytes come again. */
    @PostMapping(path = PATH, consumes = MediaType.MULTIPART_FORM_DATA_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MediaLibrary.MediaView> upload(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        Enumeration<String> encodings = request.getHeaders("Content-Encoding");
        if (encodings != null && encodings.hasMoreElements()) {
            String value = encodings.nextElement();
            if (encodings.hasMoreElements() || !"identity".equalsIgnoreCase(value)) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        }
        UUID key = LoginRequestReader.key(request);
        MultipartHttpServletRequest multipart = WebUtils.getNativeRequest(request, MultipartHttpServletRequest.class);
        if (multipart == null) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        var files = multipart.getMultiFileMap();
        var fields = multipart.getParameterMap();
        List<MultipartFile> parts = files.get("file");
        String[] names = fields.get("name");
        if (files.size() != 1 || parts == null || parts.size() != 1 || fields.size() != 1 || names == null || names.length != 1) {
            throw LoginRequestReader.invalid();
        }
        MultipartFile part = parts.getFirst();
        // The size counted is the bytes actually read, whatever the part or the request announced.
        if (part.getSize() > MediaSanitizer.MAX_BYTES) throw tooLarge();
        byte[] bytes;
        try (InputStream in = part.getInputStream()) { bytes = in.readNBytes(MediaSanitizer.MAX_BYTES + 1); }
        try {
            if (bytes.length > MediaSanitizer.MAX_BYTES) throw tooLarge();
            String declaredType = part.getContentType(), fileName = part.getOriginalFilename(), name = names[0];
            char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
            try {
                String client = MeRequestReader.client(request);
                MediaLibrary.Upload upload = invoke(() -> service().upload(token, client, adminToken, key, name, bytes, declaredType, fileName));
                return ResponseEntity.status(upload.created() ? HttpStatus.CREATED : HttpStatus.OK).cacheControl(CacheControl.noStore())
                        .body(upload.item());
            } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    @GetMapping(path = PATH + "/{mediaId}/content")
    public ResponseEntity<byte[]> content(@PathVariable String mediaId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(mediaId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            MediaLibrary.Content content = invoke(() -> service().content(token, client, adminToken, id));
            return ResponseEntity.ok().contentType(MediaType.parseMediaType(content.contentType())).contentLength(content.bytes().length)
                    .header(HttpHeaders.CONTENT_DISPOSITION, ContentDisposition.attachment().filename(content.fileName()).build().toString())
                    .header("X-Content-Type-Options", "nosniff")
                    .header("Content-Security-Policy", "default-src 'none'; sandbox")
                    .header(HttpHeaders.CACHE_CONTROL, "private, no-store")
                    .body(content.bytes());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @DeleteMapping(path = PATH + "/{mediaId}")
    public ResponseEntity<Void> delete(@PathVariable String mediaId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(mediaId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            invoke(() -> { service().delete(token, client, adminToken, id); return Boolean.TRUE; });
            return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private static ProfileHttpException tooLarge() { return new ProfileHttpException(HttpStatus.CONTENT_TOO_LARGE, "MEDIA_TOO_LARGE"); }

    private MediaLibrary service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    /** The client and administrative sessions as on the other administration routes, then the library's own codes. */
    private static <T> T invoke(Supplier<T> operation) {
        return AdminAccessController.invoke(() -> {
            try { return operation.get(); }
            catch (MediaException error) { throw mediaError(error); }
        });
    }

    static ProfileHttpException mediaError(MediaException error) {
        HttpStatus status = switch (error.code()) {
            case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
            case NOT_AUTHORIZED, POST_NOT_ALLOWED -> HttpStatus.FORBIDDEN;
            case INVALID_ADMIN_SESSION -> HttpStatus.UNAUTHORIZED;
            case NOT_FOUND -> HttpStatus.NOT_FOUND;
            case UNSUPPORTED_MEDIA -> HttpStatus.UNSUPPORTED_MEDIA_TYPE;
            case MEDIA_TOO_LARGE -> HttpStatus.CONTENT_TOO_LARGE;
            case IMAGE_TOO_BIG -> HttpStatus.UNPROCESSABLE_CONTENT;
            case TOO_MANY_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
            case MEDIA_LIBRARY_FULL -> HttpStatus.INSUFFICIENT_STORAGE;
            case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
            case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
        };
        String code = switch (error.code()) {
            case NOT_AUTHORIZED -> "ACTION_NOT_ALLOWED";
            case NOT_FOUND -> "RESOURCE_NOT_FOUND";
            default -> error.code().name();
        };
        return new ProfileHttpException(status, code, error.retryAfterSeconds());
    }
}
