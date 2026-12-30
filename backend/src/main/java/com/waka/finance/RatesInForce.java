package com.waka.finance;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K108: the provider's rates Ouimoon counts with, by provider: the last ones somebody applied from the administration, and
 * {@link ProviderRates#DEFAULT} until then. They decide what a withdrawal costs, so each line has its seal: one written by
 * hand in the database, or out of bounds, does not count.
 */
public final class RatesInForce {
    /** {@code id}: « first » until somebody applies others; {@code at} is then null. */
    /** {@code listed}: what the provider announced when these were applied, or null. */
    public record Applied(String id, ProviderRates rates, String listed, Instant at) { }
    public static final String FIRST = "first";

    private RatesInForce() { }

    public static ProviderRates of(JdbcTemplate jdbc, String gate, String provider) { return last(jdbc, gate, provider).rates; }

    public static Applied last(JdbcTemplate jdbc, String gate, String provider) { return last(jdbc, gate, provider, false); }

    /** {@code locked}: read as they are now, and nobody else applies others before the end of this transaction. */
    public static Applied last(JdbcTemplate jdbc, String gate, String provider, boolean locked) {
        for (Long before = Long.MAX_VALUE; before != null;) {
            record Line(long seq, String id, String rates, String listed, Instant at) { }
            var lines = jdbc.query("SELECT seq,id,rates,listed,applied_at FROM provider_rates WHERE gate_hash=? AND provider=? AND seq<? ORDER BY seq DESC LIMIT 20"
                    + (locked ? " FOR UPDATE" : ""),
                    (rs, n) -> new Line(rs.getLong(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getObject(5, LocalDateTime.class).toInstant(ZoneOffset.UTC)),
                    gate, provider, before);
            if (lines.isEmpty()) break;
            var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PROVIDER_RATES, lines.stream().map(Line::id).toList());
            for (Line line : lines) {
                ProviderRates rates = genuine.contains(line.id) ? ProviderRates.parse(line.rates) : null;
                if (rates != null && rates.bounded()) return new Applied(line.id, rates, line.listed, line.at);
            }
            before = lines.size() < 20 ? null : lines.getLast().seq;
        }
        return new Applied(FIRST, ProviderRates.DEFAULT, null, null);
    }

    /** In the transaction of the person who applies them; {@code listed}: what the provider announces at that moment, or null. */
    public static String apply(JdbcTemplate jdbc, String gate, String provider, ProviderRates rates, String listed, Instant now, String actor) {
        if (!rates.bounded()) throw new IllegalArgumentException("PROVIDER_RATES");
        String id = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO provider_rates (gate_hash,id,provider,rates,listed,applied_at,applied_by) VALUES (?,?,?,?,?,?,?)", gate, id, provider, rates.code(), listed,
                LocalDateTime.ofInstant(now.truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC), actor);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PROVIDER_RATES, id);
        return id;
    }
}
