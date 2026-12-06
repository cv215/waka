package com.waka.identity.api;

import com.waka.identity.session.RateWindows;
import jakarta.servlet.http.HttpServletRequest;
import java.net.InetAddress;
import java.time.Clock;
import java.time.Duration;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.HexFormat;

/**
 * Per-address ceiling on SMS requests, in front of the per-number, per-client and global hourly budgets.
 * Without it, one sender rotating numbers and client references could spend the whole hourly SMS budget
 * and block every phone sign-in. Behind Caddy the server only sees 127.0.0.1: Caddy replaces any incoming
 * X-Forwarded-For with the visitor's real address (no trusted proxies configured), so that value is used,
 * and only when the request really comes from the local proxy. IPv6 addresses count per /64 network.
 * Memory only: a restart forgets the counts, the persistent budgets still apply.
 */
final class AddressLimiter {
    private final RateWindows windows;

    AddressLimiter(int shortLimit, Duration shortWindow, int dailyLimit, Duration dailyWindow, Clock clock) {
        if (shortLimit < 1 || dailyLimit < shortLimit) throw new IllegalArgumentException("LIMITS");
        this.windows = new RateWindows(clock::millis, new RateWindows.Window(shortLimit, shortWindow),
                new RateWindows.Window(dailyLimit, dailyWindow));
    }

    /** 10 SMS requests per 15 minutes and 30 per day from one address (shared mobile addresses stay usable). */
    static AddressLimiter forSms() {
        return new AddressLimiter(10, Duration.ofMinutes(15), 30, Duration.ofDays(1), Clock.systemUTC());
    }

    /** Counts this attempt; false when the address is over either ceiling (the attempt is then not counted). */
    boolean allow(HttpServletRequest request) { return acquire(request) == 0; }

    /** Counts this attempt: 0, or the seconds until the address may try again (the attempt is then not counted). */
    long acquire(HttpServletRequest request) { return windows.acquire(address(request)); }

    /** The seconds this address would wait now, counting nothing. */
    long waitSeconds(HttpServletRequest request) { return windows.waitSeconds(address(request)); }

    static String address(HttpServletRequest request) {
        String remote = request.getRemoteAddr();
        String chosen = remote;
        if (loopback(remote)) {
            Enumeration<String> values = request.getHeaders("X-Forwarded-For");
            if (values != null && values.hasMoreElements()) {
                String value = values.nextElement();
                // A second header line can only come from a caller, never from Caddy: take the last hop of the first.
                String[] hops = value.split(",");
                chosen = hops[hops.length - 1].trim();
            }
        }
        return network(chosen);
    }

    /**
     * The local proxy: 127.0.0.1 or ::1, in any written form (second review of 6 December 2026: 0:0:0:0:0:0:0:1, and
     * ::ffff:127.0.0.1 from a dual-stack socket). Only a literal address is read, never a name to look up.
     */
    static boolean loopback(String value) {
        if (value == null || !value.matches("[0-9A-Fa-f:.]{2,45}")) return false;
        try {
            // Java gives an IPv4-mapped IPv6 address (::ffff:a.b.c.d) as the IPv4 address itself.
            byte[] bytes = InetAddress.getByName(value).getAddress();
            return Arrays.equals(bytes, LOOPBACK_V4) || Arrays.equals(bytes, LOOPBACK_V6);
        } catch (Exception malformed) {
            return false;
        }
    }
    private static final byte[] LOOPBACK_V4 = { 127, 0, 0, 1 }, LOOPBACK_V6 = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };

    /** IPv4 as is, IPv6 reduced to its /64 network; anything else shares one bucket. */
    private static String network(String value) {
        if (value == null || !value.matches("[0-9A-Fa-f:.]{2,45}")) return "unknown";
        try {
            // A literal address only (checked above): no name lookup happens here.
            byte[] bytes = InetAddress.getByName(value).getAddress();
            if (bytes.length == 16) return "v6:" + HexFormat.of().formatHex(Arrays.copyOf(bytes, 8));
            return "v4:" + HexFormat.of().formatHex(bytes);
        } catch (Exception malformed) {
            return "unknown";
        }
    }
}
