package com.waka.identity.google;

import com.sun.net.httpserver.HttpServer;
import java.math.BigInteger;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.time.Clock;
import java.time.Instant;
import java.util.Arrays;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import tools.jackson.databind.json.JsonMapper;

/**
 * Stands in for Google on this computer only: publishes its own RSA keys on 127.0.0.1 and signs ID tokens with them.
 * No request ever leaves the machine.
 */
final class LocalGoogle implements AutoCloseable {
    static final String CLIENT = "123456789012-ouimoonweb0123456789.apps.googleusercontent.com";
    static final String OTHER_CLIENT = "210987654321-autreappli0123456789.apps.googleusercontent.com";
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final Base64.Encoder URL = Base64.getUrlEncoder().withoutPadding();

    final AtomicInteger fetches = new AtomicInteger();
    volatile int status = 200;
    private final HttpServer server;
    private volatile KeyPair pair;
    private volatile String kid;
    private int generation;

    LocalGoogle() throws Exception {
        rotate();
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/certs", exchange -> {
            fetches.incrementAndGet();
            byte[] body = jwks().getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.getResponseHeaders().add("Cache-Control", "public, max-age=3600, must-revalidate");
            exchange.sendResponseHeaders(status, body.length);
            try (var out = exchange.getResponseBody()) { out.write(body); }
        });
        server.start();
    }

    URI certs() { return URI.create("http://127.0.0.1:" + server.getAddress().getPort() + "/certs"); }

    GoogleIdTokenVerifier verifier(Clock clock) { return new GoogleIdTokenVerifier(certs(), List.of(CLIENT), clock); }

    /** Google changes its signing key: the new one is published, the old one is no longer. */
    synchronized void rotate() throws Exception {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        pair = generator.generateKeyPair();
        kid = "cle-" + (++generation);
    }

    /** A sign-in token for this Google account number, issued now and valid one hour, as Google does. */
    String token(String subject, Instant issued) {
        Map<String, Object> claims = new LinkedHashMap<>();
        claims.put("iss", "https://accounts.google.com");
        claims.put("azp", CLIENT);
        claims.put("aud", CLIENT);
        claims.put("sub", subject);
        claims.put("email", "paul.etoa@gmail.com");
        claims.put("email_verified", true);
        claims.put("iat", issued.getEpochSecond());
        claims.put("exp", issued.plusSeconds(3600).getEpochSecond());
        return sign(claims);
    }

    String sign(Map<String, Object> claims) {
        return sign(Map.of("alg", "RS256", "kid", kid, "typ", "JWT"), claims, pair);
    }

    static String sign(Map<String, Object> header, Map<String, Object> claims, KeyPair keys) {
        try {
            String content = URL.encodeToString(JSON.writeValueAsBytes(header)) + "." + URL.encodeToString(JSON.writeValueAsBytes(claims));
            Signature rsa = Signature.getInstance("SHA256withRSA");
            rsa.initSign(keys.getPrivate());
            rsa.update(content.getBytes(StandardCharsets.US_ASCII));
            return content + "." + URL.encodeToString(rsa.sign());
        } catch (Exception failure) {
            throw new IllegalStateException(failure);
        }
    }

    private String jwks() {
        RSAPublicKey key = (RSAPublicKey) pair.getPublic();
        return JSON.writeValueAsString(Map.of("keys", List.of(Map.of("kty", "RSA", "alg", "RS256", "use", "sig", "kid", kid,
                "n", URL.encodeToString(unsigned(key.getModulus())), "e", URL.encodeToString(unsigned(key.getPublicExponent()))))));
    }

    private static byte[] unsigned(BigInteger value) {
        byte[] bytes = value.toByteArray();
        return bytes[0] == 0 ? Arrays.copyOfRange(bytes, 1, bytes.length) : bytes;
    }

    @Override public void close() { server.stop(0); }
}
