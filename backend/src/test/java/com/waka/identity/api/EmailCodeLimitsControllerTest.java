package com.waka.identity.api;

import com.waka.identity.email.EmailException;
import com.waka.identity.session.AccountDeletionException;
import com.waka.identity.session.AccountDeletions;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.SessionGrant;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * Simulation of 5 December 2026 (E8): in Cameroon many phones share one carrier address. E-mail code requests are
 * limited per device first, per network address only as a backstop, one family at a time, and every 429 says when to
 * try again (Retry-After, whole seconds) in the usual problem+json body.
 */
class EmailCodeLimitsControllerTest {
    private static final String CARRIER = "203.0.113.7", OTHER_NETWORK = "198.51.100.4";
    private static final String SIGNUPS = "/api/v1/auth/email-signups", RESETS = "/api/v1/auth/password-resets";
    private static final String SIGN_IN = "/api/v1/auth/email-sessions", DELETION = "/api/v1/me/account-deletion-codes";
    private final AtomicLong now = new AtomicLong(Instant.parse("2026-12-05T08:00:00Z").toEpochMilli());
    private final Clock clock = new Clock() {
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return Instant.ofEpochMilli(now.get()); }
    };
    private EmailAccounts emails;
    private MockMvc mvc;

    @BeforeEach void setup() {
        emails = mock(EmailAccounts.class);
        when(emails.startSignup(anyString(), any(), anyString(), anyString())).thenAnswer(call -> UUID.randomUUID());
        when(emails.startReset(anyString(), anyString(), anyString())).thenAnswer(call -> UUID.randomUUID());
        when(emails.startDeletion(any(), anyString(), anyString())).thenAnswer(call -> UUID.randomUUID());
        when(emails.startPayoutNumber(any(), anyString(), anyString(), anyString())).thenAnswer(call -> UUID.randomUUID());
        when(emails.signIn(anyString(), any(), anyString())).thenThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS));
        when(emails.confirmSignup(any(), any(), anyString())).thenThrow(new EmailException(EmailException.Code.INVALID_CODE));
        when(emails.confirmReset(any(), any(), any(), anyString())).thenThrow(new EmailException(EmailException.Code.INVALID_CODE));
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("emailAccounts", emails);
        var provider = beans.getBeanProvider(EmailAccounts.class);
        var signIn = new EmailSignInController(provider, limiter("RATE_LIMITED"), limiter("RATE_LIMITED"), limiter("RATE_LIMITED"),
                signInPerAddressLimiter(), signInLimiter(), signInLimiter());
        var deletion = new AccountDeletionController(provider, limiter("TOO_MANY_ATTEMPTS"));
        mvc = MockMvcBuilders.standaloneSetup(signIn, deletion).setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private CodeRequestLimiter signInLimiter() {
        return new CodeRequestLimiter("RATE_LIMITED", clock, CodeRequestLimiter.SIGN_IN_DEVICE_SHORT, CodeRequestLimiter.SIGN_IN_DEVICE_DAILY,
                CodeRequestLimiter.SIGN_IN_ADDRESS_SHORT, CodeRequestLimiter.SIGN_IN_ADDRESS_DAILY);
    }

    /** Review L-4: the sign-in counts per network address and e-mail address, with a looser ceiling per network address. */
    private CodeRequestLimiter signInPerAddressLimiter() {
        return new CodeRequestLimiter("RATE_LIMITED", clock, CodeRequestLimiter.SIGN_IN_DEVICE_SHORT, CodeRequestLimiter.SIGN_IN_DEVICE_DAILY,
                CodeRequestLimiter.SIGN_IN_ADDRESS_SHORT, CodeRequestLimiter.SIGN_IN_ADDRESS_DAILY, CodeRequestLimiter.SIGN_IN_NETWORK_SHORT);
    }

    private CodeRequestLimiter limiter(String refusal) {
        return new CodeRequestLimiter(refusal, clock, CodeRequestLimiter.DEVICE_SHORT, CodeRequestLimiter.DEVICE_DAILY,
                CodeRequestLimiter.ADDRESS_SHORT, CodeRequestLimiter.ADDRESS_DAILY);
    }

    @Test void thirtyOneDevicesBehindOneCarrierAddressAllGetTheirSignUpCodeTheSameDay() throws Exception {
        for (int i = 0; i < 31; i++) {
            signup(device(), CARRIER).andExpect(status().isAccepted());
            now.addAndGet(60_000);
        }
        verify(emails, times(31)).startSignup(anyString(), any(), anyString(), anyString());
    }

    @Test void elevenRequestsFromOneDeviceWithinFifteenMinutesAreRefusedWithRetryAfter() throws Exception {
        String phone = device();
        for (int i = 0; i < 10; i++) {
            signup(phone, CARRIER).andExpect(status().isAccepted());
            now.addAndGet(1_000);
        }
        // The first request leaves the 15-minute window 900 s after it was made: 890 s from now.
        refused(signup(phone, CARRIER), "RATE_LIMITED", 890);
        refused(signup(phone, OTHER_NETWORK), "RATE_LIMITED", 890);
        verify(emails, times(10)).startSignup(anyString(), any(), anyString(), anyString());
        // Its neighbours behind the same address are not held back, nor its other families.
        signup(device(), CARRIER).andExpect(status().isAccepted());
        reset(phone, CARRIER).andExpect(status().isAccepted());
        now.addAndGet(890_000);
        signup(phone, CARRIER).andExpect(status().isAccepted());
    }

    @Test void aDeviceGetsThirtyCodesADayWhateverTheWindows() throws Exception {
        String phone = device();
        for (int window = 0; window < 3; window++) {
            for (int i = 0; i < 10; i++) signup(phone, CARRIER).andExpect(status().isAccepted());
            now.addAndGet(CodeRequestLimiter.SHORT.toMillis());
        }
        // 45 minutes after the first: it is free again 24 hours after the first request.
        refused(signup(phone, CARRIER), "RATE_LIMITED", 86_400 - 45 * 60);
    }

    @Test void theNetworkAddressIsOnlyABackstopAgainstRotatedDeviceReferences() throws Exception {
        for (int i = 0; i < 60; i++) signup(device(), CARRIER).andExpect(status().isAccepted());
        refused(signup(device(), CARRIER), "RATE_LIMITED", 900);
        signup(device(), OTHER_NETWORK).andExpect(status().isAccepted());
        // The device refused by its address was not counted: it still has its ten requests on another network.
        String phone = device();
        refused(signup(phone, CARRIER), "RATE_LIMITED", 900);
        for (int i = 0; i < 10; i++) signup(phone, OTHER_NETWORK).andExpect(status().isAccepted());
        refused(signup(phone, OTHER_NETWORK), "RATE_LIMITED", 900);
        now.addAndGet(900_000);
        signup(device(), CARRIER).andExpect(status().isAccepted());
    }

    @Test void theDeletionCodeIsLimitedPerDeviceWithItsOwnCodeAndRetryAfter() throws Exception {
        String phone = device();
        for (int i = 0; i < 10; i++) deletion(phone, CARRIER).andExpect(status().isAccepted());
        refused(deletion(phone, CARRIER), "TOO_MANY_ATTEMPTS", 900);
        deletion(device(), CARRIER).andExpect(status().isAccepted());
        signup(phone, CARRIER).andExpect(status().isAccepted());
    }

    @Test void aLimitInsideTheServiceKeepsItsWaitAndItsCode() throws Exception {
        when(emails.startReset(anyString(), anyString(), anyString())).thenThrow(new EmailException(EmailException.Code.RATE_LIMITED, 1_234));
        refused(reset(device(), CARRIER), "RATE_LIMITED", 1_234);
        when(emails.startDeletion(any(), anyString(), anyString())).thenThrow(new EmailException(EmailException.Code.RATE_LIMITED, 2_345));
        refused(deletion(device(), CARRIER), "TOO_MANY_ATTEMPTS", 2_345);
    }

    /** Review M3 (6 December 2026): sign-ins and code confirmations per device first, per address as a backstop. */
    @Test void signInsAndCodeConfirmationsAreLimitedPerDeviceThenPerAddress() throws Exception {
        String phone = device();
        for (int i = 0; i < 20; i++) signIn(phone, CARRIER).andExpect(status().isUnauthorized());
        refused(signIn(phone, CARRIER), "RATE_LIMITED", 900);
        refused(signIn(phone, OTHER_NETWORK), "RATE_LIMITED", 900);
        signIn(device(), CARRIER).andExpect(status().isUnauthorized());
        // Each route has its own counts: the same device still confirms its codes.
        for (int i = 0; i < 20; i++) confirmSignup(phone, CARRIER).andExpect(status().isUnauthorized());
        refused(confirmSignup(phone, CARRIER), "RATE_LIMITED", 900);
        for (int i = 0; i < 20; i++) confirmReset(phone, CARRIER).andExpect(status().isUnauthorized());
        refused(confirmReset(phone, CARRIER), "RATE_LIMITED", 900);
        verify(emails, times(21)).signIn(anyString(), any(), anyString());
        verify(emails, times(20)).confirmSignup(any(), any(), anyString());
        // 120 a quarter of an hour per address: devices that rotate their reference stop there (21 already counted).
        for (int i = 0; i < 99; i++) signIn(device(), CARRIER).andExpect(status().isUnauthorized());
        refused(signIn(device(), CARRIER), "RATE_LIMITED", 900);
        signIn(device(), OTHER_NETWORK).andExpect(status().isUnauthorized());
        // A day: 60 per device.
        String daily = device();
        for (int window = 0; window < 3; window++) {
            for (int i = 0; i < 20; i++) signIn(daily, "192.0.2." + (window + 1)).andExpect(status().isUnauthorized());
            now.addAndGet(CodeRequestLimiter.SHORT.toMillis());
        }
        refused(signIn(daily, "192.0.2.9"), "RATE_LIMITED", 86_400 - 45 * 60);
    }

    /** Review M2 (6 December 2026): a made-up bearer gets its 401 before any limit is counted, for its device or address. */
    @Test void aCallerWithoutAWorkingSessionUsesNoBudgetOfTheDeletionOrPayoutRoutes() throws Exception {
        String intruder = device();
        doThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS)).when(emails).authenticate(any(), eq(intruder));
        for (int i = 0; i < 15; i++) deletion(intruder, CARRIER).andExpect(status().isUnauthorized());
        for (int i = 0; i < 15; i++) payout(intruder, CARRIER).andExpect(status().isUnauthorized());
        for (int i = 0; i < 61; i++) {
            String rotated = device();
            doThrow(new EmailException(EmailException.Code.INVALID_CREDENTIALS)).when(emails).authenticate(any(), eq(rotated));
            deletion(rotated, CARRIER).andExpect(status().isUnauthorized());
            payout(rotated, CARRIER).andExpect(status().isUnauthorized());
        }
        verify(emails, never()).startDeletion(any(), anyString(), anyString());
        verify(emails, never()).startPayoutNumber(any(), anyString(), anyString(), anyString());
        // Once its session works, the device has all its requests, and so has the address.
        doNothing().when(emails).authenticate(any(), eq(intruder));
        for (int i = 0; i < 10; i++) {
            deletion(intruder, CARRIER).andExpect(status().isAccepted());
            payout(intruder, CARRIER).andExpect(status().isAccepted());
        }
        refused(deletion(intruder, CARRIER), "TOO_MANY_ATTEMPTS", 900);
        refused(payout(intruder, CARRIER), "RATE_LIMITED", 900);
    }

    /**
     * Second review L-4 (6 December 2026): one person failing to sign in behind a carrier address used to lock out every
     * neighbour. The sign-in counts per network address and e-mail address; a success gives back its count.
     */
    @Test void failedSignInsOnOneAddressLeaveTheOtherAddressesOfTheNetworkFreeAndSuccessesCountNothing() throws Exception {
        for (int i = 0; i < 120; i++) signIn(device(), CARRIER, "blaise.mvondo@gmail.com").andExpect(status().isUnauthorized());
        refused(signIn(device(), CARRIER, "blaise.mvondo@gmail.com"), "RATE_LIMITED", 900);
        refused(signIn(device(), CARRIER, "Blaise.Mvondo@Gmail.com"), "RATE_LIMITED", 900);
        // Paul Etoa, behind the same carrier address, signs in as often as he likes: his successes count nothing,
        // neither for his address nor for the network address (600 in all per quarter of an hour).
        doAnswer(call -> grant()).when(emails).signIn(eq("paul.etoa@gmail.com"), any(), anyString());
        for (int i = 0; i < 500; i++) signIn(device(), CARRIER, "paul.etoa@gmail.com").andExpect(status().isOk());
        signIn(device(), CARRIER, "amina.nkoulou@gmail.com").andExpect(status().isUnauthorized());
        // Code confirmations that succeed give back their count too (120 a quarter of an hour per network address).
        doAnswer(call -> grant()).when(emails).confirmSignup(any(), any(), anyString());
        doAnswer(call -> grant()).when(emails).confirmReset(any(), any(), any(), anyString());
        for (int i = 0; i < 130; i++) {
            confirmSignup(device(), CARRIER).andExpect(status().isOk());
            confirmReset(device(), CARRIER).andExpect(status().isOk());
        }
    }

    /** Review L-4: the network address alone still has a ceiling, 600 sign-ins a quarter of an hour, whatever the addresses. */
    @Test void aNetworkAddressTryingManyEmailAddressesStopsAtItsOwnCeiling() throws Exception {
        for (int i = 0; i < CodeRequestLimiter.SIGN_IN_NETWORK_SHORT; i++) {
            signIn(device(), CARRIER, "voisin" + i + "@gmail.com").andExpect(status().isUnauthorized());
        }
        refused(signIn(device(), CARRIER, "christian.ndzana@gmail.com"), "RATE_LIMITED", 900);
        signIn(device(), OTHER_NETWORK, "christian.ndzana@gmail.com").andExpect(status().isUnauthorized());
        now.addAndGet(900_000);
        signIn(device(), CARRIER, "christian.ndzana@gmail.com").andExpect(status().isUnauthorized());
    }

    /** Second review M-1 and M-2 (6 December 2026): the deletion route passes the network address and answers the dispute blocker. */
    @Test void theDeletionCodeIsAskedWithTheNetworkAddressAndAnOpenPaymentDisputeIsAConflict() throws Exception {
        deletion(device(), CARRIER).andExpect(status().isAccepted());
        verify(emails).startDeletion(any(), anyString(), eq("v4:cb007107"));
        when(emails.startDeletion(any(), anyString(), anyString()))
                .thenThrow(new AccountDeletionException(AccountDeletions.Blocker.PAYMENT_DISPUTE_OPEN));
        deletion(device(), CARRIER).andExpect(status().isConflict())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.code").value("PAYMENT_DISPUTE_OPEN"));
    }

    @Test void retryAfterIsSentOnA429OnlyAndIsBounded() {
        assertEquals("1234", new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "RATE_LIMITED", 1_234).getHeaders().getFirst("Retry-After"));
        assertTrue(new ProfileHttpException(HttpStatus.CONFLICT, "NO_EMAIL", 1_234).getHeaders().isEmpty());
        assertTrue(new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "RATE_LIMITED").getHeaders().isEmpty());
        assertEquals("2592000", new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, "RATE_LIMITED", 10_000_000).getHeaders().getFirst("Retry-After"));
        assertEquals(0, new EmailException(EmailException.Code.INVALID_CODE, 60).retryAfterSeconds());
    }

    private static void refused(ResultActions result, String code, long seconds) throws Exception {
        result.andExpect(status().isTooManyRequests())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(header().string("Retry-After", Long.toString(seconds)))
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.status").value(429))
                .andExpect(jsonPath("$.code").value(code));
    }

    private ResultActions signup(String device, String network) throws Exception {
        return mvc.perform(from(post(SIGNUPS), network).contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"amina.nkoulou@gmail.com\",\"password\":\"Mangues-de-Bonapriso-2026\",\"clientInstanceRef\":\"" + device + "\"}"));
    }

    private ResultActions reset(String device, String network) throws Exception {
        return mvc.perform(from(post(RESETS), network).contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"paul.etoa@gmail.com\",\"clientInstanceRef\":\"" + device + "\"}"));
    }

    private ResultActions signIn(String device, String network) throws Exception {
        return signIn(device, network, "blaise.mvondo@gmail.com");
    }

    private ResultActions signIn(String device, String network, String email) throws Exception {
        return mvc.perform(from(post(SIGN_IN), network).contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"" + email + "\",\"password\":\"Ndole-du-dimanche-2026\",\"clientInstanceRef\":\"" + device + "\"}"));
    }

    /** A session as the service gives it (the controller writes it, then closes it). */
    private static SessionGrant grant() {
        SessionGrant grant = mock(SessionGrant.class);
        when(grant.sessionId()).thenReturn(UUID.randomUUID());
        when(grant.accountId()).thenReturn(UUID.randomUUID());
        when(grant.absoluteExpiresAt()).thenReturn(Instant.parse("2026-12-05T20:00:00Z"));
        when(grant.idleExpiresAt()).thenReturn(Instant.parse("2026-12-05T08:30:00Z"));
        when(grant.token()).thenAnswer(call -> "T".repeat(43).toCharArray());
        return grant;
    }

    private ResultActions confirmSignup(String device, String network) throws Exception {
        return mvc.perform(from(post(SIGNUPS + "/" + UUID.randomUUID() + "/verifications"), network).contentType(MediaType.APPLICATION_JSON)
                .content("{\"code\":\"123456\",\"clientInstanceRef\":\"" + device + "\"}"));
    }

    private ResultActions confirmReset(String device, String network) throws Exception {
        return mvc.perform(from(post(RESETS + "/" + UUID.randomUUID() + "/verifications"), network).contentType(MediaType.APPLICATION_JSON)
                .content("{\"code\":\"123456\",\"password\":\"Plantains-de-Mvog-Mbi-2026\",\"clientInstanceRef\":\"" + device + "\"}"));
    }

    private ResultActions payout(String device, String network) throws Exception {
        return mvc.perform(from(post("/api/v1/me/payout-number-codes"), network).contentType(MediaType.APPLICATION_JSON)
                .header("Authorization", "Bearer " + "B".repeat(43)).header("X-Waka-Client-Instance", device)
                .content("{\"phoneNumber\":\"+237670000000\"}"));
    }

    private ResultActions deletion(String device, String network) throws Exception {
        return mvc.perform(from(post(DELETION), network).contentType(MediaType.APPLICATION_JSON)
                .header("Authorization", "Bearer " + "B".repeat(43)).header("X-Waka-Client-Instance", device).content("{}"));
    }

    /** Behind Caddy every request comes from 127.0.0.1 with the visitor's address in X-Forwarded-For. */
    private static MockHttpServletRequestBuilder from(MockHttpServletRequestBuilder request, String network) {
        return request.header("X-Forwarded-For", network);
    }

    private static String device() { return UUID.randomUUID().toString(); }
}
