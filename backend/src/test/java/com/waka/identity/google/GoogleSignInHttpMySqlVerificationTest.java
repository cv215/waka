package com.waka.identity.google;

import com.waka.identity.api.GoogleSignInController;
import com.waka.identity.api.LoginController;
import com.waka.identity.application.GoogleSignInService;
import com.waka.identity.application.LoginService;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionPolicy;
import com.waka.identity.session.SessionRecoveryCrypto;
import com.waka.identity.session.SessionRecoveryPolicy;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** HTTP in memory -> Google sign-in -> real MySQL (opt-in). Google is played on 127.0.0.1; never a real SMS. */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class GoogleSignInHttpMySqlVerificationTest {
    private static final JsonMapper JSON = new JsonMapper();
    private static final String GOOGLE_ACCOUNT = "108234567890123456785";
    private final String client = UUID.randomUUID().toString();
    private final String phone = "+2376" + "0".repeat(7) + "5";
    private final Set<String> otpGates = new HashSet<>();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager transactions;
    private OtpCrypto otpCrypto;
    private SessionCrypto sessionCrypto;
    private SessionRecoveryCrypto recovery;
    private MutableClock clock;
    private Capture sms;
    private LocalGoogle google;
    private String gate;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(3);
        transactions = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        byte[] mac = new byte[32], enc = new byte[32], lookup = new byte[32], recoveryKey = new byte[32];
        random.nextBytes(mac); random.nextBytes(enc); random.nextBytes(lookup); random.nextBytes(recoveryKey);
        try {
            otpCrypto = new OtpCrypto(mac, enc, random);
            sessionCrypto = new SessionCrypto(lookup, random);
            recovery = new SessionRecoveryCrypto(recoveryKey, "local-google", random);
        } finally {
            Arrays.fill(mac, (byte) 0); Arrays.fill(enc, (byte) 0);
            Arrays.fill(lookup, (byte) 0); Arrays.fill(recoveryKey, (byte) 0);
        }
        clock = new MutableClock(); sms = new Capture(); google = new LocalGoogle();
    }

    @AfterEach void cleanOnlyOurRandomNamespaces() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM identity_session_recovery WHERE gate_hash=?", gate);
                jdbc.update("DELETE FROM identity_session WHERE gate_hash=?", gate);
                jdbc.update("DELETE FROM identity_account WHERE gate_hash=?", gate);
                jdbc.update("DELETE FROM identity_google_token_use WHERE gate_hash=?", gate);
                jdbc.update("DELETE FROM identity_session_gate WHERE gate_hash=?", gate);
            }
            for (String otpGate : otpGates) {
                jdbc.update("DELETE FROM otp_verification WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_rate_event WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_challenge WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_gate WHERE gate_hash=?", otpGate);
            }
        } finally {
            if (sms != null) sms.close();
            if (google != null) google.close();
        }
    }

    @Test void googleSignInThenNumberBySmsGivesOneAccountOpenedBothWays() throws Exception {
        MockMvc mvc = mvc(true);
        String idToken = google.token(GOOGLE_ACCOUNT, clock.instant());
        JsonNode session = signIn(mvc, idToken);
        assertEquals("Bearer", session.get("tokenType").asString());
        String token = session.get("token").asString(), account = session.get("accountId").asString();
        gate = jdbc.queryForObject("SELECT gate_hash FROM identity_account WHERE id=?", String.class, account);
        mvc.perform(googleCommand(idToken)).andExpect(status().isUnauthorized());

        mvc.perform(me(get("/api/v1/me/sign-in-methods"), token)).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.phone").value(false)).andExpect(jsonPath("$.google").value(true))
                .andExpect(jsonPath("$.googleAvailable").value(true));

        String challenge = challenge(mvc);
        mvc.perform(phoneLink(token, challenge, phone, sms.code())).andExpect(status().isNoContent());
        mvc.perform(me(get("/api/v1/me/sign-in-methods"), token)).andExpect(status().isOk())
                .andExpect(jsonPath("$.phone").value(true)).andExpect(jsonPath("$.google").value(true));

        clock.advance(61);
        String byPhone = mvc.perform(verify(challenge(mvc), phone, sms.code())).andExpect(status().isOk())
                .andReturn().getResponse().getContentAsString();
        assertEquals(account, JSON.readTree(byPhone).get("accountId").asString());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=?", Integer.class, gate));
        assertFalse(byPhone.contains(GOOGLE_ACCOUNT));
    }

    @Test void foreignOrBrokenTokensAreRefusedAndNothingIsCreated() throws Exception {
        MockMvc mvc = mvc(true);
        var foreign = new java.util.LinkedHashMap<String, Object>();
        foreign.put("iss", "https://accounts.google.com"); foreign.put("aud", LocalGoogle.OTHER_CLIENT);
        foreign.put("sub", GOOGLE_ACCOUNT); foreign.put("iat", clock.instant().getEpochSecond());
        foreign.put("exp", clock.instant().plusSeconds(3600).getEpochSecond());
        mvc.perform(googleCommand(google.sign(foreign))).andExpect(status().isUnauthorized());
        mvc.perform(googleCommand("pas.un.jeton")).andExpect(status().isUnauthorized());
        mvc.perform(post("/api/v1/auth/google-sessions").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"idToken\":\"x\",\"clientInstanceRef\":\"" + client + "\",\"email\":\"paul.etoa@gmail.com\"}"))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/v1/me/sign-in-methods")).andExpect(status().isUnauthorized());
        mvc.perform(me(post("/api/v1/me/google-links"), "a".repeat(43)).contentType(MediaType.APPLICATION_JSON)
                .content("{\"idToken\":\"" + google.token(GOOGLE_ACCOUNT, clock.instant()) + "\"}")).andExpect(status().isUnauthorized());
    }

    @Test void withoutOuimoonClientIdsGoogleSignInIsUnavailableAndPhoneStillWorks() throws Exception {
        MockMvc mvc = mvc(false);
        mvc.perform(googleCommand(google.token(GOOGLE_ACCOUNT, clock.instant()))).andExpect(status().isServiceUnavailable());
        String login = mvc.perform(verify(challenge(mvc), phone, sms.code())).andExpect(status().isOk())
                .andReturn().getResponse().getContentAsString();
        JsonNode session = JSON.readTree(login);
        gate = jdbc.queryForObject("SELECT gate_hash FROM identity_account WHERE id=?", String.class, session.get("accountId").asString());
        mvc.perform(me(get("/api/v1/me/sign-in-methods"), session.get("token").asString())).andExpect(status().isOk())
                .andExpect(jsonPath("$.phone").value(true)).andExpect(jsonPath("$.google").value(false))
                .andExpect(jsonPath("$.googleAvailable").value(false));
    }

    private MockMvc mvc(boolean configured) {
        var otp = new PersistentOtpService(jdbc, transactions, otpCrypto, new OtpPolicy(100), sms, clock);
        var sessions = new PersistentSessionService(jdbc, transactions, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                sessionCrypto, new SessionPolicy(Duration.ofMinutes(30), Duration.ofMinutes(10)), clock,
                new SessionRecoveryPolicy(Duration.ofSeconds(90)), recovery);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("login", new LoginService(otp, sessions));
        beans.registerSingleton("google", new GoogleSignInService(configured ? google.verifier(clock) : null, sessions, otp));
        return MockMvcBuilders.standaloneSetup(new LoginController(beans.getBeanProvider(LoginService.class)),
                        new GoogleSignInController(beans.getBeanProvider(GoogleSignInService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private JsonNode signIn(MockMvc mvc, String idToken) throws Exception {
        return JSON.readTree(mvc.perform(googleCommand(idToken)).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store")).andReturn().getResponse().getContentAsString());
    }
    private MockHttpServletRequestBuilder googleCommand(String idToken) {
        return post("/api/v1/auth/google-sessions").contentType(MediaType.APPLICATION_JSON)
                .content("{\"idToken\":\"" + idToken + "\",\"clientInstanceRef\":\"" + client + "\"}");
    }
    private String challenge(MockMvc mvc) throws Exception {
        var node = JSON.readTree(mvc.perform(post("/api/v1/auth/phone-challenges").contentType(MediaType.APPLICATION_JSON)
                        .header("Idempotency-Key", UUID.randomUUID())
                        .content("{\"phoneNumber\":\"" + phone + "\",\"purpose\":\"login\",\"clientInstanceRef\":\"" + client + "\"}"))
                .andExpect(status().isAccepted()).andReturn().getResponse().getContentAsString());
        String id = node.get("challengeId").asString();
        otpGates.add(jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, id));
        return id;
    }
    private MockHttpServletRequestBuilder verify(String challenge, String target, String code) {
        return post("/api/v1/auth/phone-challenges/" + challenge + "/verifications").contentType(MediaType.APPLICATION_JSON)
                .header("Idempotency-Key", UUID.randomUUID())
                .content("{\"phoneNumber\":\"" + target + "\",\"clientInstanceRef\":\"" + client + "\",\"code\":\"" + code + "\"}");
    }
    private MockHttpServletRequestBuilder phoneLink(String token, String challenge, String target, String code) {
        return me(post("/api/v1/me/phone-links"), token).contentType(MediaType.APPLICATION_JSON)
                .header("Idempotency-Key", UUID.randomUUID())
                .content("{\"challengeId\":\"" + challenge + "\",\"phoneNumber\":\"" + target + "\",\"code\":\"" + code + "\"}");
    }
    private MockHttpServletRequestBuilder me(MockHttpServletRequestBuilder request, String token) {
        return request.header("Authorization", "Bearer " + token).header("X-Waka-Client-Instance", client);
    }
    private static String required(String name) {
        String value = System.getenv(name);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Capture implements SmsGateway, AutoCloseable {
        private char[] lastCode;
        @Override public Submission send(SmsMessage message) { close(); lastCode = message.code(); return Submission.ACCEPTED; }
        String code() { return new String(lastCode); }
        @Override public void close() { if (lastCode != null) Arrays.fill(lastCode, '\0'); }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-03T12:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
