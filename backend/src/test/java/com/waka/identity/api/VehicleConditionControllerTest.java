package com.waka.identity.api;

import com.waka.drivers.VehicleConditionException;
import com.waka.drivers.VehicleConditionService;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionException;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import javax.sql.DataSource;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.hasSize;
import static org.hamcrest.Matchers.not;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Founder, 11 December 2026: the driver classes the condition of his car (1 Correct, 2 Bon, 3 Excellent) and examiners
 * validate it or not. The routes read exactly their fields, need a session (and an administrative session for the
 * examiners), keep their refusal codes and never show an account. Who may declare or decide is proven on MySQL.
 */
class VehicleConditionControllerTest {
    private static final String PATH = "/api/v1/driver/vehicle-condition", ADMIN = "/api/v1/admin/vehicle-conditions";
    private final String client = UUID.randomUUID().toString(), token = "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID declaration = UUID.randomUUID();
    private final Instant at = Instant.parse("2026-12-11T09:30:00Z");
    private VehicleConditionService service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(VehicleConditionService.class);
        mvc = mvc(service);
    }

    private static MockMvc mvc(VehicleConditionService service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("vehicleConditions", service);
        return MockMvcBuilders.standaloneSetup(new VehicleConditionController(beans.getBeanProvider(VehicleConditionService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    private VehicleConditionService.Status state(Integer validated, Integer pending) {
        return new VehicleConditionService.Status(validated, validated == null ? null : at, pending, pending == null ? null : at, null, null, null, 4);
    }

    private MockHttpServletRequestBuilder driver(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder agent(MockHttpServletRequestBuilder request) {
        return driver(request).header("X-Waka-Admin-Session", adminToken);
    }
    private ResultActions declare(MockMvc on, String body) throws Exception {
        return on.perform(driver(post(PATH)).contentType(MediaType.APPLICATION_JSON).content(body));
    }
    private ResultActions decide(String action, String reason) throws Exception {
        return mvc.perform(agent(post(ADMIN + "/" + declaration + "/decisions")).contentType(MediaType.APPLICATION_JSON)
                .header("Idempotency-Key", UUID.randomUUID().toString())
                .content("{\"action\":\"" + action + "\",\"reasonCode\":\"" + reason + "\"}"));
    }

    @Test void theDriverReadsHisOwnStateWithExactlyItsFields() throws Exception {
        when(service.status(any(), eq(client))).thenReturn(state(2, 3));
        mvc.perform(driver(get(PATH))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(8)))
                .andExpect(jsonPath("$.validatedLevel").value(2)).andExpect(jsonPath("$.validatedAt").value("2026-12-11T09:30:00Z"))
                .andExpect(jsonPath("$.pendingLevel").value(3)).andExpect(jsonPath("$.pendingSince").value("2026-12-11T09:30:00Z"))
                .andExpect(jsonPath("$.refusedLevel").isEmpty()).andExpect(jsonPath("$.refusalReasonCode").isEmpty())
                .andExpect(jsonPath("$.refusedAt").isEmpty()).andExpect(jsonPath("$.declarationsLeft").value(4));
        // Whose car it is comes from the session alone: no parameter, no body.
        mvc.perform(driver(get(PATH + "?accountId=" + UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(driver(get(PATH)).content("{}")).andExpect(status().isBadRequest());
        verify(service, times(1)).status(any(), eq(client));
        assertEquals(List.of("validatedLevel", "validatedAt", "pendingLevel", "pendingSince", "refusedLevel", "refusalReasonCode", "refusedAt",
                "declarationsLeft"), Arrays.stream(VehicleConditionService.Status.class.getRecordComponents()).map(c -> c.getName()).toList());
    }

    @Test void aDeclarationIsExactlyOneLevelFromOneToThree() throws Exception {
        when(service.declare(any(), eq(client), anyInt())).thenAnswer(call -> state(null, call.getArgument(2)));
        for (int level = 1; level <= 3; level++) {
            declare(mvc, "{\"level\":" + level + "}").andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                    .andExpect(jsonPath("$.pendingLevel").value(level));
            verify(service).declare(any(), eq(client), eq(level));
        }
        declare(mvc, " { \"level\" : 2 } ").andExpect(status().isOk());
        for (String body : new String[] {
                "{}", "{\"level\":0}", "{\"level\":4}", "{\"level\":-1}", "{\"level\":\"2\"}", "{\"level\":2.0}", "{\"level\":02}",
                "{\"level\":2e0}", "{\"level\":null}", "{\"level\":true}", "{\"level\":[2]}", "{\"level\":2,\"level\":3}",
                "{\"level\":2,\"accountId\":\"" + UUID.randomUUID() + "\"}", "{\"niveau\":2}", "[2]", "2", "{\"level\":2} x",
                "{\"level\":2}{}", "", "{\"level\":99999999999999999999}" }) {
            declare(mvc, body).andExpect(status().isBadRequest());
        }
        mvc.perform(driver(post(PATH + "?level=3")).contentType(MediaType.APPLICATION_JSON).content("{\"level\":3}"))
                .andExpect(status().isBadRequest());
        declare(mvc, "{\"level\":2" + " ".repeat(80) + "}").andExpect(status().is(413));
        verify(service, times(4)).declare(any(), eq(client), anyInt());
    }

    @Test void withoutASessionItIs401AndTheRefusalsKeepTheirCodes() throws Exception {
        mvc.perform(post(PATH).header("X-Waka-Client-Instance", client).contentType(MediaType.APPLICATION_JSON).content("{\"level\":2}"))
                .andExpect(status().isUnauthorized());
        mvc.perform(get(PATH).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        mvc.perform(get(PATH).header("Authorization", "Bearer court").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verifyNoInteractions(service);

        when(service.declare(any(), eq(client), eq(3)))
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.DRIVER_NOT_ALLOWED))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.TOO_MANY_DECLARATIONS, 7200))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.INVALID_REQUEST));
        declare(mvc, "{\"level\":3}").andExpect(status().isUnauthorized());
        declare(mvc, "{\"level\":3}").andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ALLOWED"));
        declare(mvc, "{\"level\":3}").andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_DECLARATIONS"))
                .andExpect(header().string("Retry-After", "7200"));
        declare(mvc, "{\"level\":3}").andExpect(status().isBadRequest());
        when(service.status(any(), eq(client))).thenThrow(new VehicleConditionException(VehicleConditionException.Code.DRIVER_NOT_ALLOWED));
        mvc.perform(driver(get(PATH))).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("DRIVER_NOT_ALLOWED"));
        // Without its service assembled, the route fails closed.
        declare(mvc(null), "{\"level\":3}").andExpect(status().isServiceUnavailable());
    }

    @Test void examinersListTheWaitingDeclarationsWithoutAnyAccount() throws Exception {
        UUID application = UUID.randomUUID(), photo = UUID.randomUUID();
        when(service.queue(any(), eq(client), any())).thenReturn(List.of(new VehicleConditionService.QueueItem(declaration, 3, at, "Paul",
                "Toyota", "Corolla", "Grise", 2019, 2, application, List.of(new VehicleConditionService.Photo("PH01", photo)))));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$", hasSize(1))).andExpect(jsonPath("$[0].*", hasSize(11)))
                .andExpect(jsonPath("$[0].declarationId").value(declaration.toString())).andExpect(jsonPath("$[0].level").value(3))
                .andExpect(jsonPath("$[0].firstName").value("Paul")).andExpect(jsonPath("$[0].brand").value("Toyota"))
                .andExpect(jsonPath("$[0].model").value("Corolla")).andExpect(jsonPath("$[0].color").value("Grise"))
                .andExpect(jsonPath("$[0].year").value(2019)).andExpect(jsonPath("$[0].validatedLevel").value(2))
                .andExpect(jsonPath("$[0].applicationId").value(application.toString()))
                .andExpect(jsonPath("$[0].photos[0].view").value("PH01")).andExpect(jsonPath("$[0].photos[0].fileId").value(photo.toString()))
                .andExpect(content().string(not(containsString("account"))));
        assertEquals(List.of("declarationId", "level", "declaredAt", "firstName", "brand", "model", "color", "year", "validatedLevel",
                "applicationId", "photos"), Arrays.stream(VehicleConditionService.QueueItem.class.getRecordComponents()).map(c -> c.getName()).toList());
        // Without the administrative session: 401 before the service; a parameter or a body: 400.
        mvc.perform(driver(get(ADMIN))).andExpect(status().isUnauthorized());
        mvc.perform(agent(get(ADMIN + "?state=validated"))).andExpect(status().isBadRequest());
        mvc.perform(agent(get(ADMIN)).content("{}")).andExpect(status().isBadRequest());
        verify(service, times(1)).queue(any(), eq(client), any());
        when(service.queue(any(), eq(client), any()))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.NOT_AUTHORIZED))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.INVALID_ADMIN_SESSION));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isUnauthorized());
    }

    @Test void aDecisionIsValidateOrRefuseWithAFixedReason() throws Exception {
        when(service.decide(any(), eq(client), any(), eq(declaration), any(), any(), any()))
                .thenReturn(new VehicleConditionService.Decision(declaration, "validated", 3, null, at, false))
                .thenReturn(new VehicleConditionService.Decision(declaration, "refused", 3, "LEVEL_TOO_HIGH", at, false));
        decide("validate", "").andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(6))).andExpect(jsonPath("$.state").value("validated")).andExpect(jsonPath("$.level").value(3));
        decide("refuse", "LEVEL_TOO_HIGH").andExpect(status().isOk()).andExpect(jsonPath("$.reasonCode").value("LEVEL_TOO_HIGH"));
        verify(service).decide(any(), eq(client), any(), eq(declaration), any(), eq("validate"), isNull());
        verify(service).decide(any(), eq(client), any(), eq(declaration), any(), eq("refuse"), eq("LEVEL_TOO_HIGH"));

        // Refused before the service: a validation with a reason, a refusal without one or with another reason, any other action.
        for (String[] wrong : new String[][] { { "validate", "LEVEL_TOO_HIGH" }, { "refuse", "" }, { "refuse", "Pas propre" },
                { "refuse", "level_too_high" }, { "accept", "" }, { "VALIDATE", "" }, { "delete", "" } }) {
            decide(wrong[0], wrong[1]).andExpect(status().isBadRequest());
        }
        String path = ADMIN + "/" + declaration + "/decisions";
        mvc.perform(agent(post(path)).contentType(MediaType.APPLICATION_JSON).content("{\"action\":\"validate\",\"reasonCode\":\"\"}"))
                .andExpect(status().isBadRequest()); // no Idempotency-Key
        for (String body : new String[] { "{\"action\":\"validate\"}", "{\"action\":\"validate\",\"reasonCode\":\"\",\"level\":\"3\"}",
                "{\"action\":\"validate\",\"action\":\"refuse\",\"reasonCode\":\"\"}", "{\"action\":\"validate\",\"reasonCode\":null}" }) {
            mvc.perform(agent(post(path)).header("Idempotency-Key", UUID.randomUUID().toString()).contentType(MediaType.APPLICATION_JSON)
                    .content(body)).andExpect(status().isBadRequest());
        }
        mvc.perform(agent(post(ADMIN + "/pas-un-id/decisions")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content("{\"action\":\"validate\",\"reasonCode\":\"\"}")).andExpect(status().isBadRequest());
        mvc.perform(driver(post(path)).header("Idempotency-Key", UUID.randomUUID().toString()).contentType(MediaType.APPLICATION_JSON)
                .content("{\"action\":\"validate\",\"reasonCode\":\"\"}")).andExpect(status().isUnauthorized());
        verify(service, times(2)).decide(any(), any(), any(), any(), any(), any(), any());

        when(service.decide(any(), eq(client), any(), eq(declaration), any(), any(), any()))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.ALREADY_DECIDED))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.NOT_FOUND))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.IDEMPOTENCY_KEY_REUSED))
                .thenThrow(new VehicleConditionException(VehicleConditionException.Code.NOT_AUTHORIZED));
        decide("validate", "").andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("ALREADY_DECIDED"));
        decide("validate", "").andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        decide("validate", "").andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("IDEMPOTENCY_KEY_REUSED"));
        decide("validate", "").andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
    }

    /** The real service refuses a level outside 1..3 and a malformed decision before opening any session. */
    @Test void theServiceRefusesBadValuesBeforeAnySession() {
        var sessions = mock(PersistentSessionService.class);
        var admin = mock(PersistentAdminService.class);
        var jdbc = mock(JdbcTemplate.class);
        DataSource source = mock(DataSource.class);
        when(jdbc.getDataSource()).thenReturn(source);
        when(sessions.usesDataSource(source)).thenReturn(true);
        when(sessions.identityGateHash()).thenReturn("g".repeat(64));
        var real = new VehicleConditionService(sessions, jdbc, mock(PersistentDriverApplicationService.class), admin, null);
        char[] t = token.toCharArray(), a = adminToken.toCharArray();
        for (int level : new int[] { 0, 4, -3, Integer.MAX_VALUE }) {
            assertEquals(VehicleConditionException.Code.INVALID_REQUEST,
                    org.junit.jupiter.api.Assertions.assertThrows(VehicleConditionException.class, () -> real.declare(t, client, level)).code());
        }
        for (String[] wrong : new String[][] { { "validate", "LEVEL_TOO_HIGH" }, { "refuse", null }, { "refuse", "ANYTHING" }, { "accept", null } }) {
            assertEquals(VehicleConditionException.Code.INVALID_REQUEST, org.junit.jupiter.api.Assertions.assertThrows(VehicleConditionException.class,
                    () -> real.decide(t, client, a, declaration, UUID.randomUUID(), wrong[0], wrong[1])).code());
        }
        verify(sessions, never()).withAuthenticatedSession(any(), any(), any());
        verifyNoInteractions(admin);
    }

    /** The client's card of a ride carries the validated level as one more field, and still no account. */
    @Test void theDriverCardHasTheConditionAndNothingMore() {
        assertEquals(List.of("firstName", "vehicle", "color", "plate", "vehicleCondition", "taxi"),
                Arrays.stream(PersistentRideService.DriverCard.class.getRecordComponents()).map(c -> c.getName()).toList());
    }
}
