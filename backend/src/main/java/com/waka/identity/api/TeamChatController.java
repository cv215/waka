package com.waka.identity.api;

import com.waka.identity.admin.TeamChat;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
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
 * K114. Founder, 31 December 2026: the messages of the team, in the administration. Any agent; which conversations are his is
 * worked out by {@link TeamChat} at each call, and any other is 404. Problem+json errors, never kept by a cache.
 */
@RestController
public final class TeamChatController {
    private static final String ROOT = "/api/v1/admin/team-chat", ONE = ROOT + "/{conversation}";
    /** 2 000 characters, each written as an escape at worst. */
    private static final int MAX_TEXT_BODY = 26_000, MAX_READ_BODY = 100;
    private static final Pattern QUERY = Pattern.compile("(before)=([1-9][0-9]{0,17})|(known)=([0-9]{1,18}-[0-9]{1,18}-[0-9]{1,18})");
    private final ObjectProvider<TeamChat> services;
    public TeamChatController(ObjectProvider<TeamChat> services) { this.services = services; }

    @GetMapping(path = ROOT, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.Home> home(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return ok(with(request, (token, client, admin) -> service().home(token, client, admin)));
    }

    /** The number on the bubble: {@code {count}}. */
    @GetMapping(path = ROOT + "/unread", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.Unread> unread(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return ok(with(request, (token, client, admin) -> service().unread(token, client, admin)));
    }

    /** The latest ones; {@code ?before=} a message's number, the older ones; {@code ?known=} the last stamp, 204 when nothing changed. */
    @GetMapping(path = ONE + "/messages", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.MessagesView> messages(@PathVariable String conversation, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation);
        String query = request.getQueryString();
        Matcher asked = query == null ? null : QUERY.matcher(query);
        if (asked != null && !asked.matches() || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        Long before = asked == null || asked.group(1) == null ? null : Long.valueOf(asked.group(2));
        String known = asked == null ? null : asked.group(4);
        var messages = with(request, (token, client, admin) -> service().messages(token, client, admin, id, before, known));
        return messages == null ? empty() : ok(messages);
    }

    /** Exactly {@code {"text"}}; Idempotency-Key. */
    @PostMapping(path = ONE + "/messages", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.MessageView> send(@PathVariable String conversation, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation), key = LoginRequestReader.key(request);
        String text = ExactBody.read(request, MAX_TEXT_BODY, Map.of("text", ExactBody.Type.TEXT)).text("text");
        return created(with(request, (token, client, admin) -> service().send(token, client, admin, id, key, text)));
    }

    /** A JPEG or PNG picture (raw body, 10 MB at most); Idempotency-Key. Made again without its hidden data. */
    @PostMapping(path = ONE + "/pictures", consumes = { MediaType.IMAGE_JPEG_VALUE, MediaType.IMAGE_PNG_VALUE }, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.MessageView> sendPicture(@PathVariable String conversation, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation), key = LoginRequestReader.key(request);
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String type = VehiclePhotoController.imageType(request);
        byte[] body = VehiclePhotoController.imageBody(request);
        try {
            return created(with(request, (token, client, admin) -> service().sendPicture(token, client, admin, id, key, type, body)));
        } finally { Arrays.fill(body, (byte) 0); }
    }

    @GetMapping(path = ONE + "/messages/{message}/picture", produces = MediaType.IMAGE_JPEG_VALUE)
    public ResponseEntity<byte[]> picture(@PathVariable String conversation, @PathVariable String message, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation), one = LoginRequestReader.uuid(message);
        MeRequestReader.emptyGet(request);
        byte[] jpeg = with(request, (token, client, admin) -> service().picture(token, client, admin, id, one)).jpeg();
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.IMAGE_JPEG)
                .header("X-Content-Type-Options", "nosniff")
                .header("Content-Security-Policy", "default-src 'none'; sandbox").body(jpeg);
    }

    /** Taken back: one's own, or anybody's for the founder. No body. */
    @PostMapping(path = ONE + "/messages/{message}/removals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TeamChat.MessageView> remove(@PathVariable String conversation, @PathVariable String message, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation), one = LoginRequestReader.uuid(message);
        LoginRequestReader.emptyBody(request);
        return ok(with(request, (token, client, admin) -> service().remove(token, client, admin, id, one)));
    }

    /** Exactly {@code {"upTo": "123"}}, the number of the last message shown. 204. */
    @PostMapping(path = ONE + "/reads", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> read(@PathVariable String conversation, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(conversation);
        String upTo = ExactBody.read(request, MAX_READ_BODY, Map.of("upTo", ExactBody.Type.TEXT)).text("upTo");
        if (!upTo.matches("[1-9][0-9]{0,17}")) throw LoginRequestReader.invalid();
        with(request, (token, client, admin) -> { service().read(token, client, admin, id, Long.parseLong(upTo)); return null; });
        return empty();
    }

    private interface Call<T> { T run(char[] token, String client, char[] adminToken); }
    private static <T> T with(HttpServletRequest request, Call<T> call) {
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return AdminAccessController.invoke(() -> call.run(token, client, adminToken));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
    private static <T> ResponseEntity<T> created(T body) { return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(body); }
    private static <T> ResponseEntity<T> empty() { return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build(); }
    private TeamChat service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
