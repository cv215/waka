package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.CarPapers;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.hamcrest.Matchers.hasSize;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K99: read by an administrative session only, no parameter, no account nor plate. Who may read is proven on MySQL. */
class CarPapersControllerTest {
    private static final String PATH = "/api/v1/admin/expired-car-papers";
    private final String client = UUID.randomUUID().toString();
    private final CarPapers service = mock(CarPapers.class);

    private static MockMvc mvc(CarPapers service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("carPapers", service);
        return MockMvcBuilders.standaloneSetup(new CarPapersController(beans.getBeanProvider(CarPapers.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private MockHttpServletRequestBuilder driver(String path) {
        return get(path).header("Authorization", "Bearer " + "C".repeat(43)).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder agent(String path) { return driver(path).header("X-Waka-Admin-Session", "D".repeat(43)); }

    @Test void theExaminersReadTheExpiredPapersWithExactlyTheirFields() throws Exception {
        when(service.expired(any(), eq(client), any())).thenReturn(List.of(new CarPapers.Expired(UUID.randomUUID(), UUID.randomUUID(), "taxi", "Paul",
                "Toyota", "Corolla", "Jaune", 2019, "INSURANCE", "Attestation d’assurance", LocalDate.of(2026, 12, 20), false)));
        mvc(service).perform(agent(PATH)).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$", hasSize(1))).andExpect(jsonPath("$[0].*", hasSize(12))).andExpect(jsonPath("$[0].validUntil").value("2026-12-20"))
                .andExpect(jsonPath("$[0].accountId").doesNotExist()).andExpect(jsonPath("$[0].registration").doesNotExist());
        mvc(service).perform(driver(PATH)).andExpect(status().isUnauthorized());
        mvc(service).perform(get(PATH)).andExpect(status().is4xxClientError());
        mvc(service).perform(agent(PATH + "?accountId=" + UUID.randomUUID())).andExpect(status().isBadRequest());
        mvc(service).perform(agent(PATH).content("{}")).andExpect(status().isBadRequest());
        verify(service, times(1)).expired(any(), any(), any());
        doThrow(new AdmissionException(AdmissionException.Code.NOT_AUTHORIZED)).when(service).expired(any(), any(), any());
        mvc(service).perform(agent(PATH)).andExpect(status().isForbidden());
        mvc(null).perform(agent(PATH)).andExpect(status().isServiceUnavailable());
    }
}
