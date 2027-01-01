package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admission.ContactNumbers;
import com.waka.mobility.ride.SilentArrivals;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K118 (founder, 1 January 2027): both proofs, no browser cache, and no number outside its own address. Who may read is proven on MySQL. */
class AdminSilentArrivalsControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43), adminToken = "A".repeat(43);
    private final UUID ride = UUID.randomUUID();
    private final String list = "/api/v1/admin/silent-arrivals", contact = list + "/" + ride + "/contact";
    private SilentArrivals arrivals;
    private MockMvc mvc;

    @BeforeEach void setup() {
        arrivals = mock(SilentArrivals.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("arrivals", arrivals);
        mvc = MockMvcBuilders.standaloneSetup(new AdminSilentArrivalsController(beans.getBeanProvider(SilentArrivals.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    @Test void theListSaysHowToReachTheClientButNeverTheNumber() throws Exception {
        when(arrivals.waiting(any(), eq(client), any())).thenReturn(List.of(new SilentArrivals.SilentRide(ride, Instant.EPOCH, Instant.EPOCH.plusSeconds(3600), true, 2140,
                null, false, "whatsapp", null, null)));
        mvc.perform(proofs(get(list))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$[0].length()").value(10)).andExpect(jsonPath("$[0].rideId").value(ride.toString()))
                .andExpect(jsonPath("$[0].answerBefore").value("1970-01-01T01:00:00Z")).andExpect(jsonPath("$[0].elsewhere").value(true))
                .andExpect(jsonPath("$[0].clientMetres").value(2140)).andExpect(jsonPath("$[0].driverMetres").isEmpty())
                .andExpect(jsonPath("$[0].closedBySystem").value(false)).andExpect(jsonPath("$[0].contact").value("whatsapp"))
                .andExpect(jsonPath("$[0].contactedAt").isEmpty()).andExpect(jsonPath("$[0].contactedBy").isEmpty());
        mvc.perform(get(list).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get(list).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken)).andExpect(status().isUnauthorized());
        mvc.perform(proofs(get(list + "?tout=1"))).andExpect(status().isBadRequest());
        verify(arrivals, times(1)).waiting(any(), any(), any());
    }

    @Test void theNumberNeedsBothProofsAndRefusalsKeepTheirCodes() throws Exception {
        when(arrivals.contact(any(), eq(client), any(), eq(ride))).thenReturn(new ContactNumbers.Shown("+237650000000", true, Instant.EPOCH));
        mvc.perform(proofs(get(contact))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.length()").value(3)).andExpect(jsonPath("$.number").value("+237650000000"))
                .andExpect(jsonPath("$.whatsapp").value(true)).andExpect(jsonPath("$.givenAt").value("1970-01-01T00:00:00Z"));
        mvc.perform(get(contact).header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(proofs(get(contact + "?compte=autre"))).andExpect(status().isBadRequest());
        mvc.perform(proofs(get(list + "/pas-un-id/contact"))).andExpect(status().isBadRequest());
        verify(arrivals, times(1)).contact(any(), any(), any(), any());
        for (var refusal : Map.of(AdminException.Code.NOT_FOUND, 404, AdminException.Code.NOT_AUTHORIZED, 403, AdminException.Code.TOO_MANY_REQUESTS, 429).entrySet()) {
            reset(arrivals);
            when(arrivals.contact(any(), any(), any(), any())).thenThrow(new AdminException(refusal.getKey()));
            mvc.perform(proofs(get(contact))).andExpect(status().is(refusal.getValue()));
        }
    }

    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", bearer).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
}
