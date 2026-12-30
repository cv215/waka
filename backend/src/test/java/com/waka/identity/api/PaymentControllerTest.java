package com.waka.identity.api;

import com.waka.finance.PaymentException;
import com.waka.finance.PaymentService;
import com.waka.operations.api.ApiExceptionHandler;
import java.time.Instant;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * What a phone may say about money (founder, 15 December 2026): a sum to withdraw or to top up, never a fee, a balance, a
 * price or an account. The rules themselves (limits, balance, number, one withdrawal per key) are proven on MySQL.
 */
class PaymentControllerTest {
    private final String client = UUID.randomUUID().toString(), bearer = "Bearer " + "C".repeat(43);
    private final UUID key = UUID.randomUUID();
    private PaymentService payments;
    private MockMvc mvc;

    @BeforeEach void setup() {
        payments = mock(PaymentService.class);
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("payments", payments);
        mvc = MockMvcBuilders.standaloneSetup(new PaymentController(beans.getBeanProvider(PaymentService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).build();
    }

    private ResultActions send(String path, String body) throws Exception {
        return mvc.perform(post(path).header("Authorization", bearer).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", key.toString()).contentType(MediaType.APPLICATION_JSON).content(body));
    }
    private static String withdrawal(String sum) {
        return "{\"pocket\":\"credit\"," + sum + "\"method\":\"cm.mtn\",\"phone\":\"677777777\"}";
    }

    @Test void aWithdrawalSaysTheSumThatLeavesThePocketOrTheSumReceivedInTheOlderApps() throws Exception {
        var view = new PaymentService.WithdrawalView(UUID.randomUUID(), "credit", "cm.mtn", 1_779, 221, "pending", Instant.now(), null, false);
        when(payments.withdrawTotal(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString(), any())).thenReturn(view);
        when(payments.withdraw(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString())).thenReturn(view);
        send("/api/v1/withdrawals", withdrawal("\"totalXaf\":2000,")).andExpect(status().isCreated()).andExpect(jsonPath("$.feeXaf").value(221));
        verify(payments).withdrawTotal(any(), eq(client), eq(key), eq("credit"), eq(2_000), eq("cm.mtn"), eq("677777777"), isNull());
        send("/api/v1/withdrawals", withdrawal("\"totalXaf\":2000,\"feeXaf\":221,")).andExpect(status().isCreated());
        verify(payments).withdrawTotal(any(), eq(client), eq(key), eq("credit"), eq(2_000), eq("cm.mtn"), eq("677777777"), eq(221));
        send("/api/v1/withdrawals", withdrawal("\"amountXaf\":2500,")).andExpect(status().isCreated());
        verify(payments).withdraw(any(), eq(client), eq(key), eq("credit"), eq(2_500), eq("cm.mtn"), eq("677777777"));
        verifyNoMoreInteractions(payments);
    }

    @Test void theWithdrawalsThatOpenSoonAreSaidWithTheirOwnCodeAndReadBesideTheWallet() throws Exception {
        when(payments.withdrawTotal(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString(), any()))
                .thenThrow(new PaymentException(PaymentException.Code.WITHDRAWALS_SOON));
        when(payments.withdraw(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString()))
                .thenThrow(new PaymentException(PaymentException.Code.WITHDRAWALS_SOON));
        // A 5xx: the pages opened before the code existed, whichever sum they send, then say « momentanément indisponible ».
        for (String sum : new String[] {"\"totalXaf\":2000,", "\"amountXaf\":2000,"}) {
            send("/api/v1/withdrawals", withdrawal(sum)).andExpect(status().isServiceUnavailable())
                    .andExpect(content().contentType("application/problem+json")).andExpect(jsonPath("$.code").value("WITHDRAWALS_SOON"));
        }
        when(payments.withdrawalOpening(any(), eq(client))).thenReturn(new PaymentService.WithdrawalOpening("soon"));
        mvc.perform(get("/api/v1/wallet/withdrawal-opening").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(content().json("{\"state\":\"soon\"}", org.springframework.test.json.JsonCompareMode.STRICT));
        mvc.perform(get("/api/v1/wallet/withdrawal-opening").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
    }

    /** K104 (28 December 2026): the founder's minimum, beside the wallet, and the refusal that names it. */
    @Test void theSmallestWithdrawalIsReadBesideTheWalletAndARefusalUnderItSaysSo() throws Exception {
        when(payments.withdrawalMinimum(any(), eq(client))).thenReturn(new PaymentService.WithdrawalMinimumView(1_000));
        mvc.perform(get("/api/v1/wallet/withdrawal-minimum").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"minimumXaf\":1000}", org.springframework.test.json.JsonCompareMode.STRICT));
        mvc.perform(get("/api/v1/wallet/withdrawal-minimum").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        when(payments.withdrawTotal(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString(), any()))
                .thenThrow(new PaymentException(PaymentException.Code.WITHDRAWAL_TOO_SMALL));
        send("/api/v1/withdrawals", withdrawal("\"totalXaf\":900,")).andExpect(status().isUnprocessableContent())
                .andExpect(content().contentType("application/problem+json")).andExpect(jsonPath("$.code").value("WITHDRAWAL_TOO_SMALL"));
    }

    /** K108 (30 December 2026): what a withdrawal costs today, and the refusal when it costs more than the person has read. */
    @Test void theFeesAreReadBesideTheWalletAndAHigherOneIsNeverTakenUnread() throws Exception {
        var price = new com.waka.finance.ProviderRates.Price(37, 100);
        when(payments.withdrawalFees(any(), eq(client))).thenReturn(new PaymentService.WithdrawalFeesView(java.util.Map.of("earnings", java.util.Map.of("cm.mtn", price))));
        mvc.perform(get("/api/v1/wallet/withdrawal-fees").header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"pockets\":{\"earnings\":{\"cm.mtn\":{\"perMille\":37,\"fixedXaf\":100}}}}", org.springframework.test.json.JsonCompareMode.STRICT));
        mvc.perform(get("/api/v1/wallet/withdrawal-fees").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        when(payments.withdrawTotal(any(), anyString(), any(), anyString(), anyInt(), anyString(), anyString(), any()))
                .thenThrow(new PaymentException(PaymentException.Code.WITHDRAWAL_FEE_CHANGED));
        send("/api/v1/withdrawals", withdrawal("\"totalXaf\":2000,\"feeXaf\":100,")).andExpect(status().isConflict())
                .andExpect(content().contentType("application/problem+json")).andExpect(jsonPath("$.code").value("WITHDRAWAL_FEE_CHANGED"));
        reset(payments);
        for (String wrong : new String[] { "\"amountXaf\":2000,\"feeXaf\":100,", "\"totalXaf\":2000,\"feeXaf\":-1,", "\"totalXaf\":2000,\"feeXaf\":0,", "\"totalXaf\":2000,\"feeXaf\":\"100\"," }) {
            send("/api/v1/withdrawals", withdrawal(wrong)).andExpect(status().isBadRequest());
        }
        verifyNoInteractions(payments);
    }

    /** Founder, 16 December 2026: what he paid and nobody has received yet, beside the wallet, whose older apps accept no new field. */
    @Test void theMoneyKeptForTheClientIsReadBesideTheWallet() throws Exception {
        UUID ride = UUID.randomUUID();
        when(payments.held(any(), eq(client))).thenReturn(new PaymentService.HeldView(320, java.util.List.of(
                new PaymentService.HeldItem("ride", ride, Instant.parse("2026-12-16T20:52:00Z"), 320, "asked"))));
        mvc.perform(get("/api/v1/wallet/held").header("Authorization", bearer).header("X-Waka-Client-Instance", client)).andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().json("{\"totalXaf\":320,\"items\":[{\"kind\":\"ride\",\"reservationId\":\"" + ride
                        + "\",\"createdAt\":\"2026-12-16T20:52:00Z\",\"amountXaf\":320,\"state\":\"asked\"}]}", org.springframework.test.json.JsonCompareMode.STRICT));
        reset(payments);
        mvc.perform(get("/api/v1/wallet/held").header("X-Waka-Client-Instance", client)).andExpect(status().isUnauthorized());
        verifyNoInteractions(payments);
        // Nobody reads somebody else's: the account is the session's, and a request that names one is refused.
        mvc.perform(get("/api/v1/wallet/held?accountId=" + UUID.randomUUID()).header("Authorization", bearer).header("X-Waka-Client-Instance", client))
                .andExpect(status().isBadRequest());
        verifyNoInteractions(payments);
    }

    /** K73 (audit of 21 December 2026, F2): « Payer autrement » names the payment given up; the older apps send nothing new. */
    @Test void aPaymentGivenUpIsNamedByTheWindowAndNothingElseIsRead() throws Exception {
        UUID period = UUID.randomUUID(), stuck = UUID.randomUUID();
        var view = new PaymentService.PaymentView(UUID.randomUUID(), "subscription", period, "cm.orange", 3_000, 3_000, 0, "pending", false,
                Instant.now(), null, false, null);
        when(payments.pay(any(), anyString(), any(), anyString(), any(), anyString(), any(), any(), any(), any())).thenReturn(view);
        String body = "{\"purpose\":\"subscription\",\"targetId\":\"" + period + "\",\"method\":\"cm.orange\",\"phone\":\"696666666\"";
        send("/api/v1/payments", body + ",\"replacesPaymentId\":\"" + stuck + "\"}").andExpect(status().isCreated());
        verify(payments).pay(any(), eq(client), eq(key), eq("subscription"), eq(period), eq("cm.orange"), eq("696666666"), isNull(), eq(stuck), any());
        send("/api/v1/payments", body + "}").andExpect(status().isCreated());
        verify(payments).pay(any(), eq(client), eq(key), eq("subscription"), eq(period), eq("cm.orange"), eq("696666666"), isNull(), isNull(), any());
        for (String wrong : new String[] { "\"abc\"", "42", "null", "[\"" + stuck + "\"]" }) {
            send("/api/v1/payments", body + ",\"replacesPaymentId\":" + wrong + "}").andExpect(status().isBadRequest());
        }
        verifyNoMoreInteractions(payments);
    }

    /** K75 (audit of 21 December 2026): one answer for the account, the number and the network, with the time to wait. */
    @Test void tooManyRequestsSayWhenToTryAgainAndNotWhy() throws Exception {
        when(payments.pay(any(), anyString(), any(), anyString(), any(), anyString(), any(), any(), any(), any()))
                .thenThrow(new PaymentException(PaymentException.Code.TOO_MANY_PAYMENT_REQUESTS, 420));
        send("/api/v1/payments", TOPUP).andExpect(status().isTooManyRequests())
                .andExpect(header().string("Retry-After", "420")).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(content().contentType("application/problem+json"))
                .andExpect(jsonPath("$.type").value("about:blank")).andExpect(jsonPath("$.title").value("Demande refusee"))
                .andExpect(jsonPath("$.status").value(429)).andExpect(jsonPath("$.code").value("TOO_MANY_PAYMENT_REQUESTS"))
                .andExpect(jsonPath("$.detail").value("La demande ne peut pas etre traitee dans ce format ou ce contexte."))
                .andExpect(jsonPath("$.requestId").exists()).andExpect(jsonPath("$.serverTime").exists()).andExpect(jsonPath("$.length()").value(7));
    }

    /** 120 requests in ten minutes for one network address; the service asks for the count last, once per real request. */
    @Test void aNetworkAsksOneHundredAndTwentyTimesInTenMinutes() throws Exception {
        var view = new PaymentService.PaymentView(UUID.randomUUID(), "topup", null, "cm.mtn", 500, 500, 0, "pending", false, Instant.now(), null, false, null);
        when(payments.pay(any(), anyString(), any(), anyString(), any(), anyString(), any(), any(), any(), any())).thenAnswer(call -> {
            long wait = call.<java.util.function.LongSupplier>getArgument(9).getAsLong();
            if (wait > 0) throw new PaymentException(PaymentException.Code.TOO_MANY_PAYMENT_REQUESTS, wait);
            return view;
        });
        for (int i = 0; i < 120; i++) from("198.51.100.7").andExpect(status().isCreated());
        String wait = from("198.51.100.7").andExpect(status().isTooManyRequests()).andExpect(jsonPath("$.code").value("TOO_MANY_PAYMENT_REQUESTS"))
                .andReturn().getResponse().getHeader("Retry-After");
        org.junit.jupiter.api.Assertions.assertTrue(Integer.parseInt(wait) > 500 && Integer.parseInt(wait) <= 600, wait);
        from("203.0.113.20").andExpect(status().isCreated()); // another network
        // A replay, or a payment with the credit, never asks for the count: the service returns before.
        reset(payments);
        when(payments.pay(any(), anyString(), any(), anyString(), any(), anyString(), any(), any(), any(), any())).thenReturn(view);
        from("198.51.100.7").andExpect(status().isCreated());
    }
    /** And 3 000 in a day: many phones of one operator share an address. */
    @Test void aNetworkAsksThreeThousandTimesInADay() {
        var now = new java.util.concurrent.atomic.AtomicReference<>(Instant.parse("2026-12-21T10:00:00Z"));
        var limiter = PaymentController.perNetwork(clock(now::get));
        var request = new org.springframework.mock.web.MockHttpServletRequest();
        request.setRemoteAddr("198.51.100.7");
        int counted = 0;
        for (int wave = 0; wave < 30; wave++) {
            for (int i = 0; i < 121; i++) if (limiter.acquire(request) == 0) counted++;
            now.set(now.get().plusSeconds(600));
        }
        org.junit.jupiter.api.Assertions.assertEquals(3_000, counted);
        org.junit.jupiter.api.Assertions.assertEquals(86_400 - 30 * 600, limiter.acquire(request), "until the first ones are a day old");
    }
    private static java.time.Clock clock(java.util.function.Supplier<Instant> now) {
        java.time.InstantSource source = now::get;
        return source.withZone(java.time.ZoneOffset.UTC);
    }
    private static final String TOPUP = "{\"purpose\":\"topup\",\"method\":\"cm.mtn\",\"phone\":\"670000001\",\"amountXaf\":500}";
    private ResultActions from(String address) throws Exception {
        return mvc.perform(post("/api/v1/payments").with(request -> { request.setRemoteAddr(address); return request; }).header("Authorization", bearer)
                .header("X-Waka-Client-Instance", client).header("Idempotency-Key", UUID.randomUUID().toString()).contentType(MediaType.APPLICATION_JSON).content(TOPUP));
    }

    @Test void aPhoneNeverDecidesAFeeABalanceOrSomebodyElsesAccount() throws Exception {
        for (String sum : new String[] { "", "\"totalXaf\":2000,\"amountXaf\":2000,", "\"totalXaf\":2000,\"feeXaf\":0,", "\"totalXaf\":2000,\"feeXaf\":-5000,",
                "\"totalXaf\":2000,\"accountId\":\"" + UUID.randomUUID() + "\",", "\"totalXaf\":2000,\"creditXaf\":900000,",
                "\"totalXaf\":2000,\"totalXaf\":9000,", "\"totalXaf\":-2000,", "\"totalXaf\":0,", "\"totalXaf\":2000.5,", "\"totalXaf\":2e3,",
                "\"totalXaf\":\"2000\",", "\"totalXaf\":null,", "\"totalXaf\":99999999999,", "\"totalXaf\":[2000]," }) {
            send("/api/v1/withdrawals", withdrawal(sum)).andExpect(status().isBadRequest());
        }
        for (String extra : new String[] { "\"creditedXaf\":500000,", "\"state\":\"succeeded\",", "\"feeXaf\":0,", "\"applied\":true,", "\"totalXaf\":1,",
                "\"amountXaf\":-500," }) {
            send("/api/v1/payments", "{\"purpose\":\"topup\"," + extra + "\"method\":\"cm.mtn\",\"phone\":\"677777777\"}").andExpect(status().isBadRequest());
        }
        verifyNoInteractions(payments);
    }
}
