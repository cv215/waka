package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import java.util.function.BiFunction;
import java.util.function.Function;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.not;
import static org.hamcrest.Matchers.containsString;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** The founder's notebook: only the super administrator reads it, and nothing partial or oversized is ever shown. */
class AdminFounderNotesControllerTest {
    private static final String SECRET_LINE = "Marge interne de la semaine";
    private final String client = UUID.randomUUID().toString();
    private final String token = "A".repeat(43), adminToken = "B".repeat(43);
    @TempDir Path dir;

    @Test void noAssemblyFailsClosed() throws Exception {
        mvc(null, dir.resolve("carnet.md")).perform(admin(get("/api/v1/admin/founder-notes")))
                .andExpect(status().isServiceUnavailable()).andExpect(header().string("Cache-Control", "no-store"));
    }

    @Test void theSuperAdministratorReadsTheNotebook() throws Exception {
        Path file = write("# Carnet\n\n- " + SECRET_LINE + " : 2 655 F\n");
        var service = allowing();
        mvc(service, file).perform(admin(get("/api/v1/admin/founder-notes")))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.present").value(true))
                .andExpect(jsonPath("$.text").value(containsString(SECRET_LINE)))
                .andExpect(jsonPath("$.updatedAt").exists());
        verify(service).withAdmin(any(), eq(client), any(), eq(AdminFunction.HABILITATIONS), any(), any());
    }

    @Test void anotherAgentIsRefusedAndSeesNothing() throws Exception {
        Path file = write("- " + SECRET_LINE + "\n");
        for (var code : new AdminException.Code[] { AdminException.Code.NOT_AUTHORIZED, AdminException.Code.INVALID_ADMIN_SESSION }) {
            var service = refusing(code);
            mvc(service, file).perform(admin(get("/api/v1/admin/founder-notes")))
                    .andExpect(code == AdminException.Code.NOT_AUTHORIZED ? status().isForbidden() : status().isUnauthorized())
                    .andExpect(header().string("Cache-Control", "no-store"))
                    .andExpect(content().string(not(containsString(SECRET_LINE))));
        }
    }

    @Test void requestsWithoutTheAdministrativeSessionNeverReachTheService() throws Exception {
        var service = mock(PersistentAdminService.class);
        MockMvc mvc = mvc(service, write("x"));
        mvc.perform(get("/api/v1/admin/founder-notes").header("Authorization", "Bearer " + token)
                .header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get("/api/v1/admin/founder-notes")).andExpect(status().isUnauthorized());
        mvc.perform(admin(get("/api/v1/admin/founder-notes?path=/etc/passwd"))).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void aMissingNotebookIsAnEmptyAnswer() throws Exception {
        mvc(allowing(), dir.resolve("absent.md")).perform(admin(get("/api/v1/admin/founder-notes")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.present").value(false)).andExpect(jsonPath("$.text").value(""));
    }

    @Test void anOversizedOrBrokenNotebookIsRefusedWhole() throws Exception {
        Path big = dir.resolve("gros.md");
        Files.write(big, new byte[AdminFounderNotesController.MAX_BYTES + 1]);
        mvc(allowing(), big).perform(admin(get("/api/v1/admin/founder-notes"))).andExpect(status().isServiceUnavailable());
        Path broken = dir.resolve("casse.md");
        Files.write(broken, new byte[] { 'a', (byte) 0xC3, (byte) 0x28 });
        mvc(allowing(), broken).perform(admin(get("/api/v1/admin/founder-notes"))).andExpect(status().isServiceUnavailable());
        mvc(allowing(), dir).perform(admin(get("/api/v1/admin/founder-notes"))).andExpect(status().isServiceUnavailable());
        Path exact = dir.resolve("limite.md");
        Files.write(exact, "a".repeat(AdminFounderNotesController.MAX_BYTES).getBytes(StandardCharsets.UTF_8));
        mvc(allowing(), exact).perform(admin(get("/api/v1/admin/founder-notes"))).andExpect(status().isOk());
    }

    @SuppressWarnings("unchecked")
    private static PersistentAdminService allowing() {
        var service = mock(PersistentAdminService.class);
        when(service.withAdmin(any(), any(), any(), any(), any(), any()))
                .thenAnswer(call -> ((BiFunction<Object, Object, Object>) call.getArgument(4)).apply(null, null));
        return service;
    }
    @SuppressWarnings("unchecked")
    private static PersistentAdminService refusing(AdminException.Code code) {
        var service = mock(PersistentAdminService.class);
        when(service.withAdmin(any(), any(), any(), any(), any(), any()))
                .thenAnswer(call -> ((Function<AdminException.Code, Object>) call.getArgument(5)).apply(code));
        return service;
    }
    private Path write(String text) throws Exception {
        Path file = dir.resolve("carnet.md");
        Files.writeString(file, text, StandardCharsets.UTF_8);
        return file;
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client)
                .header(AdminAccessController.ADMIN_HEADER, adminToken);
    }
    private static MockMvc mvc(PersistentAdminService service, Path file) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("admin", service);
        return MockMvcBuilders.standaloneSetup(new AdminFounderNotesController(beans.getBeanProvider(PersistentAdminService.class),
                        file.toString()))
                .setControllerAdvice(new ApiExceptionHandler())
                .addFilters(new RequestDiagnosticsFilter()).build();
    }
}
