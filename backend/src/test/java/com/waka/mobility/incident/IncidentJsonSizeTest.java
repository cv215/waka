package com.waka.mobility.incident;

import com.waka.identity.api.IncidentController;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.json.JsonMapper;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Review 7, H1 (6 December 2026): the largest incident answers the server can write, built from its own bounds and
 * measured through the HTTP layer, escaping included. The admin and the app set their caps from these numbers
 * (side note bilan-H1-tailles.md), so a change of a bound must change them. Their enforcement is proven on MySQL.
 *
 * <p>The worst incident is a payment dispute: both parties' 20 messages fill the 32 000 bytes of text with characters
 * JSON doubles, then 20 rounds of a decision without text (the budget is spent), a refund granted with the driver's
 * share taken back (two sentences FINANCE's agent never types), and a contest of 1 000 code points and 1 999 bytes,
 * the largest text JSON can carry (a contest is never refused).
 *
 * <p>Review 8, M-1 (6 December 2026): the twentieth decision is final, so the twentieth contest above can no longer be
 * written. These bounds are kept: the incident a final decision closes is smaller, its {@code "decisionFinal":true}
 * included (measured below), so the caps of the admin and the app stay true.
 */
class IncidentJsonSizeTest {
    static final int ADMIN_VIEW = 136_110, ADMIN_LIST = 13_611_101, PARTY_VIEW = 132_492, PARTY_LIST = 6_624_651;
    private static final UUID ID = UUID.fromString("ffffffff-ffff-ffff-ffff-ffffffffffff");
    private static final Instant AT = Instant.parse("2026-12-06T10:00:00.123456Z");
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private final String client = UUID.randomUUID().toString().replace("-", ""), token = "A".repeat(43), adminToken = "B".repeat(43);

    @Test void everyTextJsonEscapesTakesAtMostTwoBytesForAnAsciiCharacterAndItsOwnBytesOtherwise() {
        int doubled = 0;
        for (int point = 0; point <= Character.MAX_CODE_POINT; point++) {
            if (Character.getType(point) == Character.SURROGATE) continue;
            String one = Character.toString(point);
            int utf8 = one.getBytes(StandardCharsets.UTF_8).length, json = JSON.writeValueAsBytes(one).length - 2;
            if (json == utf8) continue;
            if (utf8 == 1 && json == 2) { doubled++; continue; }
            // Any longer escape (six bytes, backslash and u) is for a character no text may hold.
            String hex = "U+" + Integer.toHexString(point);
            assertThrows(IncidentException.class, () -> PersistentIncidentService.text("a" + one + "a"), hex);
        }
        assertTrue(doubled >= 3, "at least \", \\ and the line break");
    }

    @Test void theLargestTextIs1000CodePointsAnd1999BytesThatJsonWritesIn2666() {
        String worst = contest();
        assertEquals(worst, PersistentIncidentService.text(worst));
        assertEquals(PersistentIncidentService.MAX_TEXT, worst.codePointCount(0, worst.length()));
        assertEquals(1_999, worst.getBytes(StandardCharsets.UTF_8).length);
        assertEquals(2_666, JSON.writeValueAsBytes(worst).length - 2);
        // One more character, or one more byte, is too long.
        assertEquals(IncidentException.Code.TEXT_TOO_LONG, assertThrows(IncidentException.class, () -> PersistentIncidentService.text(worst + "a")).code());
        String bytes = "é".repeat(999) + "😀";   // 1 000 code points, 2 002 bytes
        assertEquals(IncidentException.Code.TEXT_TOO_LONG, assertThrows(IncidentException.class, () -> PersistentIncidentService.text(bytes)).code());
        assertEquals(2_000, PersistentIncidentService.text("é".repeat(1_000)).getBytes(StandardCharsets.UTF_8).length);
        assertEquals(IncidentException.Code.INVALID_REQUEST, assertThrows(IncidentException.class, () -> PersistentIncidentService.text(" \n ")).code());
        // The incident's budget is read from the ciphers: their size is the text's plus 28 bytes.
        byte[] mac = new byte[32];
        mac[0] = 1;
        var crypto = new ProfileCrypto(new byte[32], mac, "incident-size", new SecureRandom());
        assertEquals(worst.getBytes(StandardCharsets.UTF_8).length + PersistentIncidentService.CIPHER_OVERHEAD,
                crypto.encrypt(worst.getBytes(StandardCharsets.UTF_8), new byte[0]).length);
    }

    @Test void theLargestAnswersAreMeasuredThroughHttp() throws Exception {
        var service = mock(PersistentIncidentService.class);
        var admin = view("assistance", null);
        var party = view("client", "client");
        when(service.queue(any(), any(), any())).thenReturn(Collections.nCopies(100, admin));
        when(service.decide(any(), any(), any(), any(), any(), anyLong(), any(), any(), any(), any(), any(), anyBoolean())).thenReturn(admin);
        when(service.mine(any(), any())).thenReturn(Collections.nCopies(50, party));
        when(service.report(any(), any(), any(), any(), any(), any(), any(), any(), any())).thenReturn(party);
        MockMvc mvc = mvc(service);

        int list = size(mvc, admin(get("/api/v1/admin/incidents")), 200);
        int decision = size(mvc, admin(post("/api/v1/admin/incidents/" + ID + "/decisions")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content("{\"expectedVersion\":2,\"decision\":\"no_action\",\"reasonCode\":\"NOTHING_FOUND\"}"), 201);
        int mine = size(mvc, withClient(get("/api/v1/me/incidents")), 200);
        int report = size(mvc, withClient(post("/api/v1/incidents")).header("Idempotency-Key", UUID.randomUUID().toString())
                .contentType(MediaType.APPLICATION_JSON).content("{\"reservationId\":\"" + ID + "\",\"category\":\"delay\",\"description\":\"Retard.\"}"), 201);
        int driver = JSON.writeValueAsBytes(view("driver", "driver")).length;
        assertEquals(List.of(ADMIN_VIEW, ADMIN_LIST, PARTY_VIEW, PARTY_LIST), List.of(decision, list, report, mine),
                "admin view, admin list (100), party view, party list (50)");
        assertTrue(driver <= PARTY_VIEW, "the driver reads the shorter sentence of FINANCE");
        assertEquals(ADMIN_VIEW, JSON.writeValueAsBytes(admin).length, "the same bytes as the HTTP layer");
    }

    /** Review 8, M-1: closed by its twentieth decision, with no contest after it, the incident stays within the bounds. */
    @Test void anIncidentClosedByItsTwentiethDecisionStaysWithinTheBounds() {
        var admin = view("assistance", null, true);
        String json = new String(JSON.writeValueAsBytes(admin), StandardCharsets.UTF_8);
        assertTrue(json.endsWith(",\"decisionFinal\":true}"), "the closed incident says so, last");
        assertFalse(new String(JSON.writeValueAsBytes(view("assistance", null)), StandardCharsets.UTF_8).contains("decisionFinal"),
                "an incident still open never writes the field");
        assertTrue(JSON.writeValueAsBytes(admin).length < ADMIN_VIEW, "admin view");
        assertTrue(JSON.writeValueAsBytes(view("client", "client", true)).length < PARTY_VIEW, "client's view");
        assertTrue(JSON.writeValueAsBytes(view("driver", "driver", true)).length < PARTY_VIEW, "driver's view");
        // A list is its views, commas and brackets: smaller views make a smaller list.
    }

    // ---- The worst incident ----

    /** 667 characters JSON doubles and 333 of 4 bytes: 1 000 code points, 1 999 bytes. */
    private static String contest() { return "\"".repeat(667) + "😀".repeat(333); }

    private static PersistentIncidentService.IncidentView view(String role, String audience) { return view(role, audience, false); }

    /** {@code closed}: the twentieth decision closed the incident, so no contest follows it (review 8, M-1). */
    private static PersistentIncidentService.IncidentView view(String role, String audience, boolean closed) {
        List<PersistentIncidentService.Message> messages = new ArrayList<>();
        int parties = 2 * PersistentIncidentService.MAX_PARTY_MESSAGES;
        String share = "\"".repeat(PersistentIncidentService.MAX_INCIDENT_TEXT_BYTES / parties);
        for (int i = 0; i < parties; i++) {
            messages.add(new PersistentIncidentService.Message(i == 0 ? "report" : "reply", i < parties / 2 ? "client" : "driver", null, null, share, AT));
        }
        String amount = PersistentIncidentService.francs(PersistentIncidentService.MAX_REFUND_XAF);
        for (int i = 0; i < PersistentIncidentService.MAX_DECISIONS; i++) {
            messages.add(new PersistentIncidentService.Message("decision", "assistance", "account_review", "A".repeat(48), null, AT));
            if (audience == null || audience.equals("client")) {
                messages.add(new PersistentIncidentService.Message("refund_granted", "finance", null, null,
                        "Remboursement accordé : " + amount + " F ajoutés à ton crédit Ouimoon.", AT));
            }
            if (audience == null || audience.equals("driver")) {
                messages.add(new PersistentIncidentService.Message("refund_charged", "finance", null, null,
                        amount + " F repris sur tes gains pour ce litige.", AT));
            }
            if (!closed || i < PersistentIncidentService.MAX_DECISIONS - 1) {
                messages.add(new PersistentIncidentService.Message("contest", "client", null, null, contest(), AT));
            }
        }
        boolean assistance = audience == null;
        return new PersistentIncidentService.IncidentView(ID, ID, "payment", closed ? "decided" : "contested", Long.MAX_VALUE, role, AT,
                List.copyOf(messages), false, "voyage", AT.plus(Duration.ofHours(24)), assistance ? null : false,
                assistance ? Long.MAX_VALUE : null, assistance ? Long.MAX_VALUE : null, closed ? Boolean.TRUE : null,
                null /* « lost_item » only: the smaller ones */);
    }

    private static int size(MockMvc mvc, MockHttpServletRequestBuilder request, int expected) throws Exception {
        var result = mvc.perform(request).andExpect(status().is(expected)).andReturn();
        return result.getResponse().getContentAsByteArray().length;
    }
    private MockHttpServletRequestBuilder admin(MockHttpServletRequestBuilder builder) {
        return withClient(builder).header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder withClient(MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static MockMvc mvc(PersistentIncidentService service) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("incidents", service);
        return MockMvcBuilders.standaloneSetup(new IncidentController(beans.getBeanProvider(PersistentIncidentService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
}
