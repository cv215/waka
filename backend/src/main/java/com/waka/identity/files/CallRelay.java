package com.waka.identity.files;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import java.util.regex.Pattern;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * The voice of a call always goes through our own relay (coturn on this server), never straight from one phone to the other:
 * neither of the two learns the other's internet address, and two mobile networks that block each other still hear each other.
 * The voice stays encrypted between the two phones: the relay carries it without being able to listen.
 * <p>Each call receives its own access, good for {@link #GOOD_FOR}: the relay checks it with a secret that only this server
 * and the relay hold, and that never leaves.
 */
public final class CallRelay {
    /** Longer than a call can last from its first ring; then the access opens nothing any more. */
    public static final Duration GOOD_FOR = Duration.ofMinutes(8);
    static final int MAX_DESCRIPTION = 12_000, MAX_LINES = 200;
    private static final Pattern URL = Pattern.compile("turns?:[a-z0-9.-]{1,100}:[0-9]{2,5}\\?transport=(udp|tcp)");
    private static final Pattern ADDRESS = Pattern.compile("[0-9]{1,3}(\\.[0-9]{1,3}){3}");
    private static final Pattern LINE = Pattern.compile("[a-z]=[\\x20-\\x7E]{1,1000}");
    private static final Pattern CANDIDATE = Pattern.compile("a=candidate:\\S{1,32} [12] (?:udp|UDP) [0-9]{1,10} (\\S{1,45}) [0-9]{1,5} typ relay"
            + "(?: raddr \\S{1,45} rport [0-9]{1,5})?((?: [a-z-]{1,20} \\S{1,64}){0,6})");

    /** What a phone needs to reach the relay for this call. */
    public record Access(List<String> urls, String username, String credential) {
        @Override public String toString() { return "Access[REDACTED]"; }
    }

    private final List<String> urls;
    private final String address;
    private final byte[] secret;

    public CallRelay(List<String> urls, String address, String secret) {
        if (urls == null || urls.isEmpty() || urls.size() > 4 || !urls.stream().allMatch(u -> URL.matcher(u).matches())
                || address == null || !ADDRESS.matcher(address).matches() || secret == null || secret.length() < 32) {
            throw new IllegalArgumentException("CALL_RELAY_CONFIGURATION_INVALID");
        }
        this.urls = List.copyOf(urls);
        this.address = address;
        this.secret = secret.getBytes(StandardCharsets.UTF_8);
    }

    /** Nothing configured: null, the calls are off. Half configured: the server refuses to start rather than ring for nothing. */
    public static CallRelay configured(String urls, String address, String secret) {
        boolean none = blank(urls) && blank(address) && blank(secret);
        return none ? null : new CallRelay(blank(urls) ? List.of() : Arrays.stream(urls.split(",")).map(String::trim).toList(), address, secret);
    }

    /** The relay's own way to share a secret (« TURN REST API »): the name says until when, the password proves that we wrote it. */
    Access access(UUID call, String role, Instant now) {
        String username = now.plus(GOOD_FOR).getEpochSecond() + ":" + call.toString().substring(0, 8) + role.charAt(0);
        try {
            Mac mac = Mac.getInstance("HmacSHA1");
            mac.init(new SecretKeySpec(secret, "HmacSHA1"));
            return new Access(urls, username, Base64.getEncoder().encodeToString(mac.doFinal(username.getBytes(StandardCharsets.UTF_8))));
        } catch (GeneralSecurityException impossible) {
            throw new IllegalStateException("CALL_RELAY_UNAVAILABLE");
        }
    }

    /**
     * What one phone says to the other to connect: one voice, nothing else (no picture, no file), reached through our relay
     * only. Any address of the phone itself that a browser would leave in it is taken out. Null: refused.
     */
    String clean(String description) {
        if (description == null || description.length() > MAX_DESCRIPTION) return null;
        String[] lines = description.split("\r?\n");
        if (lines.length > MAX_LINES || !"v=0".equals(lines[0])) return null;
        int voices = 0, ways = 0;
        boolean proof = false, name = false, password = false;
        StringBuilder clean = new StringBuilder(description.length());
        for (String line : lines) {
            if (!LINE.matcher(line).matches()) return null;
            if (line.startsWith("m=")) {
                if (!line.startsWith("m=audio ")) return null;
                voices++;
            } else if (line.startsWith("a=candidate")) {
                var way = CANDIDATE.matcher(line);
                if (!way.matches() || !address.equals(way.group(1))) return null;
                line = line.replaceFirst(" raddr \\S+ rport [0-9]+", " raddr 0.0.0.0 rport 0");
                ways++;
            } else if (line.startsWith("c=")) {
                line = "c=IN IP4 0.0.0.0";
            } else if (line.startsWith("a=rtcp:")) {
                line = "a=rtcp:9 IN IP4 0.0.0.0";
            } else if (line.startsWith("o=")) {
                line = line.replaceFirst(" IN IP[46] \\S+$", " IN IP4 127.0.0.1");
            }
            proof |= line.startsWith("a=fingerprint:sha-256 ");
            name |= line.startsWith("a=ice-ufrag:");
            password |= line.startsWith("a=ice-pwd:");
            clean.append(line).append("\r\n");
        }
        return voices == 1 && ways > 0 && proof && name && password ? clean.toString() : null;
    }

    private static boolean blank(String value) { return value == null || value.isBlank(); }
    @Override public String toString() { return "CallRelay[REDACTED]"; }
}
