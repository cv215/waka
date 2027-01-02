package com.waka.identity.api;

import com.waka.identity.admin.AccountDevices;
import com.waka.identity.admin.AccountSuspensions;
import com.waka.identity.admin.AccountSuspensions.AccountSheet;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.GivenSponsors;
import com.waka.identity.admin.PeopleDirectory;
import com.waka.identity.admin.PeopleDirectory.*;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin »): the two routes of « Personnes »
 * take both proofs; the words searched travel in the body only, never in an address that a server writes down; refusals
 * keep their codes and repeat nothing of what was asked. Who may read, and how much, is proven on MySQL
 * (PeopleDirectoryMySqlVerificationTest).
 */
class AdminPeopleControllerTest {
    private static final String PEOPLE = "/api/v1/admin/people";
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID account = UUID.randomUUID();
    private final Instant day = Instant.parse("2026-12-20T09:30:00Z");
    private final People page = new People(List.of(new Person(account, "Marie Ngo", "ma…@gmail.com", "taxi", false, day, day, "active")), "1766223000000000_" + account,
            false, 20_000, new Totals(12, 9, 3, 1), 119);
    private final PersonSheet sheet = new PersonSheet(account, "Marie Ngo", "Marie", "marie.ngo@gmail.com", true, List.of("email", "google"), "taxi", day, day,
            List.of(new AccountDevices.Seen("iphone_home", "2026-12-20T09:30:00Z")),
            new AccountSheet(account, "active", true, false, null, new AccountSuspensions.Engagements(0, 0, 0), null, List.of()),
            new AsClient(4, 1, 2, 3_200, 500, 1_000, 0), new AsDriver("taxi", null, "approved", day, day, new Vehicle("Toyota", "Corolla", 2020, "Jaune", "CE 801-AB", 4),
                    true, day, day, null, 0, 7, 1, 9_000, 12_000, 3_000), new WithdrawalNumber(true, "31"), new Incidents(0, 1),
            List.of(new Trip("voyage", "driver", day, "Yaoundé, gare de Mvan", "Douala, Akwa", 3, 18_000, "published")), 59, null);
    private PeopleDirectory service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(PeopleDirectory.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("peopleDirectory", service);
        mvc = MockMvcBuilders.standaloneSetup(new AdminPeopleController(beans.getBeanProvider(PeopleDirectory.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theListAndTheSheetNeedBothProofsAndAreNeverCached() throws Exception {
        when(service.list(any(), eq(client), any(), eq("drivers"), isNull(), isNull())).thenReturn(page);
        when(service.sheet(any(), eq(client), any(), eq(account))).thenReturn(sheet);
        mvc.perform(asked("{\"filter\":\"drivers\"}")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.people[0].accountId").value(account.toString())).andExpect(jsonPath("$.people[0].name").value("Marie Ngo"))
                .andExpect(jsonPath("$.people[0].email").value("ma…@gmail.com")).andExpect(jsonPath("$.people[0].registeredAt").value("2026-12-20T09:30:00Z"))
                .andExpect(jsonPath("$.next").value("1766223000000000_" + account)).andExpect(jsonPath("$.totals.drivers").value(3))
                .andExpect(jsonPath("$.capReached").value(false)).andExpect(jsonPath("$.remaining").value(119));
        mvc.perform(proofs(get(PEOPLE + "/" + account))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.email").value("marie.ngo@gmail.com")).andExpect(jsonPath("$.signIn[1]").value("google"))
                .andExpect(jsonPath("$.devices[0].kind").value("iphone_home")).andExpect(jsonPath("$.account.state").value("active"))
                .andExpect(jsonPath("$.client.spentXaf").value(3_200)).andExpect(jsonPath("$.driver.vehicle.registration").value("CE 801-AB"))
                .andExpect(jsonPath("$.withdrawalNumber.lastDigits").value("31")).andExpect(jsonPath("$.incidents.against").value(1))
                .andExpect(jsonPath("$.latest[0].to").value("Douala, Akwa"));
        for (MockHttpServletRequestBuilder half : List.of(
                post(PEOPLE).contentType(MediaType.APPLICATION_JSON).content("{\"filter\":\"drivers\"}").header("Authorization", bearer).header("X-Waka-Client-Instance", client),
                post(PEOPLE).contentType(MediaType.APPLICATION_JSON).content("{\"filter\":\"drivers\"}").header("X-Waka-Admin-Session", adminToken).header("X-Waka-Client-Instance", client),
                get(PEOPLE + "/" + account).header("Authorization", bearer).header("X-Waka-Client-Instance", client),
                get(PEOPLE + "/" + account).header("X-Waka-Admin-Session", adminToken).header("X-Waka-Client-Instance", client))) {
            mvc.perform(half).andExpect(status().isUnauthorized());
        }
        verify(service, times(1)).list(any(), any(), any(), any(), any(), any());
        verify(service, times(1)).sheet(any(), any(), any(), any());
    }

    @Test void theWordsSearchedAndTheCursorTravelInTheBody() throws Exception {
        String cursor = "1766223000000000_" + account, longest = "é".repeat(254);
        when(service.list(any(), any(), any(), any(), any(), any())).thenReturn(page);
        mvc.perform(asked("{\"filter\":\"all\",\"search\":\"Hélène Nkoa\",\"cursor\":\"" + cursor + "\"}")).andExpect(status().isOk());
        verify(service).list(any(), eq(client), any(), eq("all"), eq("Hélène Nkoa"), eq(cursor));
        mvc.perform(asked("{\"filter\":\"all\",\"search\":\"" + longest + "\"}")).andExpect(status().isOk());
        verify(service).list(any(), eq(client), any(), eq("all"), eq(longest), isNull());
    }

    /** K119: the sponsor the founder gives. Who it is travels in the body, both proofs are needed, and each refusal has its code. */
    @Test void aSponsorIsLookedThenGivenByACodeInTheBody() throws Exception {
        var sponsors = mock(GivenSponsors.class);
        when(service.sponsors()).thenReturn(sponsors);
        UUID paul = UUID.randomUUID();
        when(sponsors.look(any(), any(), any(), eq(account), eq("ABCDEFGH"))).thenReturn(new GivenSponsors.Sponsor(paul, "Paul Etoa"));
        when(sponsors.give(any(), any(), any(), eq(account), eq("ABCDEFGH"))).thenReturn(new GivenSponsors.Sponsor(paul, "Paul Etoa"))
                .thenThrow(new AdminException(AdminException.Code.SPONSOR_ALREADY_SET)).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        for (String route : List.of("/sponsor-lookups", "/sponsors")) {
            mvc.perform(proofs(post(PEOPLE + "/" + account + route)).contentType(MediaType.APPLICATION_JSON).content("{\"sponsor\":\"ABCDEFGH\"}")).andExpect(status().isOk())
                    .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.name").value("Paul Etoa")).andExpect(jsonPath("$.accountId").value(paul.toString()));
            clearInvocations(sponsors);
            for (String bad : List.of("{}", "{\"sponsor\":null}", "{\"sponsor\":[\"ABCDEFGH\"]}", "{\"code\":\"ABCDEFGH\"}", "{\"sponsor\":\"ABCDEFGH\",\"accountId\":\"" + paul + "\"}", "[]")) {
                mvc.perform(proofs(post(PEOPLE + "/" + account + route)).contentType(MediaType.APPLICATION_JSON).content(bad)).andExpect(status().isBadRequest());
            }
            mvc.perform(proofs(post(PEOPLE + "/1" + route)).contentType(MediaType.APPLICATION_JSON).content("{\"sponsor\":\"ABCDEFGH\"}")).andExpect(status().isBadRequest());
            mvc.perform(proofs(get(PEOPLE + "/" + account + route))).andExpect(status().isMethodNotAllowed());
            mvc.perform(post(PEOPLE + "/" + account + route).contentType(MediaType.APPLICATION_JSON).content("{\"sponsor\":\"ABCDEFGH\"}")).andExpect(status().is4xxClientError());
            verifyNoInteractions(sponsors);
        }
        var again = proofs(post(PEOPLE + "/" + account + "/sponsors")).contentType(MediaType.APPLICATION_JSON).content("{\"sponsor\":\"ABCDEFGH\"}");
        mvc.perform(again).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SPONSOR_ALREADY_SET"));
        mvc.perform(again).andExpect(status().isForbidden());
    }

    @Test void anythingElseIsRefusedBeforeTheService() throws Exception {
        for (String bad : List.of("{}", "{\"search\":\"Paul\"}", "{\"filter\":\"all\",\"search\":\"" + "e".repeat(255) + "\"}", "{\"filter\":\"all\",\"search\":null}",
                "{\"filter\":\"all\",\"search\":3}", "{\"filter\":[\"all\"]}", "{\"filter\":\"all\",\"filter\":\"clients\"}", "{\"filter\":\"all\",\"limit\":\"5000\"}",
                "{\"filter\":\"all\",\"export\":\"csv\"}", "[]", "{", "{\"filter\":\"all\"} {}")) {
            mvc.perform(asked(bad)).andExpect(status().isBadRequest());
        }
        mvc.perform(asked("{\"filter\":\"all\",\"search\":\"" + "e".repeat(5000) + "\"}")).andExpect(status().is4xxClientError());
        mvc.perform(proofs(post(PEOPLE + "?search=Paul")).contentType(MediaType.APPLICATION_JSON).content("{\"filter\":\"all\"}")).andExpect(status().isBadRequest());
        mvc.perform(proofs(get(PEOPLE + "/" + account + "?full=1"))).andExpect(status().isBadRequest());
        for (String id : List.of("pas-un-compte", account.toString().toUpperCase(), account + "'", "1")) {
            mvc.perform(proofs(get(PEOPLE + "/{id}", id))).andExpect(status().isBadRequest());
        }
        // No list by an address: nothing to keep in a history or in a server's log.
        mvc.perform(proofs(get(PEOPLE))).andExpect(status().isMethodNotAllowed());
        verifyNoInteractions(service);
    }

    @Test void eachRefusalKeepsItsCodeAndRepeatsNothingOfWhatWasAsked() throws Exception {
        for (var refusal : Map.of(AdminException.Code.NOT_AUTHORIZED, new Object[] { 403, "ACTION_NOT_ALLOWED" }, AdminException.Code.NOT_FOUND,
                new Object[] { 404, "RESOURCE_NOT_FOUND" }, AdminException.Code.INVALID_REQUEST, new Object[] { 400, "INVALID_REQUEST" },
                AdminException.Code.INVALID_ADMIN_SESSION, new Object[] { 401, "INVALID_ADMIN_SESSION" }).entrySet()) {
            reset(service);
            when(service.list(any(), any(), any(), any(), any(), any())).thenThrow(new AdminException(refusal.getKey()));
            when(service.sheet(any(), any(), any(), any())).thenThrow(new AdminException(refusal.getKey()));
            for (var request : List.of(asked("{\"filter\":\"all\",\"search\":\"marie.ngo@gmail.com\"}"), proofs(get(PEOPLE + "/" + account)))) {
                String body = mvc.perform(request).andExpect(status().is((Integer) refusal.getValue()[0])).andExpect(jsonPath("$.code").value((String) refusal.getValue()[1]))
                        .andExpect(header().string("Cache-Control", "no-store")).andReturn().getResponse().getContentAsString();
                assertFalse(body.contains("marie") || body.contains(account.toString()), body);
            }
        }
        reset(service);
        when(service.list(any(), any(), any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.RATE_LIMITED, 5_400));
        when(service.sheet(any(), any(), any(), any())).thenThrow(new AdminException(AdminException.Code.RATE_LIMITED, 86_000));
        mvc.perform(asked("{\"filter\":\"all\"}")).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "5400"))
                .andExpect(jsonPath("$.code").value("RATE_LIMITED"));
        mvc.perform(proofs(get(PEOPLE + "/" + account))).andExpect(status().isTooManyRequests()).andExpect(header().string("Retry-After", "86000"));
        reset(service);
        when(service.sheet(any(), any(), any(), any())).thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        mvc.perform(proofs(get(PEOPLE + "/" + account))).andExpect(status().isUnauthorized());
    }

    private MockHttpServletRequestBuilder asked(String body) {
        return proofs(post(PEOPLE)).contentType(MediaType.APPLICATION_JSON).content(body);
    }
    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
}
