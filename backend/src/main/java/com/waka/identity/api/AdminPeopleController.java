package com.waka.identity.api;

import com.waka.identity.admin.GivenSponsors;
import com.waka.identity.admin.PeopleDirectory;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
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
 * « Personnes » (founder, 21 December 2026), the super administrator and ASSISTANCE. The list and the search are a POST: a
 * name or an address searched never travels in a URL, which servers and browsers write down. Both proofs on both routes;
 * problem+json errors, never kept by a cache; 429 with Retry-After past the agent's daily count.
 */
@RestController
public final class AdminPeopleController {
    private static final String PATH = "/api/v1/admin/people";
    private final ObjectProvider<PeopleDirectory> services;
    public AdminPeopleController(ObjectProvider<PeopleDirectory> services) { this.services = services; }

    /** 200 a page of the people; the body is {@code {"filter": "all", "search": "...", "cursor": "..."}}, the last two optional. */
    @PostMapping(path = PATH, consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PeopleDirectory.People> list(HttpServletRequest request) throws IOException {
        var asked = LoginRequestReader.searchBody(request, Set.of("filter"), Set.of("search", "cursor"));
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().list(token, client, adminToken, asked.get("filter"), asked.get("search"), asked.get("cursor"))));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** 200 the whole sheet; 404 RESOURCE_NOT_FOUND for an unknown or closed account, or one out of the agent's reach. */
    @GetMapping(path = PATH + "/{accountId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PeopleDirectory.PersonSheet> sheet(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> service().sheet(token, client, adminToken, id)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** K119, the founder only. Body {sponsor}, a code or an account identifier: their name, and whether they may sponsor this person. */
    @PostMapping(path = PATH + "/{accountId}/sponsor-lookups", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<GivenSponsors.Sponsor> lookSponsor(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        return sponsor(accountId, request, false);
    }

    /** K119, the founder only. Body {sponsor}: gives this person a sponsor, for good. */
    @PostMapping(path = PATH + "/{accountId}/sponsors", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<GivenSponsors.Sponsor> giveSponsor(@PathVariable String accountId, HttpServletRequest request) throws IOException {
        return sponsor(accountId, request, true);
    }

    private ResponseEntity<GivenSponsors.Sponsor> sponsor(String accountId, HttpServletRequest request, boolean give) throws IOException {
        UUID id = LoginRequestReader.uuid(accountId);
        String chosen = LoginRequestReader.body(request, Set.of("sponsor")).get("sponsor");
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(AdminAccessController.invoke(() -> give ? service().sponsors().give(token, client, adminToken, id, chosen)
                    : service().sponsors().look(token, client, adminToken, id, chosen)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private PeopleDirectory service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
}
