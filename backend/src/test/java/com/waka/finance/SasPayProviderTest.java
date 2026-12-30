package com.waka.finance;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.sun.net.httpserver.HttpServer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** Real local HTTP against a stand-in of the SasPay API (no call leaves the machine). */
class SasPayProviderTest {
    private static final String KEY = "sk_test_4f9a2c7e1b8d3a6f";
    private static final String SECRET = "whsec_0123456789abcdef";
    private static final String EMAIL = "paiements@example.com";
    private static final Instant NOW = Instant.parse("2026-11-23T10:00:00Z");
    private HttpServer server;
    private SasPayProvider provider;
    private URI base;
    private final List<String> seen = new CopyOnWriteArrayList<>(), queries = new CopyOnWriteArrayList<>();
    private final Map<String, String> answers = new ConcurrentHashMap<>();
    private final Map<String, Integer> codes = new ConcurrentHashMap<>();
    /** The code of the next answer only. */
    private final Map<String, Integer> firstCode = new ConcurrentHashMap<>();
    private final String ours = UUID.randomUUID().toString();
    private final String theirs = "9c3f2a10-4b7e-4f1a-9d2e-9b6a7c1e4a02";

    @BeforeEach void start() throws Exception {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/", exchange -> {
            String body = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
            String route = exchange.getRequestMethod() + " " + exchange.getRequestURI().getPath();
            queries.add(String.valueOf(exchange.getRequestURI().getRawQuery()));
            seen.add(route + " auth=" + exchange.getRequestHeaders().getFirst("Authorization")
                    + " key=" + exchange.getRequestHeaders().getFirst("Idempotency-Key") + " " + body);
            byte[] out = answers.getOrDefault(route, "{}").getBytes(StandardCharsets.UTF_8);
            Integer once = firstCode.remove(route);
            exchange.sendResponseHeaders(once != null ? once : codes.getOrDefault(route, 200), out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
        base = URI.create("http://127.0.0.1:" + server.getAddress().getPort() + "/api/v1/");
        provider = new SasPayProvider(base, KEY, SECRET, EMAIL, Clock.fixed(NOW, ZoneOffset.UTC));
    }
    @AfterEach void stop() { server.stop(0); }

    private static String created(String id, String page) {
        return "{\"success\":true,\"data\":{\"message\":\"ok\",\"id\":\"" + id + "\",\"status\":\"PENDING\",\"checkout_url\":\"" + page + "\"},\"code\":201}";
    }

    @Test void collectPushesWithWakaIdAsIdempotencyKey() throws Exception {
        answers.put("POST /api/v1/payments/softpay/", created(theirs, ""));
        codes.put("POST /api/v1/payments/softpay/", 201);
        var started = provider.collect(ours, 5000, "cm.mtn", "+237670000000", "Recharge Ouimoon");
        assertEquals(theirs, started.reference());
        assertNull(started.checkoutUrl(), "MTN: a push to the phone, no page");
        String call = seen.getFirst();
        assertTrue(call.startsWith("POST /api/v1/payments/softpay/ auth=Bearer " + KEY + " key=" + ours + " "), call);
        assertTrue(call.contains("\"amount\":\"5000.00\"") && call.contains("\"currency\":\"XAF\"") && call.contains("\"country\":\"CM\"")
                && call.contains("\"network\":\"mtn_cm\"") && call.contains("\"phone\":\"+237670000000\"")
                && call.contains("\"email\":\"" + EMAIL + "\"") && call.contains("\"fee_charge_mode\":\"DEDUCTED\""), call);
    }

    @Test void orangeMoneyGivesTheSasPayPageOnly() throws Exception {
        answers.put("POST /api/v1/payments/softpay/", created(theirs, "https://pay.saspay.me/checkout/abc123"));
        var started = provider.collect(ours, 5000, "cm.orange", "+237690000000", "x");
        assertEquals("https://pay.saspay.me/checkout/abc123", started.checkoutUrl());
        assertTrue(seen.getFirst().contains("\"network\":\"orange_cm\""));
        answers.put("POST /api/v1/payments/softpay/", created(theirs, "https://evil.example/pay"));
        assertNull(provider.collect(UUID.randomUUID().toString(), 5000, "cm.orange", "+237690000000", "x").checkoutUrl(),
                "a page outside saspay.me is never handed to the app");
    }

    @Test void refusalsCreateNothing() throws Exception {
        codes.put("POST /api/v1/payments/softpay/", 422);
        answers.put("POST /api/v1/payments/softpay/", "{\"success\":false,\"error\":{\"code\":\"no_route_available\"}}");
        assertNull(provider.collect(ours, 500, "cm.mtn", "+237670000000", "x").reference());
        assertThrows(IllegalArgumentException.class, () -> provider.collect("not-ours", 500, "cm.mtn", "+237670000000", "x"));
        assertThrows(IllegalArgumentException.class, () -> provider.collect(ours, 500, "cm.mtn", "670000000", "x"));
        assertThrows(IllegalArgumentException.class, () -> provider.collect(ours, 500, "credit", "+237670000000", "x"));
    }

    @Test void statusesAreSasPayWordsAndThePayerChargedAmount() throws Exception {
        String route = "GET /api/v1/payments/" + theirs + "/verify/";
        answers.put(route, "{\"success\":true,\"data\":{\"id\":\"" + theirs + "\",\"status\":\"SUCCESS\",\"requested_amount\":\"5000.00\","
                + "\"debited_amount\":\"5000.00\",\"net_amount\":\"4912.50\",\"currency\":\"XAF\"}}");
        var paid = provider.payment(theirs);
        assertEquals(PaymentProvider.State.SUCCEEDED, paid.state());
        assertEquals(5000L, paid.amountXaf());
        assertEquals("XAF", paid.currency());
        answers.put(route, "{\"data\":{\"status\":\"SUCCESS\",\"requested_amount\":\"5000.00\",\"debited_amount\":\"5087.50\",\"currency\":\"XAF\"}}");
        assertEquals(null, provider.payment(theirs).amountXaf(), "fees added on top: not whole francs, the payment goes to review");
        answers.put(route, "{\"data\":{\"status\":\"FAILED\",\"currency\":\"XAF\"}}");
        assertEquals(PaymentProvider.State.FAILED, provider.payment(theirs).state());
        answers.put(route, "{\"data\":{\"status\":\"PENDING\"}}");
        assertEquals(PaymentProvider.State.PENDING, provider.payment(theirs).state());
        answers.put(route, "{\"data\":{\"status\":\"REVERSED\"}}");
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.payment(theirs));
        codes.put(route, 404);
        assertEquals(PaymentProvider.State.PENDING, provider.payment(theirs).state());
    }

    @Test void aLostAnswerIsSentAgainUnchangedWithTheSameKey() throws Exception {
        codes.put("POST /api/v1/payments/softpay/", 502);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.collect(ours, 5000, "cm.mtn", "+237670000000", "Recharge Ouimoon"));
        codes.put("POST /api/v1/payments/softpay/", 201);
        answers.put("POST /api/v1/payments/softpay/", created(theirs, ""));
        answers.put("GET /api/v1/payments/" + theirs + "/verify/", "{\"data\":{\"status\":\"SUCCESS\",\"debited_amount\":\"5000.00\",\"currency\":\"XAF\"}}");
        assertEquals(PaymentProvider.State.SUCCEEDED, provider.payment(ours).state());
        String first = seen.get(0).replaceFirst("^\\S+ \\S+ ", ""), again = seen.get(1).replaceFirst("^\\S+ \\S+ ", "");
        assertEquals(first, again, "exactly the same request and Idempotency-Key");
        assertEquals("GET /api/v1/payments/" + theirs + "/verify/", seen.get(2).split(" auth=")[0]);
        assertEquals(3, seen.size(), "MTN: sent again at the lookup only");
        assertNull(provider.foundPage(ours));
    }

    @Test void anOrangePayerStillGetsThePageWhenTheFirstAnswerIsLost() throws Exception {
        String route = "POST /api/v1/payments/softpay/";
        answers.put(route, created(theirs, "https://pay.saspay.me/checkout/kZ2v9rT4bQxL8mNpYw=="));
        firstCode.put(route, 502);
        codes.put(route, 201);
        var started = provider.collect(ours, 5000, "cm.orange", "+237690000000", "x");
        assertEquals(theirs, started.reference());
        assertEquals("https://pay.saspay.me/checkout/kZ2v9rT4bQxL8mNpYw==", started.checkoutUrl());
        assertEquals(2, seen.size());
        assertEquals(seen.get(0), seen.get(1), "exactly the same request and Idempotency-Key");
    }

    @Test void theOrangePageFoundAtTheLookupIsKeptForThePayer() throws Exception {
        String route = "POST /api/v1/payments/softpay/";
        firstCode.put(route, 504);
        codes.put(route, 409);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.collect(ours, 5000, "cm.orange", "+237690000000", "x"));
        assertEquals(PaymentProvider.State.PENDING, provider.payment(ours).state(), "SasPay is still busy with the first request");
        assertNull(provider.foundPage(ours));
        codes.put(route, 201);
        answers.put(route, created(theirs, "https://pay.saspay.me/checkout/abc"));
        answers.put("GET /api/v1/payments/" + theirs + "/verify/", "{\"data\":{\"status\":\"PENDING\"}}");
        assertEquals(PaymentProvider.State.PENDING, provider.payment(ours).state());
        assertEquals("https://pay.saspay.me/checkout/abc", provider.foundPage(ours));
        assertNull(provider.foundPage(UUID.randomUUID().toString()));
        var sent = seen.stream().filter(call -> call.startsWith("POST ")).toList();
        assertEquals(4, sent.size());
        assertEquals(1, Set.copyOf(sent).size(), "always the same request and Idempotency-Key");
    }

    @Test void aRefusalAfterALostAnswerIsNeverAFailure() {
        String route = "POST /api/v1/payments/softpay/";
        for (int refusal : new int[] { 409, 422, 429 }) {
            firstCode.put(route, 504);
            codes.put(route, refusal);
            assertThrows(PaymentProvider.ProviderUnavailable.class,
                    () -> provider.collect(UUID.randomUUID().toString(), 5000, "cm.orange", "+237690000000", "x"), "the payer may have been asked: " + refusal);
        }
    }

    @Test void aRefusedPageIsNamedByItsHostOnly() {
        assertEquals("evil.example", SasPayProvider.host("https://evil.example/pay/secret?t=1"));
        assertEquals("unreadable", SasPayProvider.host("https://evil example/pay"));
        assertEquals("unreadable", SasPayProvider.host("not a page\nAPPLICATION_READY"));
    }

    @Test void withdrawalsSendTheFullAmountToTheNationalNumber() throws Exception {
        answers.put("POST /api/v1/payouts/initialize/", "{\"success\":true,\"data\":{\"message\":\"ok\",\"id\":\"" + theirs + "\"}}");
        codes.put("POST /api/v1/payouts/initialize/", 201);
        assertEquals(theirs, provider.send(ours, 2000, "cm.orange", "+237690000000", "Retrait Ouimoon").reference());
        String call = seen.getFirst();
        assertTrue(call.contains(" key=" + ours + " ") && call.contains("\"method\":\"orange_cm\"") && call.contains("\"msisdn\":\"690000000\"")
                && call.contains("\"amount\":\"2000.00\"") && call.contains("\"fee_charge_mode\":\"ADD_ON\""), call);
        String route = "GET /api/v1/payouts/" + theirs + "/verify/";
        answers.put(route, "{\"data\":{\"status\":\"SUCCESS\",\"requested_amount\":\"2000.00\",\"net_amount\":\"2000.00\",\"currency\":\"XAF\"}}");
        var done = provider.transfer(theirs);
        assertEquals(PaymentProvider.State.SUCCEEDED, done.state());
        assertEquals(2000L, done.amountXaf());
        codes.put("POST /api/v1/payouts/initialize/", 403);
        assertNull(provider.send(UUID.randomUUID().toString(), 2000, "cm.mtn", "+237670000000", "x").reference(), "ip_not_whitelisted: nothing sent");
    }

    /**
     * Founder, 15 December 2026 (« la personne a essayé de faire un retrait de 2000frs mais ca n'est pas passé »): SasPay
     * says why it refuses, and WAKA keeps that reason, as a short code only.
     */
    @Test void aRefusedWithdrawalKeepsItsReason() throws Exception {
        String route = "POST /api/v1/payouts/initialize/";
        for (var said : List.of(
                Map.entry("{\"success\":false,\"error\":{\"message\":\"x\",\"code\":\"ip_not_whitelisted\"},\"code\":403}", "ip_not_whitelisted"),
                Map.entry("{\"message\":\"x\",\"code\":\"payout_not_enabled\"}", "payout_not_enabled"),
                Map.entry("{\"success\":false,\"error\":{\"recipient\":{\"msisdn\":[\"x\"]},\"amount\":[\"x\"]},\"code\":400}", "invalid:amount+recipient"),
                Map.entry("{\"detail\":\"x\"}", "unknown"),
                Map.entry("{\"error\":{\"code\":\"237690000000\"}}", "unknown"),
                Map.entry("{\"error\":{\"code\":\"a b\\nAPPLICATION_READY\"}}", "unknown"),
                Map.entry("<html>", "unknown"))) {
            answers.put(route, said.getKey());
            codes.put(route, 422);
            var refused = provider.send(UUID.randomUUID().toString(), 2000, "cm.orange", "+237690000000", "x");
            assertNull(refused.reference(), "nothing was sent");
            assertEquals(said.getValue(), refused.refusal(), said.getKey());
        }
        answers.put(route, "{\"success\":true,\"data\":{\"id\":\"" + theirs + "\"}}");
        codes.put(route, 201);
        assertNull(provider.send(ours, 2000, "cm.orange", "+237690000000", "x").refusal());
    }

    /** What SasPay writes next to the code goes to the service's journal: never a number, an address, a key or a new line. */
    @Test void theReasonWrittenDownNamesNobody() {
        assertEquals("Le numéro # de # est refusé, clé #", ProviderHttp.cleaned("Le numéro +237690000000 de paul@example.com est\nrefusé, clé sk_live_4f9a2c7e1b8d3a6f"));
        assertEquals("Solde insuffisant : # XAF", ProviderHttp.cleaned("Solde insuffisant : 2412.50 XAF"));
        assertEquals("appelle # # # # #", ProviderHttp.cleaned("appelle 6 90 00 00 00"), "every figure, even alone");
        assertEquals("Recipient # # not registered", ProviderHttp.cleaned("Recipient PAUL ETOA not registered"));
        assertEquals("# # : wallet frozen", ProviderHttp.cleaned("Paul Etoa : wallet frozen"));
        assertEquals("IP address not whitelisted (Cameroon, MTN)", ProviderHttp.cleaned("IP address not whitelisted (Cameroon, MTN)"));
        assertEquals("", ProviderHttp.cleaned(null));
        assertEquals(160, ProviderHttp.cleaned("mot ".repeat(90)).length());
    }

    /** « Too slow » and « still busy with this request » do not say that nothing left: the money is not given back yet. */
    @Test void anUndecidedRefusalIsNotARefund() throws Exception {
        String route = "POST /api/v1/payouts/initialize/";
        for (int undecided : new int[] { 408, 409 }) {
            String id = UUID.randomUUID().toString();
            codes.put(route, undecided);
            answers.put(route, "{\"error\":{\"code\":\"request_in_progress\"}}");
            assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.send(id, 2000, "cm.mtn", "+237670000000", "x"), "" + undecided);
            assertEquals(PaymentProvider.State.PENDING, provider.transfer(id).state());
            codes.put(route, 201);
            answers.put(route, "{\"data\":{\"id\":\"" + theirs + "\"}}");
            answers.put("GET /api/v1/payouts/" + theirs + "/verify/", "{\"data\":{\"status\":\"SUCCESS\",\"net_amount\":\"2000.00\",\"currency\":\"XAF\"}}");
            assertEquals(PaymentProvider.State.SUCCEEDED, provider.transfer(id).state(), "found with the same request and key");
        }
        assertEquals(2, seen.stream().filter(call -> call.startsWith("POST ")).distinct().count(), "one withdrawal each, whatever was asked again");
        codes.put(route, 429);
        assertNull(provider.send(ours, 2000, "cm.mtn", "+237670000000", "x").reference(), "too many requests: refused before anything");
    }

    @Test void aLostWithdrawalIsNeverAFailure() throws Exception {
        codes.put("POST /api/v1/payouts/initialize/", 504);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.send(ours, 2000, "cm.mtn", "+237670000000", "x"));
        codes.put("POST /api/v1/payouts/initialize/", 409);
        assertEquals(PaymentProvider.State.PENDING, provider.transfer(ours).state(), "money may have left: finance reconciles");
    }

    @Test void notificationsMustBeSignedAndRecent() throws Exception {
        byte[] body = ("{\"event\":\"transaction.success\",\"data\":{\"id\":\"" + theirs + "\",\"reference\":\"TXN-2026-000456\"}}").getBytes(StandardCharsets.UTF_8);
        String ts = Long.toString(NOW.getEpochSecond());
        String good = sign(ts, body);
        assertTrue(provider.authentic(body, h -> switch (h) { case "X-Webhook-Signature" -> good; case "X-Webhook-Timestamp" -> ts; default -> null; }));
        assertEquals(Set.of(theirs), provider.references(body));
        String old = Long.toString(NOW.getEpochSecond() - 301);
        String oldSig = sign(old, body);
        assertFalse(provider.authentic(body, h -> "X-Webhook-Signature".equals(h) ? oldSig : "X-Webhook-Timestamp".equals(h) ? old : null), "replayed later");
        byte[] other = "{\"event\":\"transaction.success\",\"data\":{\"id\":\"x\"}}".getBytes(StandardCharsets.UTF_8);
        assertFalse(provider.authentic(other, h -> "X-Webhook-Signature".equals(h) ? good : "X-Webhook-Timestamp".equals(h) ? ts : null), "body changed");
        assertFalse(provider.authentic(body, h -> null));
        var unsigned = new SasPayProvider(base, KEY, null, EMAIL, Clock.fixed(NOW, ZoneOffset.UTC));
        assertFalse(unsigned.authentic(body, h -> "X-Webhook-Signature".equals(h) ? good : "X-Webhook-Timestamp".equals(h) ? ts : null));
    }

    private static String sign(String ts, byte[] body) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(SECRET.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        mac.update((ts + ".").getBytes(StandardCharsets.US_ASCII));
        return HexFormat.of().formatHex(mac.doFinal(body));
    }

    @Test void aTestKeyNeverReachesTheLiveAddress() {
        assertFalse(new SasPayProvider("sk_test_4f9a2c7e1b8d3a6f", null, EMAIL).live());
        assertTrue(new SasPayProvider("sk_live_4f9a2c7e1b8d3a6f", null, EMAIL).live());
        assertThrows(IllegalArgumentException.class, () -> new SasPayProvider(SasPayProvider.LIVE, "sk_test_4f9a2c7e1b8d3a6f", null, EMAIL, Clock.systemUTC()));
        assertThrows(IllegalArgumentException.class, () -> new SasPayProvider(SasPayProvider.SANDBOX, "sk_live_4f9a2c7e1b8d3a6f", null, EMAIL, Clock.systemUTC()));
        assertThrows(IllegalArgumentException.class, () -> new SasPayProvider("pk_4f9a2c7e1b8d3a6f", null, EMAIL));
        assertThrows(IllegalArgumentException.class, () -> new SasPayProvider("sk_test_4f9a2c7e1b8d3a6f", null, "not an email"));
        assertTrue(SasPayProvider.page("https://pay.saspay.me/checkout/abc"));
        assertFalse(SasPayProvider.page("https://saspay.me.evil.example/x"));
        assertEquals("SasPayProvider[REDACTED]", provider.toString());
    }

    /** The Cameroon wallet in XAF, read-only; other countries are ignored, an unusable answer is never a number. */
    @Test void balanceReadsTheCameroonWalletOnly() throws Exception {
        String route = "GET /api/v1/merchant-balances/";
        answers.put(route, "{\"success\":true,\"code\":200,\"data\":{\"count\":2,\"next\":null,\"previous\":null,\"results\":["
                + "{\"country\":\"SN\",\"currency\":\"XOF\",\"available_amount\":\"999999.00\",\"pending_amount\":\"0.00\",\"frozen_amount\":\"0.00\",\"is_frozen\":false},"
                + "{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"1450300.75\",\"pending_amount\":\"150000.00\",\"frozen_amount\":\"0.00\",\"is_frozen\":false}]}}");
        PaymentProvider.Balance balance = provider.balance();
        assertEquals(new PaymentProvider.Balance(1_450_300, 150_000, 0, false), balance, "fractions dropped, never rounded up");
        assertTrue(seen.getLast().startsWith(route + " auth=Bearer " + KEY), "the merchant key, a plain GET");
        answers.put(route, "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"0.00\","
                + "\"pending_amount\":\"0.00\",\"is_frozen\":true}]}}");
        assertEquals(new PaymentProvider.Balance(0, 0, 0, true), provider.balance(), "zero is a real balance; a frozen wallet says so");
        for (String bad : new String[] {
                "{\"data\":{\"results\":[{\"country\":\"SN\",\"currency\":\"XOF\",\"available_amount\":\"1.00\",\"pending_amount\":\"0\",\"is_frozen\":false}]}}",
                "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"-5.00\",\"pending_amount\":\"0\",\"is_frozen\":false}]}}",
                "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"1e9\",\"pending_amount\":\"0\",\"is_frozen\":false}]}}",
                "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"10.00\",\"pending_amount\":\"0\",\"is_frozen\":\"no\"}]}}",
                "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":\"10.00\",\"pending_amount\":\"0\",\"frozen_amount\":\"abc\",\"is_frozen\":false}]}}",
                "{\"data\":{\"results\":[{\"country\":\"CM\",\"currency\":\"XAF\",\"available_amount\":1E15,\"pending_amount\":\"0\",\"is_frozen\":false}]}}",
                "{\"data\":{}}" }) {
            answers.put(route, bad);
            assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.balance(), bad);
        }
        codes.put(route, 401);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.balance());
    }

    private static String side(String... tiers) {
        return "{\"available\":true,\"is_custom\":false,\"otp_required\":false,\"otp_instructions\":null,\"tiers\":[" + String.join(",", tiers) + "]}";
    }
    private static String tier(String min, String max, String percent, String fixed, String floor) {
        return "{\"min_amount\":" + min + ",\"max_amount\":" + max + ",\"currency\":\"XAF\",\"percent\":\"" + percent + "\",\"fixed\":\"" + fixed + "\",\"floor_amount\":" + floor
                + ",\"cap_amount\":null,\"fee_charge_mode\":\"ADD_ON\"}";
    }
    private static String network(String code, String payin, String payout) {
        return "{\"country_code\":\"CM\",\"country_name\":\"Cameroun\",\"currency\":\"XAF\",\"network_code\":\"" + code + "\",\"network_name\":\"x\",\"payin\":" + payin
                + ",\"payout\":" + payout + "}";
    }

    /** K108: the rates of its own price list, as its documentation describes it on 30 December 2026. */
    @Test void theRatesAreThoseOfTheTwoNetworksOfCameroon() throws Exception {
        String route = "GET /api/v1/pricing/my-rates/";
        String in = side(tier("\"0.00\"", "\"2000.00\"", "3.000", "0.00", "null"), tier("\"2000.01\"", "\"5000000.00\"", "3.000", "100.00", "null"));
        String out = side(tier("\"100.00\"", "null", "2.700", "100.00", "null")), dearer = side(tier("\"100.00\"", "null", "3.2004", "49.50", "\"0.00\""));
        String abroad = network("mtn_cm", side(), side()).replace("\"CM\"", "\"CI\"").replace("XAF", "XOF");
        String all = "[" + abroad + "," + network("mtn_cm", in, out) + "," + network("orange_cm", in, dearer) + "]";
        for (String body : new String[] { all, "{\"success\":true,\"data\":" + all + ",\"code\":200}", "{\"data\":{\"results\":" + all + "}}" }) {
            answers.put(route, body);
            assertEquals(ProviderRates.parse("3000+100>2000 3000+100>2000 2700+100 3201+50"), provider.rates(), body);
        }
        assertTrue(provider.givesRates() && provider.givesFees());
        assertTrue(provider.ratesExact());
        for (String several : new String[] { all.replaceFirst("\"cap_amount\":null", "\"cap_amount\":\"5000.00\""), all.replace("\"floor_amount\":\"0.00\"", "\"floor_amount\":\"50.00\"") }) {
            answers.put(route, several);
            provider.rates();
            assertFalse(provider.ratesExact(), several);
        }
        assertTrue(seen.getLast().startsWith(route + " auth=Bearer " + KEY + " key=null"), "a plain read");

        for (String bad : new String[] { "{}", "[]", "[" + network("mtn_cm", in, out) + "]", all.replace("orange_cm", "camtel_cm"), all.replace("\"2.700\"", "\"gratuit\""),
                all.replace("\"2.700\"", "\"-2.7\""), all.replace("\"2.700\"", "\"270\""), all.replace("\"100.00\",\"floor", "\"x\",\"floor"), all.replace(out, side()),
                all.replace(out, "null"), all.replace("\"min_amount\":\"2000.01\"", "\"min_amount\":\"9000\""), all.replace("\"currency\":\"XAF\",\"percent\":\"2.700", "\"currency\":\"EUR\",\"percent\":\"2.700") }) {
            answers.put(route, bad);
            assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.rates(), bad);
        }
        answers.put(route, all);
        codes.put(route, 403);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.rates());
    }

    /** « client_fee », seen in the list of the same provider: 220 F on 4 000 F. */
    @Test void eachOperationSaysWhatWasTaken() throws Exception {
        String route = "GET /api/v1/transactions/", row = "{\"id\":\"" + theirs + "\",\"flow_direction\":\"INBOUND\",\"debited_amount\":\"4000.00\",\"net_amount\":\"3780.00\","
                + "\"client_fee\":\"220.00\",\"currency\":\"XAF\",\"status\":\"SUCCESS\",\"created_at\":\"2026-11-22T09:58:11Z\"}";
        String[][] said = { { "\"220.00\"", "220" }, { "219.4", "220" }, { "\"0.00\"", "0" }, { "null", "null" }, { "\"beaucoup\"", "null" }, { "-5", "null" } };
        for (String[] one : said) {
            answers.put(route, "{\"next\":null,\"results\":[" + row.replace("\"220.00\"", one[0]) + "]}");
            assertEquals(one[1], String.valueOf(provider.operations(NOW.minusSeconds(60), NOW, null).operations().getFirst().feeXaf()), one[0]);
        }
    }

    /** The nightly comparison (founder, 16 December 2026): the whole list, and only the cursor of the next address. */
    @Test void theListGivesEachOperationAndTheCursorOfTheNextPage() throws Exception {
        String route = "GET /api/v1/transactions/";
        String in = "{\"id\":\"" + theirs + "\",\"reference\":\"TXN-1\",\"transaction_type\":\"PAIEMENT\",\"flow_direction\":\"INBOUND\",\"requested_amount\":\"5000.00\","
                + "\"debited_amount\":\"5000.00\",\"net_amount\":\"4825.00\",\"currency\":\"XAF\",\"status\":\"SUCCESS\",\"created_at\":\"2026-11-22T09:58:11Z\"}";
        String out = "{\"id\":\"" + ours + "\",\"transaction_type\":\"RETRAIT\",\"flow_direction\":\"OUTBOUND\",\"debited_amount\":\"1862.00\",\"net_amount\":\"1800.00\","
                + "\"currency\":\"XAF\",\"status\":\"CANCELLED\",\"created_at\":\"2026-11-22T11:20:03.123456+01:00\"}";
        answers.put(route, "{\"success\":true,\"code\":200,\"data\":{\"previous\":null,\"next\":\"https://evil.example/steal/?page_size=100&cursor=cD0yMDI2%2B%3D&x=1\",\"results\":["
                + in + "," + out + "]}}");
        Instant from = Instant.parse("2026-11-20T09:00:00Z"), to = Instant.parse("2026-11-23T09:00:00Z");
        var page = provider.operations(from, to, null);
        assertEquals(List.of(new PaymentProvider.Operation(theirs, true, PaymentProvider.State.SUCCEEDED, 5_000L, Instant.parse("2026-11-22T09:58:11Z")),
                new PaymentProvider.Operation(ours, false, PaymentProvider.State.FAILED, 1_800L, Instant.parse("2026-11-22T10:20:03.123456Z"))), page.operations());
        assertEquals("cD0yMDI2+=", page.next());
        assertEquals("page_size=100&created_at__gte=2026-11-20T09%3A00%3A00Z&created_at__lte=2026-11-23T09%3A00%3A00Z", queries.getLast());
        assertTrue(seen.getLast().startsWith(route + " auth=Bearer " + KEY + " key=null"), "a plain read");

        answers.put(route, "{\"next\":null,\"results\":[" + in.replace("XAF", "XOF") + "]}");
        var last = provider.operations(from, to, page.next());
        assertTrue(queries.getLast().endsWith("&cursor=cD0yMDI2%2B%3D"), "asked to SasPay itself, never to the address it gave");
        assertNull(last.next());
        assertNull(last.operations().getFirst().amountXaf(), "another currency is never francs CFA");

        // A word SasPay would add one day: this operation waits, the others are still compared.
        answers.put(route, "{\"next\":null,\"results\":[" + in.replace("SUCCESS", "ON_HOLD") + "," + out + "]}");
        assertEquals(List.of(PaymentProvider.State.PENDING, PaymentProvider.State.FAILED), provider.operations(from, to, null).operations().stream()
                .map(PaymentProvider.Operation::state).toList());

        for (String bad : new String[] { "{}", "{\"results\":{}}", "{\"next\":\"https://api.saspay.me/api/v1/transactions/\",\"results\":[]}", "{\"next\":7,\"results\":[]}",
                "{\"results\":[" + in.replace(theirs, "TXN-1") + "]}", "{\"results\":[" + in.replace("INBOUND", "SIDEWAYS") + "]}",
                "{\"results\":[" + in.replace("\"status\":\"SUCCESS\",", "") + "]}", "{\"results\":[" + in.replace("2026-11-22T09:58:11Z", "hier") + "]}" }) {
            answers.put(route, bad);
            assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.operations(from, to, null), bad);
        }
        codes.put(route, 403);
        assertThrows(PaymentProvider.ProviderUnavailable.class, () -> provider.operations(from, to, null));
    }
}
