package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminStatistics;
import com.waka.identity.files.MediaException;
import com.waka.identity.files.MediaLibrary;
import com.waka.identity.files.MediaSanitizer;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.AbstractMockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockMultipartHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.multipart;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP boundary of E6 (media library and statistics); the rules themselves are covered by the opt-in MySQL tests. */
class AdminMediaControllerTest {
    private static final String ROUTE = "/api/v1/admin/media";
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43), adminToken = "B".repeat(43);
    private final UUID id = UUID.randomUUID();
    private final MediaLibrary.MediaView view = new MediaLibrary.MediaView(id, "Affiche lancement", "image/png", 1234, 1080, 1350,
            "Graphisme", Instant.parse("2026-12-05T09:00:00Z"), true);

    @Test void noAssemblyFailsClosed() throws Exception {
        MockMvc mvc = mvc(null);
        mvc.perform(admin(get(ROUTE))).andExpect(status().isServiceUnavailable()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(upload("Affiche", new byte[] { 1 })).andExpect(status().isServiceUnavailable());
        statistics(null).perform(admin(get("/api/v1/admin/statistics?days=7"))).andExpect(status().isServiceUnavailable());
    }

    @Test void anUploadPassesOneFileOneNameAndTheKeyThenAnswersTheItem() throws Exception {
        var library = mock(MediaLibrary.class);
        when(library.upload(any(), eq(client), any(), any(), any(), any(), any(), any()))
                .thenReturn(new MediaLibrary.Upload(view, true)).thenReturn(new MediaLibrary.Upload(view, false));
        MockMvc mvc = mvc(library);
        UUID key = UUID.randomUUID();
        byte[] bytes = { 1, 2, 3 };
        mvc.perform(admin(keyed(multipart(ROUTE).file(new MockMultipartFile("file", "affiche.png", "image/png", bytes)).param("name", " Affiche "), key)))
                .andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.id").value(id.toString())).andExpect(jsonPath("$.uploadedAt").value("2026-12-05T09:00:00Z"))
                .andExpect(jsonPath("$.width").value(1080)).andExpect(jsonPath("$.mine").value(true));
        ArgumentCaptor<byte[]> sent = ArgumentCaptor.forClass(byte[].class);
        verify(library).upload(any(), eq(client), any(), eq(key), eq(" Affiche "), sent.capture(), eq("image/png"), eq("affiche.png"));
        mvc.perform(admin(keyed(multipart(ROUTE).file(new MockMultipartFile("file", "affiche.png", "image/png", bytes)).param("name", " Affiche "), key)))
                .andExpect(status().isOk());
        assertTrue(Arrays.equals(new byte[3], sent.getValue()), "the copy read from the request is wiped once answered");
    }

    @Test void aPdfHasNullDimensionsInTheList() throws Exception {
        var library = mock(MediaLibrary.class);
        when(library.list(any(), eq(client), any())).thenReturn(List.of(new MediaLibrary.MediaView(id, "Plan média", "application/pdf", 900,
                null, null, "Fondateur", Instant.parse("2026-12-05T09:00:00Z"), false)));
        mvc(library).perform(admin(get(ROUTE))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].width").value(org.hamcrest.Matchers.nullValue()))
                .andExpect(jsonPath("$[0].height").value(org.hamcrest.Matchers.nullValue()))
                .andExpect(content().string(org.hamcrest.Matchers.containsString("\"width\":null")))
                .andExpect(jsonPath("$[0].uploadedBy").value("Fondateur"));
    }

    @Test void overTenMebibytesIsRefusedBeforeTheLibraryAndExactlyTenPasses() throws Exception {
        var library = mock(MediaLibrary.class);
        when(library.upload(any(), any(), any(), any(), any(), any(), any(), any())).thenReturn(new MediaLibrary.Upload(view, true));
        MockMvc mvc = mvc(library);
        mvc.perform(upload("Plan", new byte[MediaSanitizer.MAX_BYTES + 1])).andExpect(status().isContentTooLarge())
                .andExpect(content().contentTypeCompatibleWith("application/problem+json")).andExpect(jsonPath("$.code").value("MEDIA_TOO_LARGE"));
        verifyNoInteractions(library);
        mvc.perform(upload("Plan", new byte[MediaSanitizer.MAX_BYTES])).andExpect(status().isCreated());
        verify(library).upload(any(), any(), any(), any(), eq("Plan"), argThat(bytes -> bytes.length == MediaSanitizer.MAX_BYTES), any(), any());
    }

    @Test void malformedRequestsNeverReachTheLibrary() throws Exception {
        var library = mock(MediaLibrary.class);
        MockMvc mvc = mvc(library);
        var png = new MockMultipartFile("file", "affiche.png", "image/png", new byte[] { 1 });
        mvc.perform(admin(multipart(ROUTE).file(png).param("name", "Affiche"))).andExpect(status().isBadRequest());
        mvc.perform(admin(multipart(ROUTE).file(png).param("name", "Affiche").header("Idempotency-Key", "cle"))).andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE + "?x=1").file(png).param("name", "Affiche"), UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE).file(png), UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE).param("name", "Affiche"), UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE).file(png).file(png).param("name", "Affiche"), UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE).file(png).param("name", "Affiche").param("owner", "x"), UUID.randomUUID())))
                .andExpect(status().isBadRequest());
        mvc.perform(admin(keyed(multipart(ROUTE).file(png).param("name", "Affiche"), UUID.randomUUID()).header("Content-Encoding", "gzip")))
                .andExpect(status().isUnsupportedMediaType());
        mvc.perform(keyed(multipart(ROUTE).file(png).param("name", "Affiche"), UUID.randomUUID()).header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(admin(get(ROUTE + "?all=1"))).andExpect(status().isBadRequest());
        mvc.perform(admin(get(ROUTE + "/abc/content"))).andExpect(status().isBadRequest());
        mvc.perform(admin(delete(ROUTE + "/abc"))).andExpect(status().isBadRequest());
        mvc.perform(admin(delete(ROUTE + "/" + id).content("x"))).andExpect(status().isBadRequest());
        verifyNoInteractions(library);
    }

    @Test void eachRefusalOfTheLibraryHasItsStatusAndCode() throws Exception {
        Map<MediaException.Code, Object[]> expected = Map.ofEntries(
                Map.entry(MediaException.Code.INVALID_REQUEST, new Object[] { 400, "INVALID_REQUEST" }),
                Map.entry(MediaException.Code.NOT_AUTHORIZED, new Object[] { 403, "ACTION_NOT_ALLOWED" }),
                Map.entry(MediaException.Code.INVALID_ADMIN_SESSION, new Object[] { 401, "INVALID_ADMIN_SESSION" }),
                Map.entry(MediaException.Code.NOT_FOUND, new Object[] { 404, "RESOURCE_NOT_FOUND" }),
                Map.entry(MediaException.Code.POST_NOT_ALLOWED, new Object[] { 403, "POST_NOT_ALLOWED" }),
                Map.entry(MediaException.Code.UNSUPPORTED_MEDIA, new Object[] { 415, "UNSUPPORTED_MEDIA" }),
                Map.entry(MediaException.Code.MEDIA_TOO_LARGE, new Object[] { 413, "MEDIA_TOO_LARGE" }),
                Map.entry(MediaException.Code.IMAGE_TOO_BIG, new Object[] { 422, "IMAGE_TOO_BIG" }),
                Map.entry(MediaException.Code.TOO_MANY_REQUESTS, new Object[] { 429, "TOO_MANY_REQUESTS" }),
                Map.entry(MediaException.Code.MEDIA_LIBRARY_FULL, new Object[] { 507, "MEDIA_LIBRARY_FULL" }),
                Map.entry(MediaException.Code.IDEMPOTENCY_KEY_REUSED, new Object[] { 409, "IDEMPOTENCY_KEY_REUSED" }),
                Map.entry(MediaException.Code.SERVICE_UNAVAILABLE, new Object[] { 503, "SERVICE_UNAVAILABLE" }));
        assertEquals(MediaException.Code.values().length, expected.size(), "every code is mapped");
        for (var entry : expected.entrySet()) {
            var library = mock(MediaLibrary.class);
            when(library.upload(any(), any(), any(), any(), any(), any(), any(), any())).thenThrow(new MediaException(entry.getKey(), 3600));
            doThrow(new MediaException(entry.getKey(), 3600)).when(library).delete(any(), any(), any(), eq(id));
            MockMvc mvc = mvc(library);
            for (var request : List.of(upload("Affiche", new byte[] { 1 }), admin(delete(ROUTE + "/" + id)))) {
                var result = mvc.perform(request).andExpect(status().is((int) entry.getValue()[0]))
                        .andExpect(jsonPath("$.code").value(entry.getValue()[1])).andExpect(header().string("Cache-Control", "no-store"))
                        .andReturn();
                assertEquals(entry.getKey() == MediaException.Code.TOO_MANY_REQUESTS ? "3600" : null, result.getResponse().getHeader("Retry-After"),
                        entry.getKey().name());
            }
        }
    }

    @Test void theContentIsOnlyEverADownload() throws Exception {
        var library = mock(MediaLibrary.class);
        when(library.content(any(), eq(client), any(), eq(id))).thenReturn(new MediaLibrary.Content(new byte[] { 37, 80, 68, 70, 45 },
                "application/pdf", "Plan media.pdf"));
        mvc(library).perform(admin(get(ROUTE + "/" + id + "/content"))).andExpect(status().isOk())
                .andExpect(header().string("Content-Type", "application/pdf"))
                .andExpect(header().string("Content-Length", "5"))
                .andExpect(header().string("Content-Disposition", "attachment; filename=\"Plan media.pdf\""))
                .andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", org.hamcrest.Matchers.containsString("sandbox")))
                .andExpect(header().string("Cache-Control", "private, no-store"));
    }

    @Test void theStatisticsTakeExactlySevenThirtyOrNinetyDays() throws Exception {
        var service = mock(AdminStatistics.class);
        when(service.statistics(any(), eq(client), any(), anyInt())).thenReturn(new AdminStatistics.StatisticsView(7, "2026-11-29", "2026-12-05",
                new AdminStatistics.Totals(1, 2, 3, 4, 5, 6, 7, 8), List.of(new AdminStatistics.Day("2026-11-29", 1, 4, 5, 6))));
        MockMvc mvc = statistics(service);
        for (int days : new int[] { 7, 30, 90 }) {
            mvc.perform(admin(get("/api/v1/admin/statistics?days=" + days))).andExpect(status().isOk())
                    .andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.totals.offersUsed").value(8))
                    .andExpect(jsonPath("$.series[0].day").value("2026-11-29"));
            verify(service).statistics(any(), eq(client), any(), eq(days));
        }
        for (String query : new String[] { "", "?days=5", "?days=7&days=7", "?days=7&x=1", "?days=", "?days=+7" }) {
            mvc.perform(admin(get("/api/v1/admin/statistics" + query))).andExpect(status().isBadRequest());
        }
        mvc.perform(admin(get("/api/v1/admin/statistics?days=7").content("{}"))).andExpect(status().isBadRequest());
        verify(service, times(3)).statistics(any(), any(), any(), anyInt());
        var refusing = mock(AdminStatistics.class);
        when(refusing.statistics(any(), any(), any(), anyInt())).thenThrow(new AdminException(AdminException.Code.NOT_AUTHORIZED));
        statistics(refusing).perform(admin(get("/api/v1/admin/statistics?days=7"))).andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
    }

    // ---- Helpers ----

    private MockMultipartHttpServletRequestBuilder upload(String name, byte[] bytes) {
        return admin(keyed(multipart(ROUTE).file(new MockMultipartFile("file", "plan.pdf", "application/pdf", bytes)).param("name", name),
                UUID.randomUUID()));
    }
    private static MockMultipartHttpServletRequestBuilder keyed(MockMultipartHttpServletRequestBuilder builder, UUID key) {
        return builder.header("Idempotency-Key", key.toString());
    }
    private <B extends AbstractMockHttpServletRequestBuilder<B>> B admin(B builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header(AdminAccessController.ADMIN_HEADER, adminToken);
    }
    private static MockMvc mvc(MediaLibrary library) {
        var beans = new DefaultListableBeanFactory();
        if (library != null) beans.registerSingleton("media", library);
        return MockMvcBuilders.standaloneSetup(new AdminMediaController(beans.getBeanProvider(MediaLibrary.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private static MockMvc statistics(AdminStatistics service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("statistics", service);
        return MockMvcBuilders.standaloneSetup(new AdminStatisticsController(beans.getBeanProvider(AdminStatistics.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
