package com.waka.finance;

import com.waka.finance.ProviderHttp.Reply;
import com.waka.operations.infrastructure.OperationalEvents;
import java.net.URI;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.format.DateTimeParseException;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.UnaryOperator;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;

/**
 * SasPay (founder, 23 November 2026). Contract read on 23 November 2026 at docs.saspay.me (introduction, payments,
 * payouts, webhooks, reference/formats, sandbox):
 * <ul>
 *   <li>One secret key, {@code Authorization: Bearer sk_live_...} on api.saspay.me or {@code sk_test_...} on
 *   sandbox-api.saspay.me. The environment is set by the address, not the key: WAKA refuses any other pairing,
 *   because a test key on the live address would move real money.</li>
 *   <li>{@code POST /payments/softpay/} {amount "5000.00", currency, country, network mtn_cm or orange_cm, customer}
 *   gives {id, status, checkout_url}: a push to the phone, or a SasPay page when checkout_url is not empty (Orange
 *   Money). {@code GET /payments/{id}/verify/}: status PENDING, SUCCESS or FAILED, amounts as decimal strings.</li>
 *   <li>{@code POST /payouts/initialize/} {amount, currency, country, method, recipient.msisdn, customer};
 *   {@code GET /payouts/{id}/verify/}. The server address must be declared in the SasPay account.</li>
 *   <li>{@code Idempotency-Key}: the same key with the same body returns the first answer and creates nothing. WAKA's
 *   id is the key, so a request whose answer was lost is sent again unchanged, never as a new one.</li>
 *   <li>Notifications: {@code X-Webhook-Signature} = hex HMAC-SHA256 of "{X-Webhook-Timestamp}.{raw body}" with the
 *   endpoint's signing secret, refused beyond 5 minutes. A notification is only a reason to look again.</li>
 * </ul>
 * Fees: WAKA asks SasPay to take its fee from WAKA's side ({@code fee_charge_mode}), so the payer pays exactly the price.
 * If the account does not allow that choice and the payer is charged more, the payment goes to review, never credited.
 * Never assembled by default; the key, secret and contact address come from the environment, never from Git.
 */
public final class SasPayProvider implements PaymentProvider {
    public static final URI LIVE = URI.create("https://api.saspay.me/api/v1/");
    public static final URI SANDBOX = URI.create("https://sandbox-api.saspay.me/api/v1/");
    private static final int MAX_RESPONSE = 262144, MAX_RATES = 1_048_576;
    private static final String UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
    private static final long SIGNATURE_WINDOW_SECONDS = 300;
    private static final Set<String> WORDS = Set.of("SUCCESS", "FAILED", "CANCELLED", "PENDING");
    private static final Pattern CURSOR = Pattern.compile("[?&]cursor=([^&#]{1,600})");

    private final HttpClient http = ProviderHttp.client();
    private final URI base;
    private final String key;
    private final byte[] signingSecret;
    private final String email;
    private final Clock clock;
    /** WAKA id -> exact request whose answer was lost, sent again with the same Idempotency-Key. */
    private final Map<String, Map<String, Object>> lostAnswers = new ConcurrentHashMap<>();
    /** WAKA id -> SasPay id found by sending a lost request again. */
    private final Map<String, String> found = new ConcurrentHashMap<>();
    /** WAKA id -> the page of a payment found that way, for a payer who has not been given it yet. */
    private final Map<String, String> pages = new ConcurrentHashMap<>();

    /**
     * @param key           sk_live_... (real money) or sk_test_... (sandbox, no money)
     * @param signingSecret the notification endpoint's signing secret, or null when this server receives none
     * @param email         contact address SasPay requires on every payment (WAKA does not collect customers' e-mails)
     */
    public SasPayProvider(String key, String signingSecret, String email) {
        this(key != null && key.startsWith("sk_live_") ? LIVE : SANDBOX, key, signingSecret, email, Clock.systemUTC());
    }

    // Bounded test seam: the two real addresses, or a local http server on 127.0.0.1 (with a test key).
    SasPayProvider(URI base, String key, String signingSecret, String email, Clock clock) {
        boolean local = base != null && "http".equals(base.getScheme()) && "127.0.0.1".equals(base.getHost()) && base.getPort() > 0;
        boolean paired = key != null && (LIVE.equals(base) ? key.startsWith("sk_live_") : (SANDBOX.equals(base) || local) && key.startsWith("sk_test_"));
        if (base == null || !(LIVE.equals(base) || SANDBOX.equals(base) || local) || !paired || !key.matches("sk_(live|test)_[!-~]{8,300}")
                || (signingSecret != null && (signingSecret.length() < 8 || signingSecret.length() > 300))
                || email == null || !email.matches("[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}\\.[A-Za-z]{2,24}") || clock == null) {
            throw new IllegalArgumentException("SASPAY_CONFIGURATION");
        }
        this.base = base;
        this.key = key;
        this.signingSecret = signingSecret == null ? null : signingSecret.getBytes(StandardCharsets.UTF_8);
        this.email = email;
        this.clock = clock;
    }

    /** Whether this provider moves real money. */
    public boolean live() { return LIVE.equals(base); }

    @Override public String name() { return "saspay"; }

    @Override
    public Started collect(String reference, long amountXaf, String channel, String phone, String description) throws ProviderUnavailable {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("amount", decimal(amountXaf));
        body.put("currency", "XAF");
        body.put("country", "CM");
        body.put("network", network(channel));
        body.put("customer", customer(phone));
        body.put("description", ProviderHttp.label(description, 100));
        body.put("fee_charge_mode", "DEDUCTED");
        body.put("metadata", Map.of("wakaPayment", ours(reference)));
        try {
            return start("payments/softpay/", reference, body);
        } catch (ProviderUnavailable lost) {
            // 15 December 2026: only this answer carries the page where an Orange Money payer confirms. The exact same
            // request with the same key gives SasPay's first answer again and creates nothing, so it is asked for once
            // more now; after that (SasPay still busy with the first: 409) the payment waits and is looked up. MTN asks
            // on the phone: nothing is missing, nothing is sent again.
            if (!"cm.orange".equals(channel) || Thread.currentThread().isInterrupted()) throw lost;
            Reply again = post("payments/softpay/", reference, body);
            Started found = again.ok() ? started(data(again)) : null;
            if (found == null) throw lost;
            lostAnswers.remove(reference);
            return found;
        }
    }

    @Override public Status payment(String reference) throws ProviderUnavailable { return lookup(reference, "payments/softpay/", "payments/"); }

    @Override public String foundPage(String reference) { return reference == null ? null : pages.get(reference); }

    @Override public String foundReference(String reference) { return reference == null ? null : found.get(reference); }

    @Override
    public Started send(String reference, long amountXaf, String channel, String phone, String description) throws ProviderUnavailable {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("amount", decimal(amountXaf));
        body.put("currency", "XAF");
        body.put("country", "CM");
        body.put("method", network(channel));
        body.put("recipient", Map.of("msisdn", national(phone)));
        body.put("customer", customer(phone));
        body.put("description", ProviderHttp.label(description, 100));
        // The recipient receives the full amount; SasPay's fee is taken from WAKA's balance.
        body.put("fee_charge_mode", "ADD_ON");
        body.put("metadata", Map.of("wakaWithdrawal", ours(reference)));
        return start("payouts/initialize/", reference, body);
    }

    @Override public Status transfer(String reference) throws ProviderUnavailable { return lookup(reference, "payouts/initialize/", "payouts/"); }

    @Override
    public boolean authentic(byte[] body, UnaryOperator<String> header) {
        if (body == null || signingSecret == null || header == null) return false;
        String signature = header.apply("X-Webhook-Signature"), timestamp = header.apply("X-Webhook-Timestamp");
        if (signature == null || timestamp == null || !timestamp.matches("[0-9]{1,12}") || !signature.matches("[0-9a-fA-F]{64}")) return false;
        if (Math.abs(clock.instant().getEpochSecond() - Long.parseLong(timestamp)) > SIGNATURE_WINDOW_SECONDS) return false;
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(signingSecret, "HmacSHA256"));
            mac.update((timestamp + ".").getBytes(StandardCharsets.US_ASCII));
            return MessageDigest.isEqual(mac.doFinal(body), HexFormat.of().parseHex(signature.toLowerCase(java.util.Locale.ROOT)));
        } catch (GeneralSecurityException | IllegalArgumentException invalid) {
            return false;
        }
    }

    /** A notification names SasPay's transaction id; it is only a hint to look the status up again. */
    @Override
    public Set<String> references(byte[] body) {
        Set<String> names = new LinkedHashSet<>();
        try {
            JsonNode id = ProviderHttp.JSON.readTree(body).path("data").path("id");
            if (id.isString() && id.asString().matches(UUID)) names.add(id.asString());
        } catch (JacksonException unreadable) {
            // An unreadable body mentions nothing.
        }
        return names;
    }

    // ---- Requests ----

    /** A 4xx at the first attempt (unknown network, bad number, no route...) created nothing, except the two that do not say so. */
    private Started start(String path, String reference, Map<String, Object> body) throws ProviderUnavailable {
        Reply reply;
        try {
            reply = post(path, reference, body);
        } catch (ProviderUnavailable lost) {
            lostAnswers.put(reference, body);
            throw lost;
        }
        if (reply.status >= 400 && reply.status < 500) {
            // 15 December 2026: a real withdrawal was refused and nothing said why. The reason is written down.
            var refusal = ProviderHttp.refusal(reply);
            OperationalEvents.providerRefused(path.startsWith("payouts/") ? "payout" : "payment", reply.status, refusal.code(), refusal.detail());
            if (reply.status == 408 || reply.status == 409) {
                // Too slow, or still busy with this very request: it may be created, so nothing is given back yet.
                lostAnswers.put(reference, body);
                throw new ProviderUnavailable("SASPAY_UNDECIDED");
            }
            return Started.refused(refusal.code());
        }
        Started started = reply.ok() ? started(data(reply)) : null;
        if (started == null) {
            lostAnswers.put(reference, body);
            throw new ProviderUnavailable("SASPAY_START");
        }
        return started;
    }

    /** SasPay's id and page, or null when the answer names no transaction. */
    private static Started started(JsonNode data) {
        JsonNode id = data.path("id"), page = data.path("checkout_url");
        if (!id.isString() || !id.asString().matches(UUID)) return null;
        String checkout = page.isString() && !page.asString().isBlank() ? page.asString() : null;
        if (checkout == null || page(checkout)) return new Started(id.asString(), checkout);
        // A page outside saspay.me is never handed to the app; the payment then simply stays pending and is looked up.
        // The payer cannot confirm without it, so its host (never its path, which opens the payment) is written down.
        OperationalEvents.paymentPageRefused(host(checkout), checkout.length());
        return new Started(id.asString());
    }

    /** The host of a refused page, safe for a log line. */
    static String host(String url) {
        try {
            String host = URI.create(url).getHost();
            return host != null && host.matches("[A-Za-z0-9.-]{1,253}") ? host : "unreadable";
        } catch (IllegalArgumentException invalid) {
            return "unreadable";
        }
    }

    /** Only SasPay's own https pages are handed to the app. */
    static boolean page(String url) {
        return url != null && url.length() <= 300 && url.matches("https://([a-z0-9-]+\\.)*saspay\\.me/[!-~&&[^\\s]]*");
    }

    /**
     * By SasPay's id. WAKA's own id means the creation answer was lost: the exact same request is sent again with the
     * same Idempotency-Key, which SasPay documents as returning the first answer, and the id found is remembered. If
     * that request is refused, or this server restarted in between, the item stays PENDING and finance reconciles it
     * in the SasPay dashboard. Unknown is never a failure.
     */
    private Status lookup(String reference, String createPath, String verifyPrefix) throws ProviderUnavailable {
        if (reference == null || !reference.matches(UUID)) throw new IllegalArgumentException("SASPAY_REFERENCE");
        String saspay = found.get(reference);
        if (saspay == null) {
            Map<String, Object> lost = lostAnswers.get(reference);
            if (lost != null) {
                Reply again = post(createPath, reference, lost);
                Started first = again.ok() ? started(data(again)) : null;
                if (first == null) return new Status(State.PENDING, null, null);
                saspay = first.reference();
                if (first.checkoutUrl() != null) pages.put(reference, first.checkoutUrl());
                found.put(reference, saspay);
                lostAnswers.remove(reference);
            } else {
                saspay = reference;
            }
        }
        Reply one = get(verifyPrefix + saspay + "/verify/");
        if (one.status == 404) return new Status(State.PENDING, null, null);
        if (!one.ok()) throw new ProviderUnavailable("SASPAY_STATUS");
        return status(data(one), "payouts/".equals(verifyPrefix));
    }

    /**
     * For a payment the amount reported is what the payer was charged ({@code debited_amount}); for a withdrawal, what
     * the recipient received ({@code net_amount}). Anything that is not whole francs is not trusted.
     */
    static Status status(JsonNode tx, boolean payout) throws ProviderUnavailable {
        JsonNode word = tx.path("status");
        if (!word.isString()) throw new ProviderUnavailable("SASPAY_STATUS_MISSING");
        State state = switch (word.asString()) {
            case "SUCCESS" -> State.SUCCEEDED;
            case "FAILED", "CANCELLED" -> State.FAILED;
            case "PENDING" -> State.PENDING;
            default -> throw new ProviderUnavailable("SASPAY_STATUS_UNKNOWN");
        };
        String currency = tx.path("currency").isString() ? tx.path("currency").asString() : null;
        return new Status(state, ProviderHttp.wholeXaf(tx.path(payout ? "net_amount" : "debited_amount")), currency);
    }

    /**
     * {@code GET merchant-balances/}: one wallet per country; WAKA's is Cameroon in XAF (read on 3 December 2026:
     * available_amount, pending_amount, frozen_amount as decimal strings, is_frozen). SasPay gives no transaction limit.
     */
    @Override public Balance balance() throws ProviderUnavailable {
        Reply reply = get("merchant-balances/?page_size=100");
        if (!reply.ok()) throw new ProviderUnavailable("SASPAY_BALANCE");
        JsonNode rows = data(reply).path("results");
        if (!rows.isArray()) throw new ProviderUnavailable("SASPAY_BALANCE_SHAPE");
        for (JsonNode row : rows) {
            if (!"CM".equals(text(row, "country")) || !"XAF".equals(text(row, "currency"))) continue;
            JsonNode frozenField = row.path("frozen_amount");
            Long available = francs(row.path("available_amount")), pending = francs(row.path("pending_amount")),
                    frozen = frozenField.isMissingNode() || frozenField.isNull() ? Long.valueOf(0) : francs(frozenField);
            JsonNode blocked = row.path("is_frozen");
            if (available == null || pending == null || frozen == null || !blocked.isBoolean()) throw new ProviderUnavailable("SASPAY_BALANCE_SHAPE");
            return new Balance(available, pending, frozen, blocked.asBoolean());
        }
        throw new ProviderUnavailable("SASPAY_BALANCE_MISSING");
    }

    /**
     * {@code GET transactions/} (read on 16 December 2026): payments and payouts together, newest first, by cursor. Only the
     * cursor of the {@code next} address is used, never the address itself. A row that cannot be read stops everything: a
     * comparison made on half a list would say nothing.
     */
    @Override public Operations operations(Instant from, Instant to, String cursor) throws ProviderUnavailable {
        Reply reply = get("transactions/?page_size=100&created_at__gte=" + query(from.truncatedTo(ChronoUnit.SECONDS).toString())
                + "&created_at__lte=" + query(to.truncatedTo(ChronoUnit.SECONDS).toString()) + (cursor == null ? "" : "&cursor=" + query(cursor)));
        if (!reply.ok()) throw new ProviderUnavailable("SASPAY_LIST");
        JsonNode page = data(reply), rows = page.path("results");
        if (!rows.isArray()) throw new ProviderUnavailable("SASPAY_LIST_SHAPE");
        var operations = new ArrayList<Operation>();
        for (JsonNode row : rows) {
            String id = text(row, "id"), flow = text(row, "flow_direction"), created = text(row, "created_at");
            if (id == null || !id.matches(UUID) || flow == null || !flow.matches("INBOUND|OUTBOUND") || created == null) throw new ProviderUnavailable("SASPAY_LIST_SHAPE");
            boolean incoming = "INBOUND".equals(flow);
            if (text(row, "status") == null) throw new ProviderUnavailable("SASPAY_LIST_SHAPE");
            // A word SasPay adds one day speaks of one operation, never of the whole comparison: it waits, as a pending one.
            Status status = WORDS.contains(text(row, "status")) ? status(row, !incoming) : new Status(State.PENDING, null, null);
            try {
                operations.add(new Operation(id, incoming, status.state(), "XAF".equals(status.currency()) ? status.amountXaf() : null,
                        OffsetDateTime.parse(created).toInstant(), "XAF".equals(status.currency()) ? up(row.path("client_fee")) : null));
            } catch (DateTimeParseException unreadable) { throw new ProviderUnavailable("SASPAY_LIST_SHAPE"); }
        }
        JsonNode next = page.path("next");
        if (next.isMissingNode() || next.isNull() || next.isString() && next.asString().isEmpty()) return new Operations(operations, null);
        Matcher following = CURSOR.matcher(next.isString() ? next.asString() : "");
        if (!following.find()) throw new ProviderUnavailable("SASPAY_LIST_SHAPE");
        try { return new Operations(operations, URLDecoder.decode(following.group(1), StandardCharsets.UTF_8)); }
        catch (IllegalArgumentException unreadable) { throw new ProviderUnavailable("SASPAY_LIST_SHAPE"); }
    }
    @Override public boolean givesRates() { return true; }
    @Override public boolean givesFees() { return true; }
    private volatile boolean ratesExact;
    @Override public boolean ratesExact() { return ratesExact; }

    /**
     * {@code GET pricing/my-rates/} (its documentation, 30 December 2026): the rates of Ouimoon's own account, one row by
     * country and network, each with its tiers. Only the two networks of Cameroon in francs CFA are read; a tier that cannot be
     * read makes the whole reading unusable, never a rate guessed by half.
     */
    @Override public ProviderRates rates() throws ProviderUnavailable {
        Reply reply = ProviderHttp.send(http, request("pricing/my-rates/").GET().build(), MAX_RATES, "SASPAY");
        if (!reply.ok()) throw new ProviderUnavailable("SASPAY_RATES");
        JsonNode rows = reply.body.isArray() ? reply.body : reply.body.path("data");
        if (!rows.isArray()) rows = rows.path("results");
        if (!rows.isArray()) throw new ProviderUnavailable("SASPAY_RATES_SHAPE");
        JsonNode mtn = null, orange = null;
        for (JsonNode row : rows) {
            if (!"CM".equals(text(row, "country_code")) || !"XAF".equals(text(row, "currency"))) continue;
            String network = text(row, "network_code");
            if (network("cm.mtn").equals(network)) mtn = row;
            if (network("cm.orange").equals(network)) orange = row;
        }
        if (mtn == null || orange == null) throw new ProviderUnavailable("SASPAY_RATES_MISSING");
        var in = java.util.List.of(tiers(mtn.path("payin")), tiers(orange.path("payin")));
        var out = java.util.List.of(tiers(mtn.path("payout")), tiers(orange.path("payout")));
        ProviderRates.In mtnIn = ProviderRates.in(in.getFirst()), orangeIn = ProviderRates.in(in.getLast());
        ProviderRates.Out mtnOut = ProviderRates.out(out.getFirst()), orangeOut = ProviderRates.out(out.getLast());
        if (mtnIn == null || orangeIn == null || mtnOut == null || orangeOut == null) throw new ProviderUnavailable("SASPAY_RATES_SHAPE");
        ratesExact = in.stream().allMatch(ProviderRates::exactIn) && out.stream().allMatch(ProviderRates::exactOut);
        return new ProviderRates(mtnIn, orangeIn, mtnOut, orangeOut);
    }
    private static java.util.List<ProviderRates.Tier> tiers(JsonNode side) throws ProviderUnavailable {
        var tiers = new ArrayList<ProviderRates.Tier>();
        for (JsonNode row : side.path("tiers")) {
            JsonNode last = row.path("max_amount"), least = row.path("floor_amount");
            Long min = up(row.path("min_amount")), max = none(last) ? Long.valueOf(Long.MAX_VALUE / 2) : francs(last), fixed = up(row.path("fixed")),
                    floor = none(least) ? Long.valueOf(0) : up(least);
            Integer rate = thousandths(row.path("percent"));
            JsonNode currency = row.path("currency");
            if (min == null || max == null || max < min || fixed == null || floor == null || rate == null || fixed > 999_999 || floor > 999_999
                    || !none(currency) && !"XAF".equals(text(row, "currency"))) throw new ProviderUnavailable("SASPAY_RATES_SHAPE");
            tiers.add(new ProviderRates.Tier(min, max, rate, fixed.intValue(), floor.intValue(), !none(row.path("cap_amount"))));
        }
        return tiers;
    }
    private static boolean none(JsonNode node) { return node.isMissingNode() || node.isNull(); }
    /** "2.700" is 2 700 thousandths of a percent, a finer figure is rounded up; null over 100 % or when it is not a figure. */
    private static Integer thousandths(JsonNode percent) {
        String written = percent.isNumber() ? percent.decimalValue().toPlainString() : percent.isString() ? percent.asString() : "";
        if (!written.matches("[0-9]{1,3}(\\.[0-9]{1,8})?")) return null;
        var value = new java.math.BigDecimal(written);
        return value.compareTo(java.math.BigDecimal.valueOf(100)) > 0 ? null : value.movePointRight(3).setScale(0, java.math.RoundingMode.UP).intValueExact();
    }
    /** As {@link #francs}, a fraction of a franc counted as a whole one: a cost is never understated. */
    private static Long up(JsonNode amount) {
        Long whole = francs(amount);
        if (whole == null) return null;
        var value = amount.isNumber() ? amount.decimalValue() : new java.math.BigDecimal(amount.asString());
        return value.stripTrailingZeros().scale() > 0 ? whole + 1 : whole;
    }

    private static String query(String value) { return URLEncoder.encode(value, StandardCharsets.UTF_8); }
    private static String text(JsonNode row, String field) { return row.path(field).isString() ? row.path(field).asString() : null; }
    /** "1450300.00" or a number, zero allowed; the fraction is dropped (francs have none). Anything else: null. */
    static Long francs(JsonNode amount) {
        java.math.BigDecimal value = amount.isNumber() ? amount.decimalValue()
                : amount.isString() && amount.asString().matches("[0-9]{1,13}(\\.[0-9]{1,6})?") ? new java.math.BigDecimal(amount.asString()) : null;
        if (value == null || value.scale() > 6 || value.precision() - value.scale() > 13) return null;
        if (value.signum() < 0 || value.compareTo(java.math.BigDecimal.valueOf(1_000_000_000_000L)) >= 0) return null;
        return value.setScale(0, java.math.RoundingMode.DOWN).longValueExact();
    }

    /** SasPay wraps answers in {success, data, code}; some examples show the fields at the top. */
    private static JsonNode data(Reply reply) {
        JsonNode data = reply.body.path("data");
        return data.isObject() ? data : reply.body;
    }

    private Reply post(String path, String reference, Map<String, Object> body) throws ProviderUnavailable {
        HttpRequest request = request(path).header("Content-Type", "application/json").header("Idempotency-Key", ours(reference))
                .POST(ProviderHttp.json(body)).build();
        return ProviderHttp.send(http, request, MAX_RESPONSE, "SASPAY");
    }

    private Reply get(String path) throws ProviderUnavailable {
        return ProviderHttp.send(http, request(path).GET().build(), MAX_RESPONSE, "SASPAY");
    }

    private HttpRequest.Builder request(String path) {
        return HttpRequest.newBuilder(base.resolve(path)).timeout(Duration.ofSeconds(20))
                .header("Accept", "application/json").header("Authorization", "Bearer " + key);
    }

    private Map<String, Object> customer(String phone) {
        Map<String, Object> customer = new LinkedHashMap<>();
        customer.put("email", email);
        customer.put("first_name", "Client");
        customer.put("last_name", "Ouimoon");
        customer.put("phone", international(phone));
        return customer;
    }

    private static String network(String channel) {
        return switch (channel == null ? "" : channel) {
            case "cm.mtn" -> "mtn_cm";
            case "cm.orange" -> "orange_cm";
            default -> throw new IllegalArgumentException("SASPAY_CHANNEL");
        };
    }

    private static String decimal(long amountXaf) { return ProviderHttp.positive(amountXaf, "SASPAY") + ".00"; }

    private static String ours(String reference) {
        if (reference == null || !reference.matches(UUID)) throw new IllegalArgumentException("SASPAY_REFERENCE");
        return reference;
    }

    private static String international(String phone) {
        if (phone == null || !phone.matches("\\+2376[0-9]{8}")) throw new IllegalArgumentException("SASPAY_PHONE");
        return phone;
    }

    /** The payout examples use the nine national digits (677889900). */
    private static String national(String phone) { return international(phone).substring(4); }

    @Override public String toString() { return "SasPayProvider[REDACTED]"; }
}
