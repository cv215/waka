package com.waka.identity.google;

import java.net.URI;
import java.security.KeyPairGenerator;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** Google is played by a local server on 127.0.0.1 with its own keys: nothing reaches Google. */
class GoogleIdTokenVerifierTest {
    private static final String SUBJECT = "108234567890123456789";
    private LocalGoogle google;
    private MutableClock clock;
    private GoogleIdTokenVerifier verifier;

    @BeforeEach void start() throws Exception {
        google = new LocalGoogle();
        clock = new MutableClock();
        verifier = google.verifier(clock);
    }

    @AfterEach void stop() { google.close(); }

    @Test void acceptsAGenuineTokenAndReturnsOnlyTheAccountNumber() throws Exception {
        var identity = verifier.verify(google.token(SUBJECT, clock.instant()));
        assertEquals(SUBJECT, identity.subject());
        assertEquals(clock.instant().plusSeconds(3600 + 120), identity.expiresAt());
        assertFalse(identity.toString().contains("@"));
        verifier.verify(google.token(SUBJECT, clock.instant()));
        assertEquals(1, google.fetches.get(), "Google's keys are kept as long as Google says");
    }

    @Test void refusesTokensForAnotherApplicationIssuerOrAccountNumber() {
        assertInvalid(google.sign(claims(Map.of("aud", LocalGoogle.OTHER_CLIENT))));
        assertInvalid(google.sign(claims(Map.of("aud", List.of(LocalGoogle.CLIENT)))));
        assertInvalid(google.sign(claims(Map.of("iss", "https://accounts.google.com.example"))));
        assertInvalid(google.sign(claims(Map.of("sub", "paul.etoa@gmail.com"))));
        assertInvalid(google.sign(claims(Map.of("sub", 108234567890L))));
        var noSubject = claims(Map.of()); noSubject.remove("sub");
        assertInvalid(google.sign(noSubject));
    }

    @Test void refusesExpiredFutureAndStaleTokens() {
        Instant now = clock.instant();
        assertInvalid(google.sign(claims(Map.of("iat", now.minusSeconds(3700).getEpochSecond(), "exp", now.minusSeconds(121).getEpochSecond()))));
        assertInvalid(google.sign(claims(Map.of("iat", now.plusSeconds(300).getEpochSecond()))));
        assertInvalid(google.sign(claims(Map.of("iat", now.minusSeconds(3 * 3600).getEpochSecond(), "exp", now.plusSeconds(600).getEpochSecond()))));
        assertInvalid(google.sign(claims(Map.of("exp", "demain"))));
    }

    @Test void refusesAlteredUnsignedAndForeignSignedTokens() throws Exception {
        String genuine = google.token(SUBJECT, clock.instant());
        String[] parts = genuine.split("\\.");
        String altered = parts[0] + "." + Base64.getUrlEncoder().withoutPadding().encodeToString(
                new String(Base64.getUrlDecoder().decode(parts[1])).replace(SUBJECT, "108234567890123456780").getBytes()) + "." + parts[2];
        assertInvalid(altered);
        assertInvalid(parts[0] + "." + parts[1] + ".");
        assertInvalid(LocalGoogle.sign(Map.of("alg", "none", "kid", "cle-1"), claims(Map.of()), keys()));
        assertInvalid(LocalGoogle.sign(Map.of("alg", "RS256", "kid", "cle-1"), claims(Map.of()), keys()));
        assertInvalid("pas.un.jeton.google");
        assertInvalid("a".repeat(5000));
        assertInvalid(null);
    }

    @Test void newGoogleKeyIsFetchedAtMostOnceAMinute() throws Exception {
        verifier.verify(google.token(SUBJECT, clock.instant()));
        google.rotate();
        String signedWithNewKey = google.token(SUBJECT, clock.instant());
        assertInvalid(signedWithNewKey);
        assertInvalid(signedWithNewKey);
        assertEquals(1, google.fetches.get(), "an unknown key cannot make us call Google again and again");
        clock.advance(61);
        assertEquals(SUBJECT, verifier.verify(google.token(SUBJECT, clock.instant())).subject());
        assertEquals(2, google.fetches.get());
    }

    @Test void keysAreFetchedAgainOnceGoogleSaysTheyAreStale() throws Exception {
        verifier.verify(google.token(SUBJECT, clock.instant()));
        clock.advance(3601);
        verifier.verify(google.token(SUBJECT, clock.instant()));
        assertEquals(2, google.fetches.get());
    }

    @Test void googleNotAnsweringMeansTryAgainLaterNotRefused() throws Exception {
        google.status = 503;
        assertEquals(GoogleIdTokenVerifier.Failure.Code.UNAVAILABLE, failure(google.token(SUBJECT, clock.instant())));
        assertEquals(GoogleIdTokenVerifier.Failure.Code.UNAVAILABLE, failure(google.token(SUBJECT, clock.instant())));
        assertEquals(1, google.fetches.get(), "no second call to Google within ten seconds");
        google.status = 200;
        clock.advance(11);
        assertEquals(SUBJECT, verifier.verify(google.token(SUBJECT, clock.instant())).subject());
    }

    @Test void onlyGoogleOrThisComputerCanServeTheKeysAndClientIdsMustBeOuimoonOnes() {
        List<String> ids = List.of(LocalGoogle.CLIENT);
        assertThrows(IllegalArgumentException.class, () -> new GoogleIdTokenVerifier(URI.create("https://www.googleapis.com.example/certs"), ids, clock));
        assertThrows(IllegalArgumentException.class, () -> new GoogleIdTokenVerifier(URI.create("http://10.0.0.5:8080/certs"), ids, clock));
        assertThrows(IllegalArgumentException.class, () -> new GoogleIdTokenVerifier(List.of()));
        assertThrows(IllegalArgumentException.class, () -> new GoogleIdTokenVerifier(List.of("ouimoon")));
        assertNotNull(new GoogleIdTokenVerifier(ids));
        assertEquals(List.of(LocalGoogle.CLIENT, LocalGoogle.OTHER_CLIENT),
                GoogleIdTokenVerifier.clientIds(" " + LocalGoogle.CLIENT + " ,, " + LocalGoogle.OTHER_CLIENT + " "));
        assertEquals(List.of(), GoogleIdTokenVerifier.clientIds(null));
        assertEquals(List.of(), GoogleIdTokenVerifier.clientIds("  "));
    }

    private Map<String, Object> claims(Map<String, Object> changes) {
        Instant now = clock.instant();
        Map<String, Object> claims = new LinkedHashMap<>();
        claims.put("iss", "accounts.google.com");
        claims.put("aud", LocalGoogle.CLIENT);
        claims.put("sub", SUBJECT);
        claims.put("iat", now.getEpochSecond());
        claims.put("exp", now.plusSeconds(3600).getEpochSecond());
        claims.putAll(changes);
        return claims;
    }

    private static java.security.KeyPair keys() throws Exception {
        var generator = KeyPairGenerator.getInstance("RSA");
        generator.initialize(2048);
        return generator.generateKeyPair();
    }

    private void assertInvalid(String token) {
        assertEquals(GoogleIdTokenVerifier.Failure.Code.INVALID, failure(token));
    }

    private GoogleIdTokenVerifier.Failure.Code failure(String token) {
        return assertThrows(GoogleIdTokenVerifier.Failure.class, () -> verifier.verify(token)).code();
    }

    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-03T10:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
