package com.waka.identity.api;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.StaffPost;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.hamcrest.Matchers.hasSize;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * K42 and K119 (founder, 1 January 2027), the team, its breaks and its posts: each route reads exactly its fields, needs both
 * proofs and is never kept by a cache. Who may do what is proven on MySQL (AdminTeam and ProspectorsMySqlVerificationTest).
 */
class AdminTeamControllerTest {
    private static final String TEAM = "/api/v1/admin/team";
    private final String client = UUID.randomUUID().toString(), token = "C".repeat(43), adminToken = "D".repeat(43);
    private final UUID account = UUID.randomUUID();
    private final Instant at = Instant.parse("2027-01-01T18:30:00.123456Z");
    private final AdminTeam.MemberView member = new AdminTeam.MemberView(account, "serge.ndongo@gmail.com", "Serge Ndongo", "PROSPECTEUR", "MEMBRE", at, true, at, false, true,
            null, null, false, List.of(new AdminTeam.AccessView(UUID.randomUUID(), AdminFunction.PROSPECTION, true)));
    private final AdminTeam.PostView post = new AdminTeam.PostView("MARKETING", "MEMBRE", "Marketing", List.of(AdminFunction.AUDIT, AdminFunction.STATISTICS),
            List.of(AdminFunction.PROMOTIONS, AdminFunction.STATISTICS), 2);
    private AdminTeam service;
    private MockMvc mvc;

    @BeforeEach void setup() {
        service = mock(AdminTeam.class);
        mvc = mvc(service);
    }
    private static MockMvc mvc(AdminTeam service) {
        var beans = new DefaultListableBeanFactory();
        if (service != null) beans.registerSingleton("adminTeam", service);
        return MockMvcBuilders.standaloneSetup(new AdminTeamController(beans.getBeanProvider(AdminTeam.class))).setControllerAdvice(new ApiExceptionHandler()).build();
    }
    private MockHttpServletRequestBuilder proofs(MockHttpServletRequestBuilder request) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client).header("X-Waka-Admin-Session", adminToken);
    }
    private MockHttpServletRequestBuilder json(String path, String body) { return proofs(post(path)).contentType(MediaType.APPLICATION_JSON).content(body); }

    @Test void theTeamSaysExactlyItsFieldsAndNullsAreWritten() throws Exception {
        when(service.team(any(), eq(client), any())).thenReturn(new AdminTeam.TeamView(List.of(member), List.of(), List.of(new AdminTeam.Assignable("PROSPECTEUR", "MEMBRE", "Prospecteur")),
                List.of(AdminFunction.AUDIT), null));
        mvc.perform(proofs(get(TEAM))).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store")).andExpect(jsonPath("$.*", hasSize(5)))
                .andExpect(jsonPath("$.posts").doesNotExist()).andExpect(jsonPath("$.members[0].*", hasSize(14))).andExpect(jsonPath("$.members[0].pausedAt").isEmpty())
                .andExpect(jsonPath("$.members[0].accesses[0].*", hasSize(3))).andExpect(jsonPath("$.giveable[0]").value("AUDIT"));
    }

    @Test void aProspectorIsInvitedWithATownOrTheCodeHeHad() throws Exception {
        UUID commercial = UUID.randomUUID();
        when(service.invite(any(), any(), any(), any(), any(), any(), any(), any())).thenReturn(new AdminTeam.InvitationView(UUID.randomUUID(), "serge.ndongo@gmail.com", "PROSPECTEUR",
                "MEMBRE", at, at, "pending", true));
        String who = "{\"email\":\"serge.ndongo@gmail.com\",\"post\":\"PROSPECTEUR\",\"level\":\"MEMBRE\"";
        mvc.perform(json(TEAM + "/invitations", who + ",\"city\":\"DOUALA\"}")).andExpect(status().isCreated()).andExpect(header().string("Cache-Control", "no-store"));
        verify(service).invite(any(), eq(client), any(), eq("serge.ndongo@gmail.com"), eq(StaffPost.PROSPECTEUR), eq(StaffPost.Level.MEMBRE), eq("DOUALA"), isNull());
        mvc.perform(json(TEAM + "/invitations", who + ",\"commercialId\":\"" + commercial + "\"}")).andExpect(status().isCreated());
        verify(service).invite(any(), eq(client), any(), eq("serge.ndongo@gmail.com"), eq(StaffPost.PROSPECTEUR), eq(StaffPost.Level.MEMBRE), isNull(), eq(commercial));
        clearInvocations(service);
        for (String more : List.of(",\"city\":\"PARIS\"}", ",\"commercialId\":\"1\"}", ",\"code\":\"ABCDEF\"}", ",\"functions\":\"FINANCE\"}", ",\"city\":null}")) {
            mvc.perform(json(TEAM + "/invitations", who + more)).andExpect(status().isBadRequest());
        }
        mvc.perform(json(TEAM + "/invitations", "{\"email\":\"serge.ndongo@gmail.com\",\"post\":\"FONDATEUR\",\"level\":\"MEMBRE\"}")).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void aBreakAndAChangeOfPostReadOnlyTheirFields() throws Exception {
        when(service.pause(any(), any(), any(), any(), anyBoolean())).thenReturn(member);
        when(service.changePost(any(), any(), any(), any(), any(), any(), any())).thenReturn(member);
        String pauses = TEAM + "/members/" + account + "/pauses", changes = TEAM + "/members/" + account + "/post-changes";
        mvc.perform(json(pauses, "{\"action\":\"pause\"}")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(json(pauses, "{\"action\":\"resume\"}")).andExpect(status().isOk());
        verify(service).pause(any(), eq(client), any(), eq(account), eq(true));
        verify(service).pause(any(), eq(client), any(), eq(account), eq(false));
        mvc.perform(json(changes, "{\"post\":\"PROSPECTEUR\",\"level\":\"MEMBRE\",\"city\":\"YAOUNDE\"}")).andExpect(status().isOk());
        verify(service).changePost(any(), eq(client), any(), eq(account), eq(StaffPost.PROSPECTEUR), eq(StaffPost.Level.MEMBRE), eq("YAOUNDE"));
        clearInvocations(service);
        for (String bad : List.of("{}", "{\"action\":\"stop\"}", "{\"action\":true}", "{\"action\":\"pause\",\"until\":\"2027-02-01\"}")) mvc.perform(json(pauses, bad)).andExpect(status().isBadRequest());
        mvc.perform(json(TEAM + "/members/1/pauses", "{\"action\":\"pause\"}")).andExpect(status().isBadRequest());
        mvc.perform(json(changes, "{\"post\":\"PROSPECTEUR\",\"level\":\"MEMBRE\",\"city\":\"Douala\"}")).andExpect(status().isBadRequest());
        verifyNoInteractions(service);
    }

    @Test void aPostIsAskedFirstThenSavedAndAnUnknownOrRepeatedAccessIsRefused() throws Exception {
        when(service.setPost(any(), any(), any(), any(), any(), any(), anyBoolean())).thenReturn(new AdminTeam.PostSetting(post,
                List.of(new AdminTeam.PostEffect(AdminFunction.AUDIT, true, 2)), false));
        String start = "{\"post\":\"MARKETING\",\"level\":\"MEMBRE\",\"functions\":";
        mvc.perform(json(TEAM + "/posts", start + "\"AUDIT,STATISTICS\",\"save\":\"false\"}")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.saved").value(false)).andExpect(jsonPath("$.effects[0].people").value(2)).andExpect(jsonPath("$.post.*", hasSize(6)));
        verify(service).setPost(any(), eq(client), any(), eq(StaffPost.MARKETING), eq(StaffPost.Level.MEMBRE), eq(Set.of(AdminFunction.AUDIT, AdminFunction.STATISTICS)), eq(false));
        clearInvocations(service);
        for (String bad : List.of("\"AUDIT,AUDIT\",\"save\":\"true\"}", "\"ROOT\",\"save\":\"true\"}", "\"audit\",\"save\":\"true\"}", "\"\",\"save\":\"true\"}", "\"AUDIT,\",\"save\":\"true\"}",
                "\"AUDIT\",\"save\":\"yes\"}", "\"AUDIT\",\"save\":true}", "\"AUDIT\"}", "[\"AUDIT\"],\"save\":\"true\"}", "\"" + "AUDIT,".repeat(400) + "\",\"save\":\"true\"}")) {
            mvc.perform(json(TEAM + "/posts", start + bad)).andExpect(status().is4xxClientError());
        }
        verifyNoInteractions(service);
    }

    @Test void withoutBothProofsNothingIsAskedAndEachRefusalKeepsItsCode() throws Exception {
        for (var request : List.of(get(TEAM), post(TEAM + "/members/" + account + "/pauses").contentType(MediaType.APPLICATION_JSON).content("{\"action\":\"pause\"}"),
                post(TEAM + "/posts").contentType(MediaType.APPLICATION_JSON).content("{\"post\":\"MARKETING\",\"level\":\"MEMBRE\",\"functions\":\"AUDIT\",\"save\":\"true\"}"))) {
            mvc.perform(request).andExpect(status().is4xxClientError());
        }
        verifyNoInteractions(service);
        for (var refusal : Map.of(AdminException.Code.NOT_AUTHORIZED, 403, AdminException.Code.POST_NOT_ALLOWED, 403, AdminException.Code.MEMBER_PAUSED, 409,
                AdminException.Code.INVALID_ADMIN_SESSION, 401, AdminException.Code.ACCOUNT_REQUIRED, 409, AdminException.Code.ACCOUNT_NAME_MISSING, 409,
                AdminException.Code.PROSPECTOR_CODE_TAKEN, 409, AdminException.Code.ACCESS_PAUSED, 403).entrySet()) {
            reset(service);
            when(service.pause(any(), any(), any(), any(), anyBoolean())).thenThrow(new AdminException(refusal.getKey()));
            mvc.perform(json(TEAM + "/members/" + account + "/pauses", "{\"action\":\"pause\"}")).andExpect(status().is(refusal.getValue())).andExpect(header().string("Cache-Control", "no-store"));
        }
        mvc(null).perform(proofs(get(TEAM))).andExpect(status().isServiceUnavailable());
    }
}
