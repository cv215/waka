package com.waka.identity.email;

import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

/**
 * Passwords (K41): only a slow salted hash is kept, PBKDF2-HMAC-SHA256 built into Java (no new library), with
 * 600 000 iterations as OWASP recommends for this function. The iteration count is written in the hash, so it can be
 * raised later; tests use a small count. The rules follow NIST SP 800-63B: a length, no forced mix of characters,
 * and a refusal of the most common passwords and of the address itself.
 */
public final class PasswordHasher {
    public static final int PRODUCTION_ITERATIONS = 600_000;
    public static final int MIN_LENGTH = 10, MAX_LENGTH = 128;
    private static final String PREFIX = "pbkdf2-sha256";
    private static final Set<String> COMMON = Set.of(
            "1234567890", "12345678910", "0123456789", "0987654321", "1111111111", "1234512345", "123456789a",
            "azertyuiop", "qwertyuiop", "motdepasse", "motdepasse1", "motdepasse123", "password12", "password123",
            "passw0rd123", "iloveyou12", "jetaime123", "bonjour123", "ouimoon123", "ouimoon2026", "cameroun123",
            "cameroun237", "douala2026", "yaounde2026", "azerty1234", "azerty12345", "qwerty1234", "1q2w3e4r5t",
            "aaaaaaaaaa", "abcdefghij", "abcd123456", "administrateur", "admin12345", "welcome123", "football123");

    private final int iterations;
    private final SecureRandom random;
    private final String dummy;

    public PasswordHasher(int iterations, SecureRandom random) {
        if (iterations < 1_000 || iterations > 5_000_000) throw new IllegalArgumentException("PASSWORD_ITERATIONS");
        this.iterations = iterations;
        this.random = Objects.requireNonNull(random);
        char[] filler = "mot-de-passe-de-remplissage".toCharArray();
        try { dummy = hash(filler); } finally { Arrays.fill(filler, '\0'); }
    }

    /** True when the password may be chosen for this (normalized) address. */
    public static boolean acceptable(char[] password, String email) {
        if (password == null) return false;
        String value = new String(password);
        int length = value.codePointCount(0, value.length());
        if (length < MIN_LENGTH || length > MAX_LENGTH || value.isBlank()) return false;
        if (value.chars().anyMatch(c -> c < 32 || c == 127)) return false;
        if (value.codePoints().distinct().count() < 4) return false;
        String lower = value.toLowerCase(Locale.ROOT);
        if (COMMON.contains(lower)) return false;
        if (email == null) return true;
        String local = EmailAddress.localPart(email);
        // The address, its first part, or a password built around a first part long enough to be guessed.
        return !lower.equals(email) && !lower.equals(local) && !(local.length() >= 6 && lower.contains(local));
    }

    public String hash(char[] password) {
        byte[] salt = new byte[16];
        random.nextBytes(salt);
        byte[] derived = derive(password, salt, iterations);
        try {
            return PREFIX + "$" + iterations + "$" + Base64.getEncoder().withoutPadding().encodeToString(salt) + "$"
                    + Base64.getEncoder().withoutPadding().encodeToString(derived);
        } finally { Arrays.fill(derived, (byte) 0); }
    }

    /** Constant-time check. A null or malformed stored value is checked against a dummy hash, then refused. */
    public boolean matches(char[] password, String stored) {
        boolean real = stored != null;
        String[] parts = (real ? stored : dummy).split("\\$", -1);
        if (parts.length != 4 || !PREFIX.equals(parts[0])) { parts = dummy.split("\\$", -1); real = false; }
        int count;
        byte[] salt, expected;
        try {
            count = Integer.parseInt(parts[1]);
            salt = Base64.getDecoder().decode(parts[2]);
            expected = Base64.getDecoder().decode(parts[3]);
            if (count < 1_000 || count > 5_000_000 || salt.length != 16 || expected.length != 32) throw new IllegalArgumentException();
        } catch (IllegalArgumentException malformed) {
            String[] fallback = dummy.split("\\$", -1);
            count = iterations; salt = Base64.getDecoder().decode(fallback[2]); expected = Base64.getDecoder().decode(fallback[3]);
            real = false;
        }
        byte[] derived = derive(password == null ? new char[0] : password, salt, count);
        try {
            return MessageDigest.isEqual(derived, expected) && real;
        } finally { Arrays.fill(derived, (byte) 0); }
    }

    /** Whether a stored hash was made with fewer iterations than today's setting (to be redone at the next sign-in). */
    public boolean outdated(String stored) {
        String[] parts = stored.split("\\$", -1);
        try { return parts.length != 4 || Integer.parseInt(parts[1]) < iterations; }
        catch (NumberFormatException malformed) { return true; }
    }

    /**
     * A slow hash costs about half a second of one processor: at most a few run at once, so a flood of sign-ins from
     * many addresses cannot take all of the server's processors; the others wait a little, then answer 503.
     */
    private static final Semaphore SLOTS = new Semaphore(Math.max(2, Runtime.getRuntime().availableProcessors()), true);

    private static byte[] derive(char[] password, byte[] salt, int count) {
        try {
            if (!SLOTS.tryAcquire(5, TimeUnit.SECONDS)) throw new IllegalStateException("PASSWORD_HASH_BUSY");
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("PASSWORD_HASH_BUSY");
        }
        PBEKeySpec spec = new PBEKeySpec(password, salt, count, 256);
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        } catch (GeneralSecurityException impossible) {
            throw new IllegalStateException("PASSWORD_HASH_UNAVAILABLE");
        } finally { spec.clearPassword(); SLOTS.release(); }
    }

    @Override public String toString() { return "PasswordHasher[" + iterations + "]"; }
}
