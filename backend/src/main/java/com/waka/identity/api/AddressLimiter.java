package com.waka.identity.api;

import jakarta.servlet.http.HttpServletRequest;
import java.net.InetAddress;
import java.time.Clock;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.HexFormat;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Per-address ceiling on SMS requests, in front of the per-number, per-client and global hourly budgets.
 * Without it, one sender rotating numbers and client references could spend the whole hourly SMS budget
 * and block every phone sign-in. Behind Caddy the server only sees 127.0.0.1: Caddy replaces any incoming
 * X-Forwarded-For with the visitor's real address (no trusted proxies configured), so that value is used,
 * and only when the request really comes from the local proxy. IPv6 addresses count per /64 network.
 * Memory only: a restart forgets the counts, the persistent budgets still apply.
 */
final class AddressLimiter {
    private static final int MAX_ADDRESSES = 50_000;
    private final int shortLimit, dailyLimit;
    private final long shortMillis, dailyMillis;
    private final Clock clock;
    private final Map<String, ArrayDeque<Long>> seen = new ConcurrentHashMap<>();

    AddressLimiter(int shortLimit, Duration shortWindow, int dailyLimit, Duration dailyWindow, Clock clock) {
        if (shortLimit < 1 || dailyLimit < shortLimit) throw new IllegalArgumentException("LIMITS");
        this.shortLimit = shortLimit; this.dailyLimit = dailyLimit;
        this.shortMillis = shortWindow.toMillis(); this.dailyMillis = dailyWindow.toMillis();
        this.clock = clock;
    }

    /** 10 SMS requests per 15 minutes and 30 per day from one address (shared mobile addresses stay usable). */
    static AddressLimiter forSms() {
        return new AddressLimiter(10, Duration.ofMinutes(15), 30, Duration.ofDays(1), Clock.systemUTC());
    }

    /** Counts this attempt; false when the address is over either ceiling (the attempt is then not counted). */
    boolean allow(HttpServletRequest request) {
        long now = clock.millis();
        if (seen.size() > MAX_ADDRESSES) purge(now);
        ArrayDeque<Long> times = seen.computeIfAbsent(address(request), any -> new ArrayDeque<>());
        synchronized (times) {
            while (!times.isEmpty() && times.peekFirst() <= now - dailyMillis) times.pollFirst();
            if (times.size() >= dailyLimit) return false;
            long recent = times.stream().filter(t -> t > now - shortMillis).count();
            if (recent >= shortLimit) return false;
            times.addLast(now);
            return true;
        }
    }

    private void purge(long now) {
        seen.entrySet().removeIf(entry -> {
            synchronized (entry.getValue()) {
                Long last = entry.getValue().peekLast();
                return last == null || last <= now - dailyMillis;
            }
        });
        // Still too many live addresses: forget them all rather than grow without bound.
        if (seen.size() > MAX_ADDRESSES) seen.clear();
    }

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

    private static boolean loopback(String value) {
        return "127.0.0.1".equals(value) || "::1".equals(value) || "0:0:0:0:0:0:0:1".equals(value);
    }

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
