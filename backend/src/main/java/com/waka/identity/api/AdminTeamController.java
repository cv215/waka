package com.waka.identity.api;

import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.StaffPost;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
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
        Map<String, String> body = LoginRequestReader.emailBody(request, Set.of("email", "post", "level"));
        StaffPost post = post(body.get("post"));
        StaffPost.Level level = level(body.get("level"));
        String email = body.get("email");
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().invite(token, client, adminToken, email, post, level)));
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
        Map<String, String> body = LoginRequestReader.body(request, Set.of("post", "level"));
        StaffPost post = post(body.get("post"));
        StaffPost.Level level = level(body.get("level"));
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(AdminAccessController.invoke(() -> team().changePost(token, client, adminToken, id, post, level)));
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
