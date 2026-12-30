package com.waka.finance;

import com.waka.finance.PaymentProvider.ProviderUnavailable;
import com.waka.finance.PaymentProvider.State;
import com.waka.identity.admin.FounderNotices;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K108 (founder, 30 December 2026: « il faut aussi faire une alerte sur les frais saspay ou d'un autre agrégateur de
 * paiement dans le cas où ça change », « Prévenir, je valide »). Every hour the provider's own price list is read, when it
 * gives one, and the fee it says it took on each recent operation is compared with the rates Ouimoon counts with
 * ({@link RatesInForce}). A difference is shown in the bell and on the phones of those who may decide, told once by e-mail to
 * the founder, and nothing else: no price, no balance and no withdrawal changes until somebody applies the new rates.
 */
public final class ProviderRateWatch {
    /** An open difference. {@code rates}: what the provider announces (source « list »); else the operation that showed it. */
    public record Notice(String id, String source, String rates, Boolean incoming, String method, Long amountXaf, Long expectedXaf, Long takenXaf,
            Instant foundAt) { }
    /** For the server's journal. {@code listRead}: the price list was read; {@code operations}: whose fee was compared. */
    public record Round(boolean listRead, int operations, int opened, boolean told) { }
    private record Read(String rates, int times, Instant since) { }

    static final Duration EVERY = Duration.ofHours(1), AGAIN = Duration.ofMinutes(15), RECENT = Duration.ofHours(2), KEPT_FOR = Duration.ofDays(7);
    /** Two francs: each side may round a fraction its own way. */
    static final int ROUNDING_XAF = 2;
    private static final int MAX_PAGES = 10;

    private final JdbcTemplate jdbc;
    private final String gate;
    private final PaymentProvider provider;
    private final FounderNotices notices;
    private final Clock clock;
    private volatile Instant due = Instant.EPOCH;

    public ProviderRateWatch(JdbcTemplate jdbc, String gate, PaymentProvider provider, FounderNotices notices, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.provider = Objects.requireNonNull(provider);
        this.notices = Objects.requireNonNull(notices);
        this.clock = Objects.requireNonNull(clock);
    }

    /** « SasPay », as people know it. */
    public static String nameOf(String provider) {
        return switch (provider) {
            case "saspay", "simulated" -> "SasPay";
            default -> provider.isEmpty() ? "Le prestataire" : Character.toUpperCase(provider.charAt(0)) + provider.substring(1);
        };
    }

    /** Called every 30 seconds; null when nothing is due. One half that fails never stops the other. */
    public Round run() throws ProviderUnavailable {
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS);
        if (now.isBefore(due)) return null;
        due = now.plus(AGAIN);
        ProviderUnavailable silent = null;
        ProviderRates listed = null;
        int opened = 0, operations = 0;
        boolean waits = false;
        try {
            listed = provider.rates();
            if (listed != null) {
                Read read = remember(listed.code(), now);
                opened += settle(listed, read, now);
                waits = read.times < 2 && !listed.code().equals(RatesInForce.of(jdbc, gate, provider.name()).code());
            }
        } catch (ProviderUnavailable failure) { silent = failure; }
        try {
            int[] compared = compare(now);
            operations = compared[0];
            opened += compared[1];
        } catch (ProviderUnavailable failure) { silent = silent == null ? failure : silent; }
        boolean told = tell(now);
        if (silent != null) throw silent;
        // Something new was read once: read again in a quarter of an hour, before anybody is told.
        if (!waits) due = now.plus(EVERY);
        return new Round(listed != null, operations, opened, told);
    }

    // ---- What the provider announces ----

    private Read remember(String rates, Instant now) {
        Read before = read();
        if (before != null && before.rates.equals(rates)) {
            jdbc.update("UPDATE provider_rates_read SET times=LEAST(times+1,1000000),last_at=? WHERE gate_hash=? AND provider=? AND rates=?", sql(now), gate, provider.name(), rates);
            return new Read(rates, before.times + 1, before.since);
        }
        jdbc.update("INSERT INTO provider_rates_read (gate_hash,provider,rates,times,since_at,last_at) VALUES (?,?,?,1,?,?) "
                + "ON DUPLICATE KEY UPDATE rates=?,times=1,since_at=?,last_at=?", gate, provider.name(), rates, sql(now), sql(now), rates, sql(now), sql(now));
        return new Read(rates, 1, now);
    }
    private Read read() {
        var rows = jdbc.query("SELECT rates,times,since_at FROM provider_rates_read WHERE gate_hash=? AND provider=?",
                (rs, n) -> new Read(rs.getString(1), rs.getInt(2), instant(rs.getObject(3, LocalDateTime.class))), gate, provider.name());
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Opens, replaces or ends the difference with the price list; how many were opened. */
    private int settle(ProviderRates listed, Read read, Instant now) {
        ProviderRates counted = RatesInForce.of(jdbc, gate, provider.name());
        Notice open = open("list");
        if (listed.equals(counted)) { gone(open, now); return 0; }
        // Read twice before it is believed; the one already open says what was sure until then.
        if (read.times < 2 || open != null && open.rates.equals(read.rates)) return 0;
        gone(open, now);
        // He has already answered « no » to these, and the provider has not moved since.
        if (!jdbc.queryForList("SELECT 1 FROM provider_rates_notice WHERE gate_hash=? AND provider=? AND source='list' AND state='kept' AND rates=? AND closed_at>=? LIMIT 1",
                Integer.class, gate, provider.name(), read.rates, sql(read.since)).isEmpty()) return 0;
        // What was taken on an operation is explained by this: one question at a time.
        gone(open("payment"), now);
        return write("list", read.rates, null, null, null, null, null, String.join(" ", changes(counted, listed)), now);
    }

    /** One line by thing that changed: « Retrait MTN : 2,7 % + 100 F devient 3 % + 100 F. » */
    static List<String> changes(ProviderRates before, ProviderRates after) {
        var lines = new ArrayList<String>();
        changed(lines, "Paiement", ProviderRates.words(before.mtnIn()), ProviderRates.words(after.mtnIn()), ProviderRates.words(before.orangeIn()), ProviderRates.words(after.orangeIn()));
        changed(lines, "Retrait", ProviderRates.words(before.mtnOut()), ProviderRates.words(after.mtnOut()), ProviderRates.words(before.orangeOut()), ProviderRates.words(after.orangeOut()));
        return lines;
    }
    private static void changed(List<String> lines, String what, String mtn, String newMtn, String orange, String newOrange) {
        if (mtn.equals(orange) && newMtn.equals(newOrange)) {
            if (!mtn.equals(newMtn)) lines.add(what + " MTN et Orange : " + mtn + " devient " + newMtn + ".");
            return;
        }
        if (!mtn.equals(newMtn)) lines.add(what + " MTN : " + mtn + " devient " + newMtn + ".");
        if (!orange.equals(newOrange)) lines.add(what + " Orange : " + orange + " devient " + newOrange + ".");
    }

    // ---- What it really takes ----

    /** {operations compared, differences opened}. Nothing to look for while a difference already waits for an answer. */
    private int[] compare(Instant now) throws ProviderUnavailable {
        if (open("list") != null || open("payment") != null) return new int[2];
        if (!jdbc.queryForList("SELECT 1 FROM provider_rates_notice WHERE gate_hash=? AND provider=? AND source='payment' AND state='kept' AND closed_at>? LIMIT 1",
                Integer.class, gate, provider.name(), sql(now.minus(KEPT_FOR))).isEmpty()) return new int[2];
        var applied = RatesInForce.last(jdbc, gate, provider.name());
        Read read = read();
        ProviderRates announced = read == null ? null : ProviderRates.parse(read.rates);
        Instant from = now.minus(RECENT);
        if (applied.at() != null && applied.at().isAfter(from)) from = applied.at();
        String next = null;
        int compared = 0;
        for (int page = 0; page < MAX_PAGES; page++) {
            var answer = provider.operations(from, now, next);
            if (answer == null) return new int[2];
            for (var one : answer.operations()) {
                if (one.state() != State.SUCCEEDED || one.feeXaf() == null || one.createdAt().isBefore(from)) continue;
                record Ours(String method, long amount) { }
                var ours = jdbc.query(one.incoming() ? "SELECT method,charged_xaf FROM payment WHERE gate_hash=? AND provider=? AND provider_reference=?"
                        : "SELECT method,amount_xaf FROM withdrawal WHERE gate_hash=? AND provider=? AND provider_reference=?",
                        (rs, n) -> new Ours(rs.getString(1), rs.getLong(2)), gate, provider.name(), one.reference());
                if (ours.size() != 1 || !ours.getFirst().method.matches("cm\\.(mtn|orange)")) continue;
                compared++;
                String method = ours.getFirst().method;
                long amount = ours.getFirst().amount, expected = cost(applied.rates(), one.incoming(), method, amount), taken = one.feeXaf();
                if (Math.abs(taken - expected) <= ROUNDING_XAF) continue;
                // The list already explains it: either he was told and said no, or it is about to be read a second time.
                if (announced != null && Math.abs(taken - cost(announced, one.incoming(), method, amount)) <= ROUNDING_XAF) continue;
                String summary = nameOf(provider.name()) + " a pris " + ProviderRates.francs(taken) + " sur un " + (one.incoming() ? "paiement" : "retrait") + " de "
                        + ProviderRates.francs(amount) + " par " + ("cm.mtn".equals(method) ? "MTN" : "Orange") + ", au lieu de " + ProviderRates.francs(expected) + ".";
                return new int[] { compared, write("payment", null, one.incoming(), method, amount, expected, taken, summary, now) };
            }
            next = answer.next();
            if (next == null) break;
        }
        return new int[] { compared, 0 };
    }
    private static long cost(ProviderRates rates, boolean incoming, String method, long amount) {
        return incoming ? rates.collectCost(method, amount) : rates.payoutCost(method, amount);
    }

    // ---- The differences ----

    private int write(String source, String rates, Boolean incoming, String method, Long amount, Long expected, Long taken, String summary, Instant now) {
        // Another server that found it at the same moment: its line exists, this one adds nothing.
        return jdbc.update("INSERT IGNORE INTO provider_rates_notice (gate_hash,id,provider,source,rates,incoming,method,amount_xaf,expected_xaf,taken_xaf,summary,state,open_marker,found_at) "
                + "VALUES (?,?,?,?,?,?,?,?,?,?,?,'open',1,?)", gate, UUID.randomUUID().toString(), provider.name(), source, rates, incoming, method, amount, expected, taken,
                summary.length() > 200 ? summary.substring(0, 199) + "…" : summary, sql(now));
    }
    private void gone(Notice open, Instant now) {
        if (open != null) jdbc.update("UPDATE provider_rates_notice SET state='gone',open_marker=NULL,closed_at=? WHERE gate_hash=? AND id=? AND state='open'", sql(now), gate, open.id);
    }
    private Notice open(String source) { return open(jdbc, gate, provider.name(), source); }

    private static Notice open(JdbcTemplate jdbc, String gate, String provider, String source) {
        var rows = jdbc.query("SELECT id,source,rates,incoming,method,amount_xaf,expected_xaf,taken_xaf,found_at FROM provider_rates_notice "
                + "WHERE gate_hash=? AND provider=? AND source=? AND state='open'", (rs, n) -> new Notice(rs.getString(1), rs.getString(2), rs.getString(3),
                        rs.getObject(4) == null ? null : rs.getBoolean(4), rs.getString(5), rs.getObject(6, Long.class), rs.getObject(7, Long.class),
                        rs.getObject(8, Long.class), instant(rs.getObject(9, LocalDateTime.class))), gate, provider, source);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** What waits for an answer: the announced rates first, they explain the rest. */
    public static Notice open(JdbcTemplate jdbc, String gate, String provider) {
        Notice listed = open(jdbc, gate, provider, "list");
        return listed != null ? listed : open(jdbc, gate, provider, "payment");
    }
    /** When the price list was last read, or null. */
    public static Instant readAt(JdbcTemplate jdbc, String gate, String provider) {
        var rows = jdbc.query("SELECT last_at FROM provider_rates_read WHERE gate_hash=? AND provider=?", (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, provider);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    /** Somebody answered with {@code counted}, the rates that apply from now on; {@code changed}: they were others before. */
    public static void answered(JdbcTemplate jdbc, String gate, String provider, ProviderRates counted, boolean changed, Instant now, String actor) {
        jdbc.update("UPDATE provider_rates_notice SET state=IF(? AND (source='payment' OR rates=?),'applied','kept'),open_marker=NULL,closed_at=?,closed_by=? "
                + "WHERE gate_hash=? AND provider=? AND state='open'", changed, counted.code(), sql(now), actor, gate, provider);
    }
    /** Somebody keeps the rates as they are; false when this difference no longer waits. */
    public static boolean kept(JdbcTemplate jdbc, String gate, String provider, String id, Instant now, String actor) {
        return jdbc.update("UPDATE provider_rates_notice SET state='kept',open_marker=NULL,closed_at=?,closed_by=? WHERE gate_hash=? AND provider=? AND id=? AND state='open'",
                sql(now), actor, gate, provider, id) == 1;
    }

    // ---- The founder's e-mail ----

    private boolean tell(Instant now) {
        Notice open = open(jdbc, gate, provider.name());
        if (open == null || jdbc.queryForList("SELECT 1 FROM provider_rates_notice WHERE gate_hash=? AND id=? AND state='open' AND told_at IS NULL", Integer.class, gate, open.id).isEmpty()) return false;
        String name = nameOf(provider.name());
        ProviderRates counted = RatesInForce.of(jdbc, gate, provider.name()), listed = open.rates == null ? null : ProviderRates.parse(open.rates);
        String text = listed != null
                ? name + " ne prend plus les mêmes frais qu’avant.\n\n" + String.join("\n", changes(counted, listed)) + "\n\n" + example(name, counted, listed)
                : name + " a pris autre chose que prévu : " + ProviderRates.francs(open.takenXaf) + " sur un " + (open.incoming ? "paiement" : "retrait") + " de "
                        + ProviderRates.francs(open.amountXaf) + " par " + ("cm.mtn".equals(open.method) ? "MTN" : "Orange") + ", au lieu de " + ProviderRates.francs(open.expectedXaf)
                        + ".\n\nSes tarifs ont peut-être changé. Regarde-les dans ton compte " + name + ".";
        text += "\n\nRien n’a changé dans Ouimoon : ni les prix, ni les retraits.\n\nOuvre l’administration, section « Interrupteurs », partie « Frais de " + name + " ». "
                + (listed != null ? "Les nouveaux frais de retrait y sont déjà calculés : tu les appliques en un bouton, ou tu gardes les tiens."
                        : "Tu peux y écrire les nouveaux tarifs : les frais de retrait se calculent tout seuls.");
        boolean told = notices.tell(FounderNotices.Kind.PROVIDER_RATES, Duration.ofMinutes(10), name + (listed != null ? " a changé ses frais" : " a pris des frais différents"), text);
        if (told) jdbc.update("UPDATE provider_rates_notice SET told_at=? WHERE gate_hash=? AND id=?", sql(now), gate, open.id);
        return told;
    }

    /** What it means in francs, on a usual payment and a usual withdrawal, by the network whose price moved most. */
    private static String example(String name, ProviderRates before, ProviderRates after) {
        var lines = new ArrayList<String>();
        for (boolean incoming : new boolean[] { true, false }) for (long amount : incoming ? new long[] { 1_000, 5_000 } : new long[] { 10_000, 50_000 }) {
            String most = Math.abs(cost(after, incoming, "cm.orange", amount) - cost(before, incoming, "cm.orange", amount))
                    > Math.abs(cost(after, incoming, "cm.mtn", amount) - cost(before, incoming, "cm.mtn", amount)) ? "cm.orange" : "cm.mtn";
            long was = cost(before, incoming, most, amount), is = cost(after, incoming, most, amount);
            if (was == is) continue;
            lines.add("Sur un " + (incoming ? "paiement" : "retrait") + " de " + ProviderRates.francs(amount) + " par " + ("cm.mtn".equals(most) ? "MTN" : "Orange") + ", " + name + " prend "
                    + ProviderRates.francs(is) + " au lieu de " + ProviderRates.francs(was) + " : " + ProviderRates.francs(Math.abs(is - was)) + (is > was ? " de perdus pour toi." : " de gagnés pour toi."));
        }
        return String.join("\n", lines);
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "ProviderRateWatch[REDACTED]"; }
}
