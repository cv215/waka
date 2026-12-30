package com.waka.identity.api;

import com.waka.identity.admin.SupportMailbox;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * Founder, 13 December 2026: the assistance mailbox (assistance@ouimoon.com) in the administration, for the holders of
 * SUPPORT_MAIL, and the signed deliveries of the mail Worker.
 * <ul>
 *   <li>{@code GET /api/v1/admin/support-mail/threads[?before=]}: the conversations, the latest first.</li>
 *   <li>{@code GET .../threads/{id}}: one conversation; {@code POST .../threads/{id}/replies} {@code {key,text}}: answers.</li>
 *   <li>{@code POST .../messages} {@code {key,to,subject,text}}: writes first to an address.</li>
 *   <li>{@code GET .../attachments/{id}}: an attachment, always downloaded, never shown by the browser as a page.</li>
 *   <li>{@code GET|POST .../access} {@code {accountId}}, {@code POST .../access/{grantId}/revocations} {@code {}}: who reads it.</li>
 *   <li>{@code POST /api/v1/support-mail/inbound}: a received e-mail, signed by the Worker (X-Ouimoon-Timestamp,
 *   X-Ouimoon-Signature); no session.</li>
 * </ul>
 */
@RestController
public final class SupportMailController {
    private static final String BASE = "/api/v1/admin/support-mail";
    private final ObjectProvider<SupportMailbox> services;
    public SupportMailController(ObjectProvider<SupportMailbox> services) { this.services = services; }

    @GetMapping(path = BASE + "/threads", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Inbox> threads(HttpServletRequest request) throws IOException {
        if (request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        Map<String, String> query = DriverWithdrawalController.query(request.getQueryString(), Set.of("before"));
        String before = query.get("before");
        return authenticated(request, (token, client, admin) -> service().threads(token, client, admin, before));
    }

    @GetMapping(path = BASE + "/threads/{id}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Conversation> conversation(@PathVariable String id, HttpServletRequest request) throws IOException {
        UUID thread = LoginRequestReader.uuid(id);
        LoginRequestReader.emptyBody(request);
        return authenticated(request, (token, client, admin) -> service().conversation(token, client, admin, thread));
    }

    @PostMapping(path = BASE + "/threads/{id}/replies", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Sent> reply(@PathVariable String id, HttpServletRequest request) throws IOException {
        UUID thread = LoginRequestReader.uuid(id);
        Map<String, String> body = LoginRequestReader.mailBody(request, Set.of("key", "text"));
        UUID key = LoginRequestReader.uuid(body.get("key"));
        String text = body.get("text");
        return authenticated(request, (token, client, admin) -> service().reply(token, client, admin, thread, key, text));
    }

    @PostMapping(path = BASE + "/messages", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Sent> compose(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.mailBody(request, Set.of("key", "to", "subject", "text"));
        UUID key = LoginRequestReader.uuid(body.get("key"));
        String to = body.get("to"), subject = body.get("subject"), text = body.get("text");
        return authenticated(request, (token, client, admin) -> service().compose(token, client, admin, key, to, subject, text));
    }

    @GetMapping(path = BASE + "/attachments/{id}")
    public ResponseEntity<byte[]> attachment(@PathVariable String id, HttpServletRequest request) throws IOException {
        UUID attachment = LoginRequestReader.uuid(id);
        LoginRequestReader.emptyBody(request);
        SupportMailbox.File file = authenticated(request, (token, client, admin) -> service().attachment(token, client, admin, attachment)).getBody();
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .contentType(MediaType.parseMediaType(file.type()))
                .header("X-Content-Type-Options", "nosniff")
                .header("Content-Security-Policy", "sandbox; default-src 'none'")
                .header("Content-Disposition", ContentDisposition.attachment().filename(file.fileName()).build().toString())
                .body(file.content());
    }

    @GetMapping(path = BASE + "/access", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Access> access(HttpServletRequest request) throws IOException {
        LoginRequestReader.emptyBody(request);
        return authenticated(request, (token, client, admin) -> service().access(token, client, admin));
    }

    @PostMapping(path = BASE + "/access", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.AccessMember> grant(HttpServletRequest request) throws IOException {
        UUID account = LoginRequestReader.uuid(LoginRequestReader.body(request, Set.of("accountId")).get("accountId"));
        return authenticated(request, (token, client, admin) -> service().grant(token, client, admin, account));
    }

    @PostMapping(path = BASE + "/access/{grantId}/revocations", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> revoke(@PathVariable String grantId, HttpServletRequest request) throws IOException {
        UUID grant = LoginRequestReader.uuid(grantId);
        LoginRequestReader.body(request, Set.of());
        authenticated(request, (token, client, admin) -> { service().revoke(token, client, admin, grant); return Boolean.TRUE; });
        return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
    }

    /** The Worker's delivery: the body is read only up to its limit, and only the signature opens it. */
    @PostMapping(path = "/api/v1/support-mail/inbound", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<SupportMailbox.Received> inbound(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        String timestamp = LoginRequestReader.singleHeader(request, "X-Ouimoon-Timestamp");
        String signature = LoginRequestReader.singleHeader(request, "X-Ouimoon-Signature");
        // Nothing is read for a request that cannot be the Worker's: wrong headers, or a body announced too large.
        if (timestamp == null || signature == null || !timestamp.matches("[0-9]{10}") || !signature.matches("[0-9a-f]{64}")) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        }
        if (request.getContentLengthLong() > SupportMailbox.MAX_INBOUND_BYTES) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        byte[] body = request.getInputStream().readNBytes(SupportMailbox.MAX_INBOUND_BYTES + 1);
        try {
            if (body.length > SupportMailbox.MAX_INBOUND_BYTES) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> service().receive(body, timestamp, signature)));
        } finally { Arrays.fill(body, (byte) 0); }
    }

    private interface Call<T> { T apply(char[] token, String client, char[] adminToken); }

    private static <T> ResponseEntity<T> authenticated(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = null;
        try {
            adminToken = AdminAccessController.adminToken(request);
            char[] admin = adminToken;
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> call.apply(token, client, admin)));
        } finally {
            Arrays.fill(token, '\0');
            if (adminToken != null) Arrays.fill(adminToken, '\0');
        }
    }

    private SupportMailbox service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
