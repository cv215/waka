package com.waka.identity.api;

import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.RateWindows;
import jakarta.servlet.http.HttpServletRequest;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.util.HexFormat;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.http.HttpStatus;

/**
 * The limits in front of one family of e-mail code requests (simulation of 5 December 2026, E8). In Cameroon many
 * phones share one carrier address (NAT): a limit per network address alone refused whole neighbourhoods. So:
 * <ul>
 *   <li>per device (the app's client reference): 10 requests per 15 minutes and 30 a day. Only a keyed fingerprint of
 *   the reference is kept, under a random key of this process;</li>
 *   <li>per network address, as a backstop against a sender rotating references: 60 per 15 minutes and 600 a day.</li>
 * </ul>
 * Each family (sign-up, new password, withdrawal number, deletion, and with wider ceilings each sign-in or code
 * confirmation route) has its own instance, so one cannot use up another.
 * <p>Second review L-4 (6 December 2026), so that one person cannot lock out everyone behind a carrier address: a
 * request that succeeds gives back what it counted per network address ({@link #succeeded}); and the sign-in counts
 * per network address and e-mail address (only a keyed fingerprint of the e-mail address is kept), under a looser
 * ceiling of {@value #SIGN_IN_NETWORK_SHORT} per 15 minutes for the network address alone.
 * <p>Memory only: a restart forgets the counts; the persistent limits per e-mail address (5 codes an hour, 10 failed
 * sign-ins in 15 minutes) and the service-wide e-mail budget still apply. Every refusal is a 429 with Retry-After in
 * whole seconds.
 */
final class CodeRequestLimiter {
    static final int DEVICE_SHORT = 10, DEVICE_DAILY = 30, ADDRESS_SHORT = 60, ADDRESS_DAILY = 600;
    /** Sign-ins and code confirmations (security review M3, 6 December 2026): the same scheme, wider ceilings. */
    static final int SIGN_IN_DEVICE_SHORT = 20, SIGN_IN_DEVICE_DAILY = 60, SIGN_IN_ADDRESS_SHORT = 120, SIGN_IN_ADDRESS_DAILY = 1_200;
    /** Review L-4: sign-ins from one network address, whatever the e-mail addresses, per 15 minutes. */
    static final int SIGN_IN_NETWORK_SHORT = 600;
    static final Duration SHORT = Duration.ofMinutes(15), DAILY = Duration.ofDays(1);

    /** What one request counted per network address, given back if it succeeds. */
    static final class Counted {
        private final RateWindows.Taken address, network;
        private Counted(RateWindows.Taken address, RateWindows.Taken network) {
            this.address = address;
            this.network = network;
        }
        @Override public String toString() { return "CodeRequestLimiter.Counted[REDACTED]"; }
    }

    private final RateWindows devices, addresses;
    /** Review L-4: null, or the loose ceiling of a network address alone when the address bucket is per e-mail address. */
    private final RateWindows networks;
    private final SecretKeySpec key;
    private final String refusal;

    /** @param refusal the problem code of a refusal (RATE_LIMITED, or TOO_MANY_ATTEMPTS for the deletion) */
    CodeRequestLimiter(String refusal, Clock clock, int deviceShort, int deviceDaily, int addressShort, int addressDaily) {
        this(refusal, clock, deviceShort, deviceDaily, addressShort, addressDaily, 0);
    }

    /**
     * @param networkShort 0: the network address is the key of the address bucket; otherwise the address bucket is per
     *                     network address and e-mail address, and the network address alone has this ceiling per 15 minutes
     */
    CodeRequestLimiter(String refusal, Clock clock, int deviceShort, int deviceDaily, int addressShort, int addressDaily, int networkShort) {
        if (refusal == null || clock == null || deviceShort < 1 || deviceDaily < deviceShort || addressShort < 1 || addressDaily < addressShort
                || networkShort < 0) {
            throw new IllegalArgumentException("LIMITS");
        }
        this.refusal = refusal;
        this.devices = new RateWindows(clock::millis, new RateWindows.Window(deviceShort, SHORT), new RateWindows.Window(deviceDaily, DAILY));
        this.addresses = new RateWindows(clock::millis, new RateWindows.Window(addressShort, SHORT), new RateWindows.Window(addressDaily, DAILY));
        this.networks = networkShort == 0 ? null : new RateWindows(clock::millis, new RateWindows.Window(networkShort, SHORT));
        byte[] secret = new byte[32];
        new SecureRandom().nextBytes(secret);
        this.key = new SecretKeySpec(secret, "HmacSHA256");
    }

    static CodeRequestLimiter standard(String refusal) {
        return new CodeRequestLimiter(refusal, Clock.systemUTC(), DEVICE_SHORT, DEVICE_DAILY, ADDRESS_SHORT, ADDRESS_DAILY);
    }

    /** For a code confirmation: 20 per 15 minutes and 60 a day per device, 120 and 1 200 per address. */
    static CodeRequestLimiter signIns(String refusal) {
        return new CodeRequestLimiter(refusal, Clock.systemUTC(), SIGN_IN_DEVICE_SHORT, SIGN_IN_DEVICE_DAILY, SIGN_IN_ADDRESS_SHORT,
                SIGN_IN_ADDRESS_DAILY);
    }

    /**
     * For a sign-in by password (review L-4): 20 per 15 minutes and 60 a day per device; 120 and 1 200 per network
     * address and e-mail address; {@value #SIGN_IN_NETWORK_SHORT} per 15 minutes per network address alone.
     */
    static CodeRequestLimiter signInsPerAddress(String refusal) {
        return new CodeRequestLimiter(refusal, Clock.systemUTC(), SIGN_IN_DEVICE_SHORT, SIGN_IN_DEVICE_DAILY, SIGN_IN_ADDRESS_SHORT,
                SIGN_IN_ADDRESS_DAILY, SIGN_IN_NETWORK_SHORT);
    }

    /** Counts this request for its device and its network address, or refuses it (429, Retry-After) counting nothing. */
    Counted check(HttpServletRequest request, String client) { return check(request, client, null); }

    /**
     * As {@link #check(HttpServletRequest, String)}; {@code email}, the e-mail address the request is about, keys the
     * address bucket with the network address when this limiter counts per e-mail address (otherwise it is not read).
     */
    Counted check(HttpServletRequest request, String client, String email) {
        String device = fingerprint("device", client == null ? "" : client);
        String network = AddressLimiter.address(request);
        String address = networks == null ? network : network + "|" + email(email);
        RateWindows.Taken onDevice = devices.take(device);
        // The device waits at least as long as its address would make it wait afterwards.
        if (!onDevice.counted()) throw refused(Math.max(onDevice.waitSeconds(), addresses.waitSeconds(address)));
        RateWindows.Taken onAddress = addresses.take(address);
        if (!onAddress.counted()) {
            devices.release(onDevice);
            throw refused(onAddress.waitSeconds());
        }
        RateWindows.Taken onNetwork = null;
        if (networks != null) {
            onNetwork = networks.take(network);
            if (!onNetwork.counted()) {
                addresses.release(onAddress);
                devices.release(onDevice);
                throw refused(onNetwork.waitSeconds());
            }
        }
        return new Counted(onAddress, onNetwork);
    }

    /**
     * Review L-4: the request succeeded (a session was opened): what it counted per network address is given back, so
     * successes never lock out a shared carrier address. The device keeps its count.
     */
    void succeeded(Counted counted) {
        if (counted == null) return;
        addresses.release(counted.address);
        if (networks != null) networks.release(counted.network);
    }

    private ProfileHttpException refused(long seconds) {
        return new ProfileHttpException(HttpStatus.TOO_MANY_REQUESTS, refusal, Math.max(1, seconds));
    }

    /** The e-mail address in its usual form, keyed; one bucket for anything that is not an address. */
    private String email(String email) {
        String normalized = EmailAccounts.normalizedAddress(email);
        return normalized == null ? "invalid" : fingerprint("email", normalized);
    }

    private String fingerprint(String domain, String value) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(key);
            // The device reference as before; another domain for an e-mail address, so the two never meet.
            if (!"device".equals(domain)) mac.update((domain + "\0").getBytes(StandardCharsets.UTF_8));
            byte[] result = mac.doFinal(value.getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(result, 0, 16);
        } catch (GeneralSecurityException unavailable) {
            throw new IllegalStateException("HMAC_UNAVAILABLE");
        }
    }

    @Override public String toString() { return "CodeRequestLimiter[REDACTED]"; }
}
