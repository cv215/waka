package com.waka.identity.api;

import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.Commercials;
import com.waka.identity.admin.StaffPost;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.EnumSet;
import java.util.Map;
import java.util.Set;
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

/**
 * K42 (founder, 4 December 2026): the team page. Every route needs the client session, the administrative session and
 * TEAM; what each person may give, change or remove is decided by the service, never by the page.
 */
@RestController
public final class AdminTeamController {
    private final ObjectProvider<AdminTeam> teams;
    public AdminTeamController(ObjectProvider<AdminTeam> teams) { this.teams = teams; }

    @GetMapping(path = "/api/v1/admin/team", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.TeamView> team(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().team(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @PostMapping(path = "/api/v1/admin/team/invitations", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.InvitationView> invite(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.searchBody(request, Set.of("email", "post", "level"), Set.of("city", "commercialId"));
        StaffPost post = post(body.get("post"));
        StaffPost.Level level = level(body.get("level"));
        String email = body.get("email"), city = city(body.get("city"));
        UUID commercial = body.containsKey("commercialId") ? LoginRequestReader.uuid(body.get("commercialId")) : null;
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().invite(token, client, adminToken, email, post, level, city, commercial)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @PostMapping(path = "/api/v1/admin/team/invitations/{invitationId}/cancellations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.InvitationView> cancel(@PathVariable String invitationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(invitationId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().cancel(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @PostMapping(path = "/api/v1/admin/team/members/{accountId}/post-changes", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.MemberView> change(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("post", "level"), Set.of("city"));
        StaffPost post = post(body.get("post"));
        StaffPost.Level level = level(body.get("level"));
        String city = city(body.get("city"));
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().changePost(token, client, adminToken, id, post, level, city)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    @PostMapping(path = "/api/v1/admin/team/members/{accountId}/removals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.MemberView> remove(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().remove(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** K119. Body {action: pause|resume}: every access of the member ends at once, or the same ones come back. */
    @PostMapping(path = "/api/v1/admin/team/members/{accountId}/pauses", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.MemberView> pause(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        String action = LoginRequestReader.body(request, Set.of("action")).get("action");
        if (!Set.of("pause", "resume").contains(action)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().pause(token, client, adminToken, id, "pause".equals(action))));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * K119, the founder only. Body {post, level, functions, save}: what the post opens from now on, names separated by commas;
     * {@code save} « false » only says who would gain or lose an access.
     */
    @PostMapping(path = "/api/v1/admin/team/posts", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTeam.PostSetting> setPost(HttpServletRequest request) throws IOException {
        Map<String, String> body = LoginRequestReader.textBody(request, Set.of("post", "level", "functions", "save"));
        StaffPost post = post(body.get("post"));
        StaffPost.Level level = level(body.get("level"));
        Set<AdminFunction> functions = functions(body.get("functions"));
        if (!Set.of("true", "false").contains(body.get("save"))) throw LoginRequestReader.invalid();
        boolean save = Boolean.parseBoolean(body.get("save"));
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().setPost(token, client, adminToken, post, level, functions, save)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private static Set<AdminFunction> functions(String names) {
        EnumSet<AdminFunction> functions = EnumSet.noneOf(AdminFunction.class);
        for (String name : names.split(",", -1)) {
            try { if (!functions.add(AdminFunction.valueOf(name))) throw LoginRequestReader.invalid(); }
            catch (IllegalArgumentException unknown) { throw LoginRequestReader.invalid(); }
        }
        return functions;
    }
    private static String city(String value) {
        if (value != null && !Commercials.CITIES.contains(value)) throw LoginRequestReader.invalid();
        return value;
    }
    private static StaffPost post(String value) {
        StaffPost post = StaffPost.parse(value);
        if (post == null) throw LoginRequestReader.invalid();
        return post;
    }
    private static StaffPost.Level level(String value) {
        StaffPost.Level level = StaffPost.parseLevel(value);
        if (level == null) throw LoginRequestReader.invalid();
        return level;
    }
    private AdminTeam team() {
        var team = teams.getIfAvailable();
        if (team == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return team;
    }
}
