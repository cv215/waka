package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.DriverPieces;
import com.waka.identity.admission.DriverWithdrawals;
import com.waka.identity.admission.EndDate;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.files.FileException;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.time.Instant;
import java.time.LocalDate;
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
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * K58 (founder, 16 December 2026): the pieces sent after the approval. The routes read exactly their fields, need a
 * session (and an administrative session for the examiners), keep their refusal codes and never show an account. Who may
 * send or decide what is proven on MySQL (DriverPiecesMySqlVerificationTest).
 */
class DriverPiecesControllerTest {
    private static final String ADMIN = "/api/v1/admin/driver-pieces";
    private final String client = UUID.randomUUID().toString(), token = "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID application = UUID.randomUUID(), piece = UUID.randomUUID(), file = UUID.randomUUID();
    private final String path = "/api/v1/driver-applications/" + application + "/pieces";
    private final Instant at = Instant.parse("2026-12-16T09:30:00Z");
    private DriverPieces service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(DriverPieces.class);
        mvc = mvc(service);
    }

    private static MockMvc mvc(DriverPieces service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("driverPieces", service);
        return MockMvcBuilders.standaloneSetup(new DriverPiecesController(beans.getBeanProvider(DriverPieces.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    private MockHttpServletRequestBuilder driver(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder agent(MockHttpServletRequestBuilder request) {
        return driver(request).header("X-Waka-Admin-Session", adminToken);
    }
    private ResultActions decide(String action, String reason) throws Exception {
        return send("{\"action\":\"" + action + "\",\"reasonCode\":\"" + reason + "\"}");
    }
    private ResultActions send(String body) throws Exception {
        return mvc.perform(agent(post(ADMIN + "/" + piece + "/decisions")).contentType(MediaType.APPLICATION_JSON)
                .header("Idempotency-Key", UUID.randomUUID().toString()).content(body));
    }

    @Test void theDriverReadsHisOwnPiecesWithExactlyTheirFields() throws Exception {
        when(service.pieces(any(), eq(client), eq(application))).thenReturn(new DriverPieces.Pieces(application, "taxi",
                List.of(new DriverPieces.Piece("document", "IDENTITY", "Pièce d’identité", "Recto et verso", "to_correct", "DOCUMENT_UNREADABLE",
                        LocalDate.of(2028, 1, 31), null, false, true, false, false)), at));
        mvc.perform(driver(get(path))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(4))).andExpect(jsonPath("$.applicationId").value(application.toString()))
                .andExpect(jsonPath("$.category").value("taxi")).andExpect(jsonPath("$.serverTime").value("2026-12-16T09:30:00Z"))
                .andExpect(jsonPath("$.pieces[0].*", hasSize(12))).andExpect(jsonPath("$.pieces[0].state").value("to_correct"))
                .andExpect(jsonPath("$.pieces[0].validUntil").value("2028-01-31")).andExpect(jsonPath("$.pieces[0].sendable").value(true));
        assertEquals(List.of("kind", "code", "document", "explanation", "state", "reasonCode", "validUntil", "sentAt", "waiting", "sendable",
                "blocking", "needsRegistration"), names(DriverPieces.Piece.class));
        // Whose file it is comes from the session and the file alone: no parameter, no body, a real identifier.
        mvc.perform(driver(get(path + "?accountId=" + UUID.randomUUID()))).andExpect(status().isBadRequest());
        mvc.perform(driver(get(path)).content("{}")).andExpect(status().isBadRequest());
        mvc.perform(driver(get("/api/v1/driver-applications/pas-un-id/pieces"))).andExpect(status().isBadRequest());
        mvc.perform(get(path).header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verify(service, times(1)).pieces(any(), any(), any());

        when(service.pieces(any(), eq(client), eq(application)))
                .thenThrow(new AdmissionException(AdmissionException.Code.NOT_FOUND))
                .thenThrow(new AdmissionException(AdmissionException.Code.NOT_APPROVED))
                .thenThrow(new SessionException(SessionException.Code.INVALID_SESSION));
        mvc.perform(driver(get(path))).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("RESOURCE_NOT_FOUND"));
        mvc.perform(driver(get(path))).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("NOT_APPROVED"));
        mvc.perform(driver(get(path))).andExpect(status().isUnauthorized());
        // Without its service assembled, the route fails closed.
        mvc(null).perform(driver(get(path))).andExpect(status().isServiceUnavailable());
    }

    @Test void examinersListTheWaitingPiecesWithoutAnyAccount() throws Exception {
        String cursor = "1765877400000000_" + piece;
        when(service.queue(any(), eq(client), any(), any())).thenReturn(new DriverWithdrawals.Page<>(List.of(new DriverPieces.QueueItem(piece,
                "document", "INSURANCE", "Assurance", file, LocalDate.of(2027, 5, 1), false, at, application, "taxi", "Paul", "Toyota",
                "Corolla", "Grise", 2019, false)), cursor));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(2))).andExpect(jsonPath("$.next").value(cursor)).andExpect(jsonPath("$.items", hasSize(1)))
                .andExpect(jsonPath("$.items[0].*", hasSize(16))).andExpect(jsonPath("$.items[0].fileId").value(file.toString()))
                .andExpect(jsonPath("$.items[0].firstName").value("Paul")).andExpect(content().string(not(containsString("account"))));
        assertEquals(List.of("pieceId", "kind", "code", "document", "fileId", "validUntil", "expired", "sentAt", "applicationId", "category",
                "firstName", "brand", "model", "color", "year", "own"), names(DriverPieces.QueueItem.class));
        mvc.perform(agent(get(ADMIN + "?after=" + cursor))).andExpect(status().isOk());
        verify(service).queue(any(), eq(client), any(), isNull());
        verify(service).queue(any(), eq(client), any(), eq(cursor));
        // Without the administrative session: 401 before the service; another parameter, a false cursor or a body: 400.
        mvc.perform(driver(get(ADMIN))).andExpect(status().isUnauthorized());
        for (String query : new String[] { "?state=accepted", "?after=", "?after=1%20OR%201=1", "?after=" + cursor + "&after=" + cursor, "?after=12" }) {
            mvc.perform(agent(get(java.net.URI.create(ADMIN + query)))).andExpect(status().isBadRequest());
        }
        mvc.perform(agent(get(ADMIN)).content("{}")).andExpect(status().isBadRequest());
        verify(service, times(2)).queue(any(), any(), any(), any());
        when(service.queue(any(), eq(client), any(), any()))
                .thenThrow(new AdmissionException(AdmissionException.Code.NOT_AUTHORIZED))
                .thenThrow(new AdmissionException(AdmissionException.Code.INVALID_ADMIN_SESSION));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("ACTION_NOT_ALLOWED"));
        mvc.perform(agent(get(ADMIN))).andExpect(status().isUnauthorized());
    }

    @Test void aDecisionIsAcceptOrACorrectionWithAFixedReason() throws Exception {
        when(service.decide(any(), eq(client), any(), eq(piece), any(), any(), any(), any()))
                .thenReturn(new DriverPieces.Decision(piece, "accepted", null, at, false))
                .thenReturn(new DriverPieces.Decision(piece, "to_correct", "DOCUMENT_UNREADABLE", at, false));
        decide("accept", "").andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.*", hasSize(5))).andExpect(jsonPath("$.state").value("accepted"));
        decide("request_correction", "DOCUMENT_UNREADABLE").andExpect(status().isOk()).andExpect(jsonPath("$.reasonCode").value("DOCUMENT_UNREADABLE"));
        verify(service).decide(any(), eq(client), any(), eq(piece), any(), eq("accept"), isNull(), isNull());
        verify(service).decide(any(), eq(client), any(), eq(piece), any(), eq("request_correction"), eq("DOCUMENT_UNREADABLE"), isNull());

        // Refused before the service: an acceptance with a reason, a correction without one or with another text, any other action.
        for (String[] wrong : new String[][] { { "accept", "DOCUMENT_UNREADABLE" }, { "request_correction", "" },
                { "request_correction", "Photo floue" }, { "request_correction", "document_unreadable" }, { "refuse", "DOCUMENT_UNREADABLE" },
                { "ACCEPT", "" }, { "", "" } }) {
            decide(wrong[0], wrong[1]).andExpect(status().isBadRequest());
        }
        for (String body : new String[] { "{\"action\":\"accept\"}", "{\"action\":\"accept\",\"reasonCode\":\"\",\"own\":\"true\"}",
                "{\"action\":\"accept\",\"action\":\"accept\",\"reasonCode\":\"\"}", "{\"action\":\"accept\",\"reasonCode\":null}", "[]", "" }) {
            send(body).andExpect(status().isBadRequest());
        }
        String url = ADMIN + "/" + piece + "/decisions", accept = "{\"action\":\"accept\",\"reasonCode\":\"\"}";
        mvc.perform(agent(post(url)).contentType(MediaType.APPLICATION_JSON).content(accept)).andExpect(status().isBadRequest()); // no key
        mvc.perform(agent(post(ADMIN + "/pas-un-id/decisions")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content(accept)).andExpect(status().isBadRequest());
        mvc.perform(driver(post(url)).header("Idempotency-Key", UUID.randomUUID().toString()).contentType(MediaType.APPLICATION_JSON)
                .content(accept)).andExpect(status().isUnauthorized());
        verify(service, times(2)).decide(any(), any(), any(), any(), any(), any(), any(), any());

        // The end date read on an identity document or a licence, or that none is printed on it; whose piece it is: the service.
        for (String read : new String[] { "2031-05-12", "none" }) {
            send("{\"action\":\"accept\",\"reasonCode\":\"\",\"endDate\":\"" + read + "\"}").andExpect(status().isOk());
            verify(service).decide(any(), eq(client), any(), eq(piece), any(), eq("accept"), isNull(), eq(EndDate.parse(read)));
        }
        for (String wrong : new String[] { "\"\"", "null", "\"NONE\"", "\"12/05/2031\"", "\"2031-02-30\"", "\"2031-5-1\"", "\"2031-05-12T00:00\"", "20310512",
                "\"none\",\"endDate\":\"none\"" }) {
            send("{\"action\":\"accept\",\"reasonCode\":\"\",\"endDate\":" + wrong + "}").andExpect(status().isBadRequest());
        }
        verify(service, times(4)).decide(any(), any(), any(), any(), any(), any(), any(), any());

        var refusals = new Object[][] { { AdmissionException.Code.CONFLICT_OF_INTEREST, 403, "CONFLICT_OF_INTEREST" },
                { AdmissionException.Code.ALREADY_DECIDED, 409, "ALREADY_DECIDED" }, { AdmissionException.Code.PIECE_EXPIRED, 409, "PIECE_EXPIRED" },
                { AdmissionException.Code.END_DATE_REQUIRED, 409, "END_DATE_REQUIRED" },
                { AdmissionException.Code.NOT_APPROVED, 409, "NOT_APPROVED" }, { AdmissionException.Code.NOT_FOUND, 404, "RESOURCE_NOT_FOUND" },
                { AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, 409, "IDEMPOTENCY_KEY_REUSED" },
                { AdmissionException.Code.NOT_AUTHORIZED, 403, "ACTION_NOT_ALLOWED" } };
        for (Object[] refusal : refusals) {
            reset(service);
            when(service.decide(any(), any(), any(), any(), any(), any(), any(), any())).thenThrow(new AdmissionException((AdmissionException.Code) refusal[0]));
            decide("accept", "").andExpect(status().is((int) refusal[1])).andExpect(jsonPath("$.code").value(refusal[2]));
        }
    }

    /** The driver reads why his piece was not taken: both refusals are 409 with their own code, on the existing routes. */
    @Test void aPieceThatMayNotBeReplacedIsRefusedWithItsCode() {
        for (var code : List.of(FileException.Code.PIECE_STILL_VALID, FileException.Code.PIECE_UNDER_REVIEW)) {
            var refusal = VehiclePhotoController.fileError(new FileException(code));
            assertEquals(409, refusal.getStatusCode().value());
            assertEquals(code.name(), refusal.code());
        }
    }

    /** The real service refuses a malformed decision before opening any session. */
    @Test void theServiceRefusesBadValuesBeforeAnySession() {
        var sessions = mock(PersistentSessionService.class);
        var admin = mock(PersistentAdminService.class);
        var jdbc = mock(JdbcTemplate.class);
        DataSource source = mock(DataSource.class);
        when(jdbc.getDataSource()).thenReturn(source);
        when(sessions.usesDataSource(source)).thenReturn(true);
        when(sessions.identityGateHash()).thenReturn("g".repeat(64));
        var real = new DriverPieces(sessions, admin, mock(PersistentDriverApplicationService.class), jdbc, null);
        char[] t = token.toCharArray(), a = adminToken.toCharArray();
        for (String[] wrong : new String[][] { { "accept", "DOCUMENT_UNREADABLE" }, { "request_correction", null }, { "refuse", "DOCUMENT_UNREADABLE" }, { null, null } }) {
            assertEquals(AdmissionException.Code.INVALID_REQUEST, assertThrows(AdmissionException.class,
                    () -> real.decide(t, client, a, piece, UUID.randomUUID(), wrong[0], wrong[1], null)).code());
        }
        assertEquals(AdmissionException.Code.INVALID_REQUEST, assertThrows(AdmissionException.class, () -> real.pieces(t, client, null)).code());
        assertThrows(AdmissionException.class, () -> real.queue(t, client, a, "pas-un-curseur"));
        verify(sessions, never()).withAuthenticatedSession(any(), any(), any());
        verifyNoInteractions(admin);
    }

    private static List<String> names(Class<?> type) { return Arrays.stream(type.getRecordComponents()).map(c -> c.getName()).toList(); }
}
