package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.StaffNotices;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.function.Supplier;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.hasSize;
import static org.hamcrest.Matchers.not;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * K61 (founder, 16 December 2026): the bell of the administration and the phones of the team. Each route reads exactly its
 * fields, needs both sessions, names nobody and is never kept by a cache. Who is told about what is proven on MySQL
 * (StaffNoticesMySqlVerificationTest).
 */
class StaffNoticesControllerTest {
    private static final String ROOT = "/api/v1/admin/notices", UA = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/143.0.0.0 Mobile Safari/537.36";
    private final String client = UUID.randomUUID().toString(), token = "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID id = UUID.randomUUID();
    private final Instant at = Instant.parse("2026-12-16T14:30:00.123456Z");
    private StaffNotices service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(StaffNotices.class);
        mvc = mvc(service);
    }
    private static MockMvc mvc(StaffNotices service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("staffNotices", service);
        return MockMvcBuilders.standaloneSetup(new StaffNoticesController(beans.getBeanProvider(StaffNotices.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private MockHttpServletRequestBuilder agent(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder json(MockHttpServletRequestBuilder request, String body) {
        return agent(request).contentType(MediaType.APPLICATION_JSON).content(body);
    }

    @Test void theBellAndTheListGiveExactlyTheirFields() throws Exception {
        when(service.unread(any(), eq(client), any())).thenReturn(new StaffNotices.Unread(3, true));
        mvc.perform(agent(get(ROOT + "/unread"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(2))).andExpect(jsonPath("$.count").value(3)).andExpect(jsonPath("$.urgent").value(true));
        when(service.list(any(), eq(client), any())).thenReturn(new StaffNotices.Page(List.of(new StaffNotices.Notice(id, "REPORT", "Nouveau signalement à traiter",
                "signalements à traiter", "assistance", false, at, false, false)), at));
        mvc.perform(agent(get(ROOT))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.*", hasSize(2)))
                .andExpect(jsonPath("$.asOf").value("2026-12-16T14:30:00.123456Z")).andExpect(jsonPath("$.notices[0].*", hasSize(9)))
                .andExpect(jsonPath("$.notices[0].section").value("assistance"));
        assertEquals(List.of("id", "kind", "text", "many", "section", "urgent", "since", "read", "done"), names(StaffNotices.Notice.class));
        assertEquals(List.of("id", "label", "since", "refusedSince"), names(StaffNotices.DeviceView.class), "neither the address of the phone nor its print");
        for (String path : List.of(ROOT + "?account=" + id, ROOT + "/unread?account=" + id, ROOT + "/settings?x=1")) {
            mvc.perform(agent(get(path))).andExpect(status().isBadRequest());
        }
    }

    @Test void readingIsToldWithTheMomentOfTheList() throws Exception {
        mvc.perform(json(post(ROOT + "/read"), "{\"asOf\":\"2026-12-16T14:30:00.123456Z\"}")).andExpect(status().isNoContent());
        verify(service).read(any(), eq(client), any(), eq(at));
        for (String body : List.of("{}", "{\"asOf\":\"\"}", "{\"asOf\":\"hier\"}", "{\"asOf\":12}", "{\"asOf\":null}", "{\"asOf\":\"2026-12-16T14:30:00Z\",\"account\":\"" + id + "\"}",
                "{\"asOf\":\"+999999999-12-31T23:59:59Z\"}", "{\"asOf\":\"1970-01-01T00:00:00Z\"}", "[]", "")) {
            mvc.perform(json(post(ROOT + "/read"), body)).andExpect(status().isBadRequest());
        }
        verifyNoMoreInteractions(service);
    }

    @Test void aSubjectIsOnOrOff() throws Exception {
        var settings = new StaffNotices.Settings(List.of(new StaffNotices.SubjectView("files", "Dossiers de chauffeurs", false, false)),
                List.of(new StaffNotices.DeviceView(id, "Chrome · Android", at, null)), "cle", 5);
        when(service.choose(any(), eq(client), any(), eq("files"), eq(false))).thenReturn(settings);
        when(service.settings(any(), eq(client), any())).thenReturn(settings);
        mvc.perform(json(put(ROOT + "/subjects/files"), "{\"state\":\"off\"}")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(4))).andExpect(jsonPath("$.subjects[0].on").value(false));
        mvc.perform(agent(get(ROOT + "/settings"))).andExpect(status().isOk()).andExpect(jsonPath("$.devices[0].label").value("Chrome · Android"))
                .andExpect(jsonPath("$.devices[0].refusedSince").doesNotExist());
        for (String body : List.of("{}", "{\"state\":\"maybe\"}", "{\"state\":false}", "{\"state\":\"off\",\"account\":\"" + id + "\"}")) {
            mvc.perform(json(put(ROOT + "/subjects/files"), body)).andExpect(status().isBadRequest());
        }
        for (String code : List.of("FILES", "a", "files%27", "x".repeat(17))) {
            mvc.perform(json(put(java.net.URI.create(ROOT + "/subjects/" + code)), "{\"state\":\"off\"}")).andExpect(status().isBadRequest());
        }
        verify(service, times(1)).choose(any(), any(), any(), any(), anyBoolean());
    }

    @Test void aPhoneIsAddedWithItsOwnWordsAndRemovedByItsOwner() throws Exception {
        String phone = "wp1." + "a".repeat(2000) + ".b.c";
        when(service.register(any(), eq(client), any(), eq(phone), eq(UA), eq(true))).thenReturn(new StaffNotices.Registered(id, true));
        mvc.perform(json(post(ROOT + "/devices"), "{\"token\":\"" + phone + "\",\"confirm\":\"yes\"}").header("User-Agent", UA)).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.*", hasSize(2))).andExpect(jsonPath("$.id").value(id.toString()))
                .andExpect(jsonPath("$.reached").value(true)).andExpect(content().string(not(containsString("wp1"))));
        for (String body : List.of("{\"token\":\"wp1.a.b.c\"}", "{\"token\":\"wp1.a.b.c\",\"confirm\":\"oui\"}", "{\"confirm\":\"yes\"}",
                "{\"token\":\"wp1.a.b.c\",\"confirm\":\"yes\",\"accountId\":\"" + id + "\"}", "{\"token\":[\"wp1.a.b.c\"],\"confirm\":\"yes\"}")) {
            mvc.perform(json(post(ROOT + "/devices"), body)).andExpect(status().isBadRequest());
        }
        mvc.perform(json(post(ROOT + "/devices"), "{\"token\":\"" + "a".repeat(9000) + "\",\"confirm\":\"yes\"}")).andExpect(status().is4xxClientError());
        mvc.perform(agent(delete(ROOT + "/devices/" + id))).andExpect(status().isNoContent());
        verify(service).forget(any(), eq(client), any(), eq(id));
        mvc.perform(agent(delete(ROOT + "/devices/7"))).andExpect(status().isBadRequest());
        doThrow(new AdminException(AdminException.Code.NOT_FOUND)).when(service).forget(any(), any(), any(), any());
        mvc.perform(agent(delete(ROOT + "/devices/" + UUID.randomUUID()))).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
    }

    @Test void nothingWithoutBothSessionsAndEveryRefusalSaysWhy() throws Exception {
        for (Supplier<MockHttpServletRequestBuilder> route : List.<Supplier<MockHttpServletRequestBuilder>>of(() -> get(ROOT), () -> get(ROOT + "/unread"), () -> get(ROOT + "/settings"),
                () -> delete(ROOT + "/devices/" + id), () -> post(ROOT + "/read").contentType(MediaType.APPLICATION_JSON).content("{\"asOf\":\"2026-12-16T14:30:00Z\"}"),
                () -> put(ROOT + "/subjects/files").contentType(MediaType.APPLICATION_JSON).content("{\"state\":\"on\"}"),
                () -> post(ROOT + "/devices").contentType(MediaType.APPLICATION_JSON).content("{\"token\":\"wp1.a.b.c\",\"confirm\":\"no\"}"))) {
            mvc.perform(route.get()).andExpect(status().isUnauthorized());
            mvc.perform(route.get().header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        }
        verifyNoInteractions(service);
        when(service.list(any(), any(), any())).thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        mvc.perform(agent(get(ROOT))).andExpect(status().isUnauthorized());
        when(service.unread(any(), any(), any())).thenThrow(new AdminException(AdminException.Code.INVALID_ADMIN_SESSION));
        mvc.perform(agent(get(ROOT + "/unread"))).andExpect(status().isUnauthorized()).andExpect(jsonPath("$.code").value("INVALID_ADMIN_SESSION"));
        when(service.register(any(), any(), any(), any(), any(), anyBoolean())).thenThrow(new AdminException(AdminException.Code.TOO_MANY_REQUESTS));
        mvc.perform(json(post(ROOT + "/devices"), "{\"token\":\"wp1.a.b.c\",\"confirm\":\"yes\"}")).andExpect(status().isTooManyRequests());
        mvc(null).perform(agent(get(ROOT))).andExpect(status().isServiceUnavailable());
    }

    private static List<String> names(Class<?> type) { return Arrays.stream(type.getRecordComponents()).map(java.lang.reflect.RecordComponent::getName).toList(); }
}
