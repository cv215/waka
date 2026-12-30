package com.waka.finance;

import com.waka.finance.PaymentProvider.ProviderUnavailable;
import java.io.IOException;
import java.io.InputStream;
import java.math.BigDecimal;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/** What every Mobile Money provider shares: one bounded JSON exchange, and the checks on amounts and labels. */
final class ProviderHttp {
    static final JsonMapper JSON = JsonMapper.builder().build();

    private ProviderHttp() { }

    /** An HTTP status and a JSON body; an empty or unreadable body becomes an empty object. */
    static final class Reply {
        final int status;
        final JsonNode body;
        Reply(int status, JsonNode body) { this.status = status; this.body = body; }
        boolean ok() { return status >= 200 && status < 300; }
    }

    /** No redirects: a provider's answer is only trusted from the address WAKA called. */
    static HttpClient client() {
        return HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    static HttpRequest.BodyPublisher json(Object body) {
        return HttpRequest.BodyPublishers.ofByteArray(JSON.writeValueAsBytes(body));
    }

    /**
     * Sends and reads at most {@code maxResponse} bytes. Any failure is an unknown outcome, named
     * {@code <name>_UNREACHABLE}, {@code <name>_INTERRUPTED} or {@code <name>_RESPONSE_TOO_LARGE}.
     */
    static Reply send(HttpClient http, HttpRequest request, int maxResponse, String name) throws ProviderUnavailable {
        try {
            HttpResponse<InputStream> response = http.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] raw;
            try (var in = response.body()) { raw = in.readNBytes(maxResponse + 1); }
            if (raw.length > maxResponse) throw new ProviderUnavailable(name + "_RESPONSE_TOO_LARGE");
            JsonNode json;
            try { json = raw.length == 0 ? JSON.createObjectNode() : JSON.readTree(raw); }
            catch (JacksonException unreadable) { json = JSON.createObjectNode(); }
            return new Reply(response.statusCode(), json);
        } catch (IOException error) {
            throw new ProviderUnavailable(name + "_UNREACHABLE");
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new ProviderUnavailable(name + "_INTERRUPTED");
        }
    }

    /** Why a provider refused: its short code (« unknown » without one) and its sentence, both safe for a log line. */
    record Refusal(String code, String detail) { }

    /**
     * Reads {error: {code, message}}, {code, message}, {detail}, or a refusal field by field ({error: {recipient: [...]}},
     * « invalid:recipient »). Only names the provider chose are kept, never a value WAKA sent.
     */
    static Refusal refusal(Reply reply) {
        JsonNode error = reply.body.path("error");
        String code = code(error.path("code")), detail = null;
        if (code == null) code = code(reply.body.path("code"));
        if (code == null) code = code(error);
        for (JsonNode text : new JsonNode[] { error.path("message"), reply.body.path("message"), error.path("detail"), reply.body.path("detail"), error }) {
            if (text.isString()) { detail = text.asString(); break; }
        }
        if (code == null) {
            JsonNode fields = error.isObject() ? error : reply.body.path("errors");
            var names = new java.util.TreeSet<String>();
            for (String name : fields.propertyNames()) {
                if (name.matches("[a-z][a-z_]{1,30}") && !java.util.Set.of("code", "message", "detail").contains(name)) names.add(name);
            }
            if (!names.isEmpty()) code = "invalid:" + String.join("+", names.stream().limit(6).toList());
        }
        return new Refusal(code == null ? "unknown" : code, cleaned(detail));
    }

    private static String code(JsonNode node) {
        // A few figures at most (« E1001 »): a phone number is never a code.
        return node.isString() && node.asString().matches("(?!.*[0-9]{5})[A-Za-z][A-Za-z0-9_.-]{2,63}") ? node.asString() : null;
    }

    /** The words a provider's sentence may write with a capital; any other capitalised word may be somebody's name. */
    private static final java.util.Set<String> CAPITALISED = java.util.Set.of("le", "la", "les", "un", "une", "ce", "cette", "votre", "aucun",
            "aucune", "solde", "montant", "numéro", "compte", "retrait", "paiement", "opérateur", "réseau", "adresse", "clé", "accès", "échec",
            "the", "this", "your", "no", "not", "an", "a", "invalid", "insufficient", "unknown", "unsupported", "missing", "forbidden",
            "unauthorized", "balance", "amount", "number", "phone", "recipient", "customer", "account", "wallet", "merchant", "payout", "payouts",
            "payment", "withdrawal", "transaction", "request", "method", "operator", "network", "country", "currency", "address", "access",
            "permission", "authentication", "key", "ip", "api", "mtn", "orange", "momo", "xaf", "cm", "cameroon", "cameroun", "saspay", "kyc", "kyb");

    /** One line of at most 160 characters where a word with a figure, an @, a key's length or a name's capital becomes #. */
    static String cleaned(String text) {
        if (text == null) return "";
        StringBuilder line = new StringBuilder();
        for (String word : text.strip().split("[\\s\\p{Cntrl}]+")) {
            if (word.isEmpty()) continue;
            boolean safe = word.length() <= 30 && word.matches("[\\p{L}'’«».,:;!?()_/-]+")
                    && (word.equals(word.toLowerCase(java.util.Locale.ROOT))
                            || CAPITALISED.contains(word.replaceAll("[^\\p{L}]", "").toLowerCase(java.util.Locale.ROOT)));
            if (!line.isEmpty()) line.append(' ');
            line.append(safe ? word : "#");
        }
        return line.length() <= 160 ? line.toString() : line.substring(0, 160);
    }

    /** Whole francs written as 100, "100" or "100.00"; zero, a decimal or anything else is not trusted (null). */
    static Long wholeXaf(JsonNode amount) {
        try {
            BigDecimal value = amount.isNumber() ? amount.decimalValue()
                    : amount.isString() && amount.asString().matches("[0-9]{1,12}(\\.[0-9]{1,2})?") ? new BigDecimal(amount.asString()) : null;
            if (value == null || value.signum() <= 0) return null;
            return value.stripTrailingZeros().scale() <= 0 ? value.longValueExact() : null;
        } catch (ArithmeticException notWhole) {
            return null;
        }
    }

    static long positive(long amountXaf, String name) {
        if (amountXaf <= 0) throw new IllegalArgumentException(name + "_AMOUNT");
        return amountXaf;
    }

    /** A label for the provider: no control characters, at most {@code max} characters, "Ouimoon" when empty. */
    static String label(String description, int max) {
        String clean = description == null ? "Ouimoon" : description.replaceAll("[\\p{Cntrl}]", " ").strip();
        return clean.isEmpty() ? "Ouimoon" : clean.substring(0, Math.min(clean.length(), max));
    }
}
