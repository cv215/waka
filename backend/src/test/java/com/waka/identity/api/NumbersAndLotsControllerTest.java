package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.ContactNumbers;
import com.waka.identity.admission.FiledDocuments;
import com.waka.notifications.OrderedRideNotices;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.hamcrest.Matchers.hasSize;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K100 to K102: what each route takes and answers, exactly. Who may read is proven on MySQL. */
class NumbersAndLotsControllerTest {
    private static final String MINE = "/api/v1/me/contact-number", LOTS = "/api/v1/admin/filed-documents", SWITCH = "/api/v1/driver/order-alert-settings";
    private final String client = UUID.randomUUID().toString();
    private final UUID person = UUID.randomUUID();
    private final ContactNumbers numbers = mock(ContactNumbers.class);
    private final FiledDocuments lots = mock(FiledDocuments.class);
    private final OrderedRideNotices notices = mock(OrderedRideNotices.class);

    private MockMvc mvc(boolean ready) {
        var beans = new DefaultListableBeanFactory();
        if (ready) {
            beans.registerSingleton("numbers", numbers);
            beans.registerSingleton("lots", lots);
            beans.registerSingleton("notices", notices);
        }
        return MockMvcBuilders.standaloneSetup(new ContactNumberController(beans.getBeanProvider(ContactNumbers.class)),
                        new FiledDocumentController(beans.getBeanProvider(FiledDocuments.class)), new OrderedRideNoticeController(beans.getBeanProvider(OrderedRideNotices.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private MockHttpServletRequestBuilder signed(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + "C".repeat(43)).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder team(String path) { return signed(get(path)).header("X-Waka-Admin-Session", "D".repeat(43)); }
    private MockHttpServletRequestBuilder send(String path, String body) { return signed(put(path)).contentType(MediaType.APPLICATION_JSON).content(body); }

    @Test void eachPersonReadsAndGivesTheirOwnNumberOnly() throws Exception {
        when(numbers.mine(any(), eq(client))).thenReturn(new ContactNumbers.View(null, null, true));
        when(numbers.give(any(), eq(client), eq("650000001"), eq(true))).thenReturn(new ContactNumbers.View("+237650000001", true, false));
        mvc(true).perform(signed(get(MINE))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(3))).andExpect(jsonPath("$.number").isEmpty()).andExpect(jsonPath("$.required").value(true));
        mvc(true).perform(send(MINE, "{\"number\":\"650000001\",\"whatsapp\":\"yes\"}")).andExpect(status().isOk())
                .andExpect(jsonPath("$.number").value("+237650000001")).andExpect(jsonPath("$.whatsapp").value(true));
        for (String wrong : List.of("{}", "{\"number\":\"650000001\"}", "{\"number\":\"650000001\",\"whatsapp\":true}", "{\"number\":\"650000001\",\"whatsapp\":\"maybe\"}",
                "{\"number\":\"650000001\",\"whatsapp\":\"yes\",\"accountId\":\"" + person + "\"}", "[]", "x")) {
            mvc(true).perform(send(MINE, wrong)).andExpect(status().isBadRequest());
        }
        mvc(true).perform(signed(get(MINE + "?accountId=" + person))).andExpect(status().isBadRequest());
        mvc(true).perform(get(MINE)).andExpect(status().is4xxClientError());
        verify(numbers, times(1)).give(any(), any(), any(), anyBoolean());
        when(numbers.give(any(), any(), any(), anyBoolean())).thenThrow(new AdmissionException(AdmissionException.Code.TOO_MANY_REQUESTS));
        mvc(true).perform(send(MINE, "{\"number\":\"650000002\",\"whatsapp\":\"no\"}")).andExpect(status().isTooManyRequests());
        mvc(false).perform(signed(get(MINE))).andExpect(status().isServiceUnavailable());
    }

    @Test void theTeamReadsOneNumberWithItsAdministrativeSession() throws Exception {
        when(numbers.ofApplication(any(), eq(client), any(), eq(person))).thenReturn(new ContactNumbers.Shown("+237650000001", true, Instant.parse("2026-12-26T18:00:00Z")));
        when(numbers.ofPerson(any(), eq(client), any(), eq(person))).thenThrow(new AdmissionException(AdmissionException.Code.NOT_FOUND));
        String file = "/api/v1/admin/driver-applications/" + person + "/contact-number", sheet = "/api/v1/admin/people/" + person + "/contact-number";
        mvc(true).perform(team(file)).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.*", hasSize(3)))
                .andExpect(jsonPath("$.givenAt").value("2026-12-26T18:00:00Z"));
        mvc(true).perform(team(sheet)).andExpect(status().isNotFound());
        for (String path : List.of(file, sheet)) {
            mvc(true).perform(signed(get(path))).andExpect(status().isUnauthorized());
            mvc(true).perform(team(path + "?all=1")).andExpect(status().isBadRequest());
            mvc(true).perform(team(path.replace(person.toString(), "1"))).andExpect(status().is4xxClientError());
            mvc(false).perform(team(path)).andExpect(status().isServiceUnavailable());
        }
    }

    @Test void theLotsGiveExactlyWhatTheScreenShows() throws Exception {
        when(lots.folders(any(), eq(client), any())).thenReturn(new FiledDocuments.Folders(List.of(new FiledDocuments.Folder("drivers", "DOUALA", "Douala", 1, 2))));
        when(lots.people(any(), eq(client), any(), eq("drivers"), eq("DOUALA"))).thenReturn(new FiledDocuments.People(List.of(
                new FiledDocuments.Person(person, "Paul Etoa", 2, 1, 0, Instant.parse("2026-12-26T18:00:00Z"))), false));
        when(lots.of(any(), eq(client), any(), eq(person))).thenReturn(new FiledDocuments.Sheet(person, "Paul Etoa", "drivers", "DOUALA", "Douala", List.of(
                new FiledDocuments.Filed(UUID.randomUUID(), "document", "IDENTITY", "Pièce d’identité", "waiting", Instant.parse("2026-12-26T18:00:00Z"), null,
                        LocalDate.of(2030, 1, 2), true, true, "jpg"))));
        mvc(true).perform(team(LOTS)).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.folders[0].*", hasSize(5)));
        mvc(true).perform(team(LOTS + "/drivers/DOUALA")).andExpect(status().isOk()).andExpect(jsonPath("$.people[0].*", hasSize(6))).andExpect(jsonPath("$.more").value(false));
        mvc(true).perform(team("/api/v1/admin/people/" + person + "/filed-documents")).andExpect(status().isOk()).andExpect(jsonPath("$.*", hasSize(6)))
                .andExpect(jsonPath("$.documents[0].*", hasSize(11))).andExpect(jsonPath("$.documents[0].validUntil").value("2030-01-02"))
                .andExpect(jsonPath("$.documents[0].decidedAt").isEmpty());
        for (String path : List.of(LOTS, LOTS + "/drivers/DOUALA", "/api/v1/admin/people/" + person + "/filed-documents")) {
            mvc(true).perform(signed(get(path))).andExpect(status().isUnauthorized());
            mvc(true).perform(team(path + "?city=DOUALA")).andExpect(status().isBadRequest());
            mvc(false).perform(team(path)).andExpect(status().isServiceUnavailable());
        }
        when(lots.folders(any(), any(), any())).thenThrow(new AdmissionException(AdmissionException.Code.NOT_AUTHORIZED));
        mvc(true).perform(team(LOTS)).andExpect(status().isForbidden());
    }

    @Test void theDriverTurnsTheNoticeOffAndOn() throws Exception {
        when(notices.on(any(), eq(client))).thenReturn(true);
        when(notices.change(any(), eq(client), eq(false))).thenReturn(false);
        mvc(true).perform(signed(get(SWITCH))).andExpect(status().isOk()).andExpect(jsonPath("$.*", hasSize(1))).andExpect(jsonPath("$.orderAlerts").value(true));
        mvc(true).perform(send(SWITCH, "{\"orderAlerts\":\"off\"}")).andExpect(status().isOk()).andExpect(jsonPath("$.orderAlerts").value(false));
        for (String wrong : List.of("{}", "{\"orderAlerts\":false}", "{\"orderAlerts\":\"OFF\"}", "{\"orderAlerts\":\"off\",\"driver\":\"1\"}")) {
            mvc(true).perform(send(SWITCH, wrong)).andExpect(status().isBadRequest());
        }
        verify(notices, times(1)).change(any(), any(), anyBoolean());
        mvc(false).perform(signed(get(SWITCH))).andExpect(status().isServiceUnavailable());
    }
}
