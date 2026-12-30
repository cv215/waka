package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Arrays;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/**
 * The founder's private notebook (fees, papers to obtain, decisions waiting), shown to him, and to whoever he
 * gave FOUNDER_NOTES to (K106). The text never ships in the public repository or in the administration bundle: it is a
 * file installed on the server beside the configuration, read only after the administrative session and the grant
 * are checked. The path comes from the configuration, never from the request.
 */
@RestController
public final class AdminFounderNotesController {
    static final int MAX_BYTES = 256 * 1024;
    public record FounderNotes(boolean present, String text, Instant updatedAt) { }

    private final ObjectProvider<PersistentAdminService> services;
    private final Path file;

    public AdminFounderNotesController(ObjectProvider<PersistentAdminService> services,
            @Value("${waka.founder-notes:/etc/waka/carnet-fondateur.md}") String file) {
        this.services = services;
        this.file = Path.of(file);
    }

    @GetMapping(path = "/api/v1/admin/founder-notes", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<FounderNotes> notes(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            AdminAccessController.invoke(() -> {
                AdminException.Code refusal = service().withAdmin(token, client, adminToken, AdminFunction.FOUNDER_NOTES,
                        (session, context) -> { service().founderNotesRead(context); return null; }, code -> code);
                if (refusal != null) throw new AdminException(refusal);
                return Boolean.TRUE;
            });
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(read());
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Missing file: an empty answer. Too large, a link, not UTF-8 or unreadable: refused, nothing partial is shown. */
    private FounderNotes read() {
        if (!Files.exists(file, LinkOption.NOFOLLOW_LINKS)) return new FounderNotes(false, "", null);
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw unavailable();
        try (InputStream in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
            byte[] bytes = in.readNBytes(MAX_BYTES + 1);
            if (bytes.length > MAX_BYTES) throw unavailable();
            String text = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString();
            return new FounderNotes(true, text,
                    Files.getLastModifiedTime(file, LinkOption.NOFOLLOW_LINKS).toInstant().truncatedTo(ChronoUnit.SECONDS));
        } catch (CharacterCodingException error) {
            throw unavailable();
        } catch (IOException error) {
            throw unavailable();
        }
    }

    private static ResponseStatusException unavailable() { return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE); }

    private PersistentAdminService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
}
