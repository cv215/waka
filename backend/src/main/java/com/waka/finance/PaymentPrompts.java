package com.waka.finance;

import com.waka.identity.profile.ProfileCrypto;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Audit of 21 December 2026 (K75): anybody with an account could make any phone ring with Mobile Money requests, without
 * end and at Ouimoon's expense. The requests that left are counted (V98) by account, whatever became of them, and by
 * number, whoever asked. The number is never kept there: only its fingerprint, made with the server's key and the same for
 * every account.
 * <p>Only called inside {@code withAuthenticatedSession}: its transaction holds the gate's row until it ends, for every
 * account and every server, so two requests at once are counted one after the other, each with what the one before wrote
 * (READ COMMITTED). No lock of its own, hence no order of locks to respect.
 */
final class PaymentPrompts {
    static final int PER_ACCOUNT = 6, PER_ACCOUNT_A_DAY = 30, PER_NUMBER = 5, PER_NUMBER_A_DAY = 20;
    /** Top-ups waiting at the provider at the same time. One it has not ended in a day no longer counts: nobody stays locked out. */
    static final int TOPUPS_WAITING = 3;
    private static final Duration SHORT = Duration.ofMinutes(10), DAY = Duration.ofHours(24);
    /** The follow-up looks at what waits again within a minute: a top-up may end then. */
    private static final long NEXT_LOOK_SECONDS = 60;
    /** The fingerprint's own domain: compared with nothing else. */
    static final String PHONE = "payment-prompt-phone-v1";

    private final JdbcTemplate jdbc;
    private final String gate;
    private final ProfileCrypto crypto;

    PaymentPrompts(JdbcTemplate jdbc, String gate, ProfileCrypto crypto) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.crypto = Objects.requireNonNull(crypto);
    }

    /** 0 when this account may ask {@code number} now; otherwise the whole seconds to wait, at least 1. Writes nothing. */
    long waitSeconds(String account, String number, boolean topup, Instant now) {
        long wait = Math.max(wait("account_id", account, PER_ACCOUNT, PER_ACCOUNT_A_DAY, now),
                wait("phone_mac", mac(number), PER_NUMBER, PER_NUMBER_A_DAY, now));
        return topup ? Math.max(wait, waitForTopUps(account, now)) : wait;
    }

    /** A request about to leave, in the transaction that writes its payment. */
    void asked(String payment, String account, String number, Instant now) {
        jdbc.update("INSERT INTO payment_prompt (gate_hash,payment_id,account_id,phone_mac,asked_at) VALUES (?,?,?,?,?)",
                gate, payment, account, mac(number), sql(now));
    }

    private long wait(String column, String value, int most, int mostADay, Instant now) {
        var newest = jdbc.query("SELECT asked_at FROM payment_prompt WHERE gate_hash=? AND " + column + "=? AND asked_at>? ORDER BY asked_at DESC LIMIT ?",
                (rs, n) -> rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), gate, value, sql(now.minus(DAY)), mostADay);
        return Math.max(until(newest, most, SHORT, now), until(newest, mostADay, DAY, now));
    }

    /** A place frees when the {@code most}-th newest request leaves the window. */
    private static long until(List<Instant> newest, int most, Duration window, Instant now) {
        return newest.size() < most ? 0 : seconds(now, newest.get(most - 1).plus(window));
    }

    /**
     * How long a waiting top-up still takes is the provider's to say. What is told: the time a payment is normally waited
     * for, counted from the oldest of the three; past it, the next look of the follow-up.
     */
    private long waitForTopUps(String account, Instant now) {
        var newest = jdbc.query("SELECT created_at FROM payment WHERE gate_hash=? AND account_id=? AND purpose='topup' AND state='pending' AND created_at>? "
                + "ORDER BY created_at DESC LIMIT ?", (rs, n) -> rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC),
                gate, account, sql(now.minus(DAY)), TOPUPS_WAITING);
        return newest.size() < TOPUPS_WAITING ? 0
                : Math.max(NEXT_LOOK_SECONDS, seconds(now, newest.getLast().plus(PaymentService.ONE_PAYMENT_WINDOW)));
    }

    /** Rounded up: after exactly that long, the request passes. */
    private static long seconds(Instant now, Instant free) {
        return free.isAfter(now) ? Duration.between(now, free).plusNanos(999_999_999).toSeconds() : 0;
    }

    private String mac(String number) { return crypto.requestMac(gate, PHONE, number); }
    private static LocalDateTime sql(Instant instant) { return LocalDateTime.ofInstant(instant, ZoneOffset.UTC); }
}
