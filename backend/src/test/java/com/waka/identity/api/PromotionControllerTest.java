package com.waka.identity.api;

import com.waka.finance.PromotionService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** The client's offers over HTTP (K117): an app that does not say it knows the offer of the referred is not told of it. */
class PromotionControllerTest {
    private final String client = UUID.randomUUID().toString(), token = "A".repeat(43);

    @Test void onlyAnAppThatAsksForItIsToldOfTheOfferOfTheReferred() throws Exception {
        var service = mock(PromotionService.class);
        var launch = new PromotionService.OfferView(UUID.randomUUID(), "first_rides", "Bienvenue", "percent", 50, 1000, 1, Instant.parse("2027-02-01T00:00:00Z"));
        var referred = new PromotionService.OfferView(UUID.randomUUID(), "referred", "Offre des filleuls", "amount", 50, 50, 5, Instant.parse("2027-02-01T00:00:00Z"));
        when(service.offers(any(), eq(client), eq(false))).thenReturn(List.of(launch));
        when(service.offers(any(), eq(client), eq(true))).thenReturn(List.of(launch, referred));
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("promotions", service);
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new PromotionController(beans.getBeanProvider(PromotionService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
        mvc.perform(with(get("/api/v1/me/offers"))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.length()").value(1)).andExpect(jsonPath("$[0].kind").value("first_rides"));
        mvc.perform(with(get("/api/v1/me/offers?filleuls"))).andExpect(status().isOk()).andExpect(jsonPath("$.length()").value(2))
                .andExpect(jsonPath("$[1].kind").value("referred")).andExpect(jsonPath("$[1].ridesLeft").value(5)).andExpect(jsonPath("$[1].length()").value(8));
        for (String query : List.of("filleuls=1", "filleuls&filleuls", "account=x", "filleuls&account=x")) {
            mvc.perform(with(get("/api/v1/me/offers?" + query))).andExpect(status().isBadRequest());
        }
        mvc.perform(get("/api/v1/me/offers?filleuls")).andExpect(status().isUnauthorized());
        verify(service, times(2)).offers(any(), any(), anyBoolean());
    }

    private MockHttpServletRequestBuilder with(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
}
