package com.waka.identity.google;

import java.io.IOException;
import java.io.InputStream;
import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.RSAPublicKeySpec;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Checks a Google sign-in ID token (Google Identity, OpenID Connect) without any third-party library:
 * <ul>
 *   <li>signature RS256 by one of Google's published keys (https://www.googleapis.com/oauth2/v3/certs, cached as long as
 *   Google says, refetched at most once a minute for an unknown key);</li>
 *   <li>issuer accounts.google.com, audience one of Ouimoon's own OAuth client ids, not expired, issued recently.</li>
 * </ul>
 * Only Google's stable account number ("sub") is returned; the e-mail address is never read or kept.
 */
public final class GoogleIdTokenVerifier {
    public static final URI CERTS = URI.create("https://www.googleapis.com/oauth2/v3/certs");
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final Set<String> ISSUERS = Set.of("accounts.google.com", "https://accounts.google.com");
    private static final Duration SKEW = Duration.ofMinutes(2);
    private static final Pattern MAX_AGE = Pattern.compile("max-age=(\\d{1,7})");
    private static final int MAX_TOKEN = 4096, MAX_CERTS = 65536;

    /** A verified Google sign-in. */
    public record Identity(String subject, Instant expiresAt, String verifiedEmail) {
        public Identity(String subject, Instant expiresAt) { this(subject, expiresAt, null); }
        @Override public String toString() { return "GoogleIdentity[REDACTED]"; }
    }

    public static final class Failure extends Exception {
        /** INVALID: refuse the sign-in. UNAVAILABLE: Google's keys could not be read, try again later. */
        public enum Code { INVALID, UNAVAILABLE }
        private final Code code;
        Failure(Code code) { super(code.name(), null, false, false); this.code = code; }
        public Code code() { return code; }
    }

    private final Set<String> audiences;
    private final URI certs;
    private final Clock clock;
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
    private volatile Map<String, PublicKey> keys = Map.of();
    private volatile Instant keysUntil = Instant.EPOCH;
    private volatile Instant lastFetch = Instant.EPOCH;
    private volatile Instant lastFailure = Instant.EPOCH;

    /** @param clientIds Ouimoon's OAuth client ids (web and Android), from the Google Cloud console; not secret. */
    public GoogleIdTokenVerifier(Collection<String> clientIds) { this(CERTS, clientIds, Clock.systemUTC()); }

    // Bounded test seam: Google's address, or a local http server on 127.0.0.1.
    GoogleIdTokenVerifier(URI certs, Collection<String> clientIds, Clock clock) {
        boolean local = certs != null && "http".equals(certs.getScheme()) && "127.0.0.1".equals(certs.getHost()) && certs.getPort() > 0;
        if (certs == null || !(CERTS.equals(certs) || local) || clientIds == null || clientIds.isEmpty() || clock == null
                || !clientIds.stream().allMatch(id -> id != null && id.matches("[0-9]{6,20}-[a-z0-9]{10,64}\\.apps\\.googleusercontent\\.com"))) {
            throw new IllegalArgumentException("GOOGLE_SIGN_IN_CONFIGURATION");
        }
        this.audiences = Set.copyOf(clientIds);
        this.certs = certs;
        this.clock = clock;
    }

    public Identity verify(String idToken) throws Failure {
        if (idToken == null || idToken.length() > MAX_TOKEN) throw new Failure(Failure.Code.INVALID);
        String[] parts = idToken.split("\\.", -1);
        if (parts.length != 3) throw new Failure(Failure.Code.INVALID);
        JsonNode header = decode(parts[0]), claims = decode(parts[1]);
        if (!"RS256".equals(header.path("alg").asString("")) || !header.path("kid").isString()) throw new Failure(Failure.Code.INVALID);
        PublicKey key = key(header.path("kid").asString());
        try {
            Signature rsa = Signature.getInstance("SHA256withRSA");
            rsa.initVerify(key);
            rsa.update((parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII));
            if (!rsa.verify(Base64.getUrlDecoder().decode(parts[2]))) throw new Failure(Failure.Code.INVALID);
        } catch (IllegalArgumentException | GeneralSecurityException invalid) {
            throw new Failure(Failure.Code.INVALID);
        }
        Instant now = clock.instant();
        JsonNode aud = claims.path("aud"), exp = claims.path("exp"), iat = claims.path("iat"), sub = claims.path("sub");
        if (!ISSUERS.contains(claims.path("iss").asString("")) || !aud.isString() || !audiences.contains(aud.asString())
                || !exp.isIntegralNumber() || !iat.isIntegralNumber() || !sub.isString() || !sub.asString().matches("[0-9]{1,255}")) {
            throw new Failure(Failure.Code.INVALID);
        }
        Instant expires = Instant.ofEpochSecond(exp.asLong()), issued = Instant.ofEpochSecond(iat.asLong());
        if (!now.isBefore(expires.plus(SKEW)) || issued.isAfter(now.plus(SKEW)) || issued.isBefore(now.minus(Duration.ofHours(2)))) {
            throw new Failure(Failure.Code.INVALID);
        }
        // K41: the address only when Google says it is verified (a boolean, or the string "true" in older tokens).
        JsonNode email = claims.path("email"), verified = claims.path("email_verified");
        boolean confirmed = verified.isBoolean() ? verified.asBoolean() : "true".equals(verified.asString(""));
        String address = confirmed && email.isString() && email.asString().length() <= 254 ? email.asString() : null;
        return new Identity(sub.asString(), expires.plus(SKEW), address);
    }

    private static JsonNode decode(String part) throws Failure {
        try {
            JsonNode node = JSON.readTree(Base64.getUrlDecoder().decode(part));
            if (!node.isObject()) throw new Failure(Failure.Code.INVALID);
            return node;
        } catch (IllegalArgumentException | JacksonException invalid) {
            throw new Failure(Failure.Code.INVALID);
        }
    }

    private PublicKey key(String kid) throws Failure {
        Instant now = clock.instant();
        PublicKey known = now.isBefore(keysUntil) ? keys.get(kid) : null;
        if (known != null) return known;
        // An unknown key id is tried against fresh keys, but at most once a minute: a forged token cannot make us hammer Google.
        synchronized (this) {
            if (now.isBefore(keysUntil) && keys.containsKey(kid)) return keys.get(kid);
            if (now.isBefore(lastFetch.plus(Duration.ofMinutes(1))) && now.isBefore(keysUntil)) throw new Failure(Failure.Code.INVALID);
            // Google did not answer a moment ago: answer "try again later" at once rather than waiting on it again.
            if (now.isBefore(lastFailure.plusSeconds(10))) throw new Failure(Failure.Code.UNAVAILABLE);
            lastFetch = now;
            try { fetch(now); }
            catch (Failure unavailable) { lastFailure = now; throw unavailable; }
        }
        PublicKey fresh = keys.get(kid);
        if (fresh == null) throw new Failure(Failure.Code.INVALID);
        return fresh;
    }

    private void fetch(Instant now) throws Failure {
        try {
            HttpResponse<InputStream> response = http.send(HttpRequest.newBuilder(certs).timeout(Duration.ofSeconds(10))
                    .header("Accept", "application/json").GET().build(), HttpResponse.BodyHandlers.ofInputStream());
            byte[] raw;
            try (var in = response.body()) { raw = in.readNBytes(MAX_CERTS + 1); }
            if (response.statusCode() != 200 || raw.length > MAX_CERTS) throw new Failure(Failure.Code.UNAVAILABLE);
            Map<String, PublicKey> parsed = new HashMap<>();
            KeyFactory factory = KeyFactory.getInstance("RSA");
            for (JsonNode jwk : JSON.readTree(raw).path("keys")) {
                if (!"RSA".equals(jwk.path("kty").asString("")) || !jwk.path("kid").isString()) continue;
                BigInteger n = new BigInteger(1, Base64.getUrlDecoder().decode(jwk.path("n").asString("")));
                BigInteger e = new BigInteger(1, Base64.getUrlDecoder().decode(jwk.path("e").asString("")));
                if (n.bitLength() < 2048) continue;
                parsed.put(jwk.path("kid").asString(), factory.generatePublic(new RSAPublicKeySpec(n, e)));
            }
            if (parsed.isEmpty()) throw new Failure(Failure.Code.UNAVAILABLE);
            long seconds = 3600;
            Matcher m = MAX_AGE.matcher(response.headers().firstValue("Cache-Control").orElse(""));
            if (m.find()) seconds = Math.max(300, Math.min(Long.parseLong(m.group(1)), 86_400));
            keys = Map.copyOf(parsed);
            keysUntil = now.plusSeconds(seconds);
        } catch (IOException | JacksonException | IllegalArgumentException | GeneralSecurityException unreadable) {
            throw new Failure(Failure.Code.UNAVAILABLE);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new Failure(Failure.Code.UNAVAILABLE);
        }
    }

    /** The client ids from the environment: comma-separated, as copied from the Google Cloud console. */
    public static List<String> clientIds(String value) {
        if (value == null || value.isBlank()) return List.of();
        return java.util.Arrays.stream(value.split(",")).map(String::strip).filter(s -> !s.isEmpty()).toList();
    }

    @Override public String toString() { return "GoogleIdTokenVerifier[" + audiences.size() + " client(s)]"; }
}
