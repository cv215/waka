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
 * the founder, and nothing else: no price, no balance and no withdrawal changes until somebody applies the new rates. When it
 * no longer says its prices, or never did, he is told that too: a watch that sees nothing must not look like good news.
 */
public final class ProviderRateWatch {
    /** An open difference. {@code rates}: what the provider announces (source « list »); else the operation that showed it. */
    public record Notice(String id, String source, String rates, Boolean incoming, String method, Long amountXaf, Long expectedXaf, Long takenXaf,
            Instant foundAt) { }
    /** For the server's journal. {@code listRead}: the price list was read; {@code operations}: whose fee was compared. */
    public record Round(boolean listRead, int operations, int opened, boolean told) { }
    /** {@code readAt}: the last time its price list was read, or null; {@code listSilentSince}, {@code feesSilentSince}: since when it no longer says it. */
    public record Heard(String rates, int times, Instant readAt, Instant listSilentSince, Instant feesSilentSince) {
        /** The price list, once it is sure enough to be told: a single reading is not. */
        public String known() { return times < 2 ? null : rates; }
    }
    private record Read(String rates, int times, Instant since, Instant last) { }
    /** A difference on one operation that somebody already accepted: on a larger sum it may be larger, up to twice as much. */
    private record Kept(boolean incoming, String method, long amount, long gap) {
        boolean covers(boolean incoming, String method, long amount, long gap) {
            return this.incoming == incoming && this.method.equals(method) && Long.signum(gap) == Long.signum(this.gap)
                    && Math.abs(gap) <= (amount <= this.amount ? Math.abs(this.gap)
                            : Math.min(2 * Math.abs(this.gap), Math.ceilDiv(Math.abs(this.gap) * amount, this.amount))) + ROUNDING_XAF;
        }
    }
    /** One operation whose fee is not the one counted here; {@code gap}: what it costs him more, or less. */
    private record Found(boolean incoming, String method, long amount, long expected, long taken) {
        long gap() { return taken - expected; }
    }

    static final Duration EVERY = Duration.ofHours(1), AGAIN = Duration.ofMinutes(15), RECENT = Duration.ofHours(2);
    /** Two readings closer than this are one: another server, or this one started again. */
    static final Duration APART = Duration.ofMinutes(10);
    /** Silent for this long, it is told; then once a week while it lasts. */
    static final Duration SILENT = Duration.ofHours(24), SILENT_AGAIN = Duration.ofDays(7);
    /** One operation without its fee is an oddity; still nothing this long after, it is a silence. */
    static final Duration UNSAID = Duration.ofHours(3);
    /** No other operation without its fee for this long: whatever it was is over. */
    static final Duration FORGOTTEN = Duration.ofDays(7);
    /** Two francs: each side may round a fraction its own way. */
    static final int ROUNDING_XAF = 2;
    private static final int MAX_PAGES = 10;

    private final JdbcTemplate jdbc;
    private final String gate;
    private final PaymentProvider provider;
    private final FounderNotices notices;
    private final Clock clock;
    private volatile Instant due = Instant.EPOCH;
    /** « true cm.mtn »: the operations whose fee it stopped saying. In memory: the database only says since when. */
    private final java.util.Set<String> unsaidOn = java.util.concurrent.ConcurrentHashMap.newKeySet();
    private volatile boolean resumed;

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
        // Another provider's question no longer has an answer here.
        jdbc.update("UPDATE provider_rates_notice SET state='gone',open_marker=NULL,closed_at=? WHERE gate_hash=? AND provider<>? AND state='open'", sql(now), gate, provider.name());
        ProviderUnavailable silent = null;
        ProviderRates listed = null;
        int opened = 0, operations = 0;
        boolean waits = false;
        try {
            listed = provider.rates();
            if (listed != null) {
                Read read = remember(listed.code(), now);
                opened += settle(listed, read, now);
                var applied = RatesInForce.last(jdbc, gate, provider.name());
                waits = read.times < 2 && !listed.equals(applied.rates()) && !read.rates.equals(applied.listed());
            } else if (provider.givesRates()) throw new ProviderUnavailable("RATES_EMPTY");
        } catch (ProviderUnavailable failure) { silent = failure; }
        catch (RuntimeException failure) { silent = new ProviderUnavailable(failure.getClass().getSimpleName()); }
        if (silent != null) jdbc.update("INSERT INTO provider_rates_read (gate_hash,provider,times,silent_since) VALUES (?,?,0,?) "
                + "ON DUPLICATE KEY UPDATE silent_since=COALESCE(silent_since,?)", gate, provider.name(), sql(now), sql(now));
        try {
            int[] compared = compare(now);
            operations = compared[0];
            opened += compared[1];
            jdbc.update("UPDATE provider_rates_read SET operations_silent_since=NULL WHERE gate_hash=? AND provider=? AND operations_silent_since IS NOT NULL", gate, provider.name());
        } catch (ProviderUnavailable | RuntimeException failure) {
            jdbc.update("INSERT INTO provider_rates_read (gate_hash,provider,times,operations_silent_since) VALUES (?,?,0,?) "
                    + "ON DUPLICATE KEY UPDATE operations_silent_since=COALESCE(operations_silent_since,?)", gate, provider.name(), sql(now), sql(now));
            if (silent == null) silent = failure instanceof ProviderUnavailable known ? known : new ProviderUnavailable(failure.getClass().getSimpleName());
        }
        boolean told = tell(now) | tellSilence(now);
        if (silent != null) throw silent;
        // Something new was read once: read again in a quarter of an hour, before anybody is told.
        if (!waits) due = now.plus(EVERY);
        return new Round(listed != null, operations, opened, told);
    }

    // ---- What the provider announces ----

    private Read remember(String rates, Instant now) {
        Read before = read();
        if (before != null && before.rates.equals(rates)) {
            int one = before.last.isAfter(now.minus(APART)) ? 0 : 1;
            jdbc.update("UPDATE provider_rates_read SET times=LEAST(times+?,1000000),last_at=?,silent_since=NULL WHERE gate_hash=? AND provider=? AND rates=?",
                    one, one == 0 ? sql(before.last) : sql(now), gate, provider.name(), rates);
            return new Read(rates, before.times + one, before.since, now);
        }
        jdbc.update("INSERT INTO provider_rates_read (gate_hash,provider,rates,times,since_at,last_at) VALUES (?,?,?,1,?,?) "
                + "ON DUPLICATE KEY UPDATE rates=?,times=1,since_at=?,last_at=?,silent_since=NULL", gate, provider.name(), rates, sql(now), sql(now), rates, sql(now), sql(now));
        return new Read(rates, 1, now, now);
    }
    /** The last price list read, or null when none ever was. */
    private Read read() {
        var rows = jdbc.query("SELECT rates,times,since_at,last_at FROM provider_rates_read WHERE gate_hash=? AND provider=? AND rates IS NOT NULL",
                (rs, n) -> new Read(rs.getString(1), rs.getInt(2), instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(4, LocalDateTime.class))), gate, provider.name());
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Opens, replaces or ends the difference with the price list; how many were opened. */
    private int settle(ProviderRates listed, Read read, Instant now) {
        var applied = RatesInForce.last(jdbc, gate, provider.name());
        ProviderRates counted = applied.rates();
        Notice open = open("list");
        // The same, or what it already said when somebody wrote other rates by hand: nothing moved since.
        if (listed.equals(counted) || read.rates.equals(applied.listed())) { gone(open, now); return 0; }
        // Read twice before it is believed; the one already open says what was sure until then.
        if (read.times < 2 || open != null && open.rates.equals(read.rates)) return 0;
        gone(open, now);
        // He has already answered « no » to these, and the provider has not moved since.
        if (!jdbc.queryForList("SELECT 1 FROM provider_rates_notice WHERE gate_hash=? AND provider=? AND source='list' AND state='kept' AND rates=? AND closed_at>=? LIMIT 1",
                Integer.class, gate, provider.name(), read.rates, sql(read.since)).isEmpty()) return 0;
        // What was taken on an operation is explained by this: one question at a time.
        gone(open("payment"), now);
        // What he loses or wins first: it is what a phone shows, even when the rest is cut.
        var lines = new ArrayList<>(effects(counted, listed, 1));
        lines.addAll(changes(counted, listed));
        return write("list", read.rates, null, null, null, null, null, String.join(" ", lines), now);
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

    /** {operations compared, differences opened}. The list explains them while it waits for an answer; the difference that costs him most is told, and the one that waits gives way to a loss more than twice as large, whatever it is on. */
    private int[] compare(Instant now) throws ProviderUnavailable {
        if (open("list") != null) return new int[2];
        Notice open = open("payment");
        var applied = RatesInForce.last(jdbc, gate, provider.name());
        // « Garder »: the same difference is not asked again; a larger one, or on something else, is.
        var kept = jdbc.query("SELECT incoming,method,amount_xaf,taken_xaf-expected_xaf FROM provider_rates_notice WHERE gate_hash=? AND provider=? AND source='payment' AND state='kept' "
                + "AND closed_at>=? ORDER BY closed_at DESC LIMIT 100", (rs, n) -> new Kept(rs.getBoolean(1), rs.getString(2), rs.getLong(3), rs.getLong(4)),
                gate, provider.name(), sql(applied.at() == null ? Instant.EPOCH : applied.at()));
        Read read = read();
        ProviderRates announced = read == null ? null : ProviderRates.parse(read.rates);
        // Several tiers are written as the dearest one (ProviderRates#in): a cheaper sum then costs nothing more than expected.
        boolean byHand = applied.at() != null && !applied.rates().code().equals(applied.listed()) && (read == null || !applied.rates().code().equals(read.rates)), dearest = announced != null && !byHand && !provider.ratesExact();
        // Already known when somebody wrote these rates instead: it explains nothing any more.
        if (read != null && read.rates.equals(applied.listed())) announced = null;
        Instant from = now.minus(RECENT);
        if (applied.at() != null && applied.at().isAfter(from)) from = applied.at();
        String next = null;
        int compared = 0;
        var said = new java.util.HashSet<String>();
        var unsaid = new java.util.HashSet<String>();
        Found worst = null;
        for (int page = 0; page < MAX_PAGES; page++) {
            var answer = provider.operations(from, now, next);
            if (answer == null) return new int[2];
            for (var one : answer.operations()) {
                if (one.state() != State.SUCCEEDED || one.createdAt().isBefore(from)) continue;
                record Ours(String method, long amount) { }
                var ours = jdbc.query(one.incoming() ? "SELECT method,charged_xaf FROM payment WHERE gate_hash=? AND provider=? AND provider_reference=?"
                        : "SELECT method,amount_xaf FROM withdrawal WHERE gate_hash=? AND provider=? AND provider_reference=?",
                        (rs, n) -> new Ours(rs.getString(1), rs.getLong(2)), gate, provider.name(), one.reference());
                if (ours.size() != 1 || !ours.getFirst().method.matches("cm\\.(mtn|orange)")) continue;
                String method = ours.getFirst().method;
                if (one.feeXaf() == null) { unsaid.add(one.incoming() + " " + method); continue; }
                said.add(one.incoming() + " " + method);
                compared++;
                long amount = ours.getFirst().amount, expected = cost(applied.rates(), one.incoming(), method, amount), taken = one.feeXaf();
                if (Math.abs(taken - expected) <= ROUNDING_XAF || dearest && taken < expected) continue;
                // The list already explains it: either he was told and said no, or it is about to be read a second time.
                if (announced != null && Math.abs(taken - cost(announced, one.incoming(), method, amount)) <= ROUNDING_XAF) continue;
                if (open != null && taken - expected <= 2 * Math.max(0, open.takenXaf - open.expectedXaf) + ROUNDING_XAF) continue;
                if (kept.stream().anyMatch(before -> before.covers(one.incoming(), method, amount, taken - expected))) continue;
                Found found = new Found(one.incoming(), method, amount, expected, taken);
                // A loss before a gain, then the largest: once he has answered it, the smaller ones are not asked one after the other.
                if (worst == null || (found.gap() > 0 || worst.gap() > 0 ? found.gap() > worst.gap() : found.gap() < worst.gap())) worst = found;
            }
            next = answer.next();
            if (next == null) break;
        }
        // It lists our operations and no longer says what it took on some of them: withdrawals may be mute while payments are not.
        unsaid.removeAll(said);
        if (!resumed) {
            // Started again during a silence: on which operations is no longer known, each has to say its fee again.
            if (!jdbc.queryForList("SELECT 1 FROM provider_rates_read WHERE gate_hash=? AND provider=? AND fees_silent_since IS NOT NULL", Integer.class, gate, provider.name()).isEmpty())
                unsaidOn.addAll(List.of("true cm.mtn", "true cm.orange", "false cm.mtn", "false cm.orange"));
            resumed = true;
        }
        unsaidOn.removeAll(said);
        unsaidOn.addAll(unsaid);
        if (unsaid.isEmpty() && compared > 0) {
            if (jdbc.update("UPDATE provider_rates_read SET fees_silent_since=NULL,fees_unsaid_at=NULL WHERE gate_hash=? AND provider=? AND fees_silent_since IS NOT NULL AND (? OR fees_unsaid_at<=?)",
                    gate, provider.name(), unsaidOn.isEmpty(), sql(now.minus(FORGOTTEN))) == 1) unsaidOn.clear();
        } else if (!unsaid.isEmpty()) jdbc.update("INSERT INTO provider_rates_read (gate_hash,provider,times,fees_silent_since,fees_unsaid_at) VALUES (?,?,0,?,?) "
                + "ON DUPLICATE KEY UPDATE fees_silent_since=COALESCE(fees_silent_since,?),fees_unsaid_at=?", gate, provider.name(), sql(now), sql(now), sql(now), sql(now));
        if (worst == null) return new int[] { compared, 0 };
        String summary = nameOf(provider.name()) + " a pris " + ProviderRates.francs(worst.taken) + " sur un " + (worst.incoming ? "paiement" : "retrait") + " de "
                + ProviderRates.francs(worst.amount) + " par " + ("cm.mtn".equals(worst.method) ? "MTN" : "Orange") + ", au lieu de " + ProviderRates.francs(worst.expected) + ".";
        gone(open, now);
        return new int[] { compared, write("payment", null, worst.incoming, worst.method, worst.amount, worst.expected, worst.taken, summary, now) };
    }
    private static long cost(ProviderRates rates, boolean incoming, String method, long amount) {
        return incoming ? rates.collectCost(method, amount) : rates.payoutCost(method, amount);
    }

    // ---- The differences ----

    private int write(String source, String rates, Boolean incoming, String method, Long amount, Long expected, Long taken, String summary, Instant now) {
        try {
            return jdbc.update("INSERT INTO provider_rates_notice (gate_hash,id,provider,source,rates,incoming,method,amount_xaf,expected_xaf,taken_xaf,summary,state,open_marker,found_at) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?,'open',1,?)", gate, UUID.randomUUID().toString(), provider.name(), source, rates, incoming, method, amount, expected, taken,
                    summary.length() > 400 ? summary.substring(0, 399) + "…" : summary, sql(now));
        } catch (org.springframework.dao.DuplicateKeyException sameMoment) { return 0; } // another server found it too: its line exists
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
    /** What this provider last said by itself, and since when it no longer does. */
    public static Heard heard(JdbcTemplate jdbc, String gate, String provider) {
        var rows = jdbc.query("SELECT rates,times,last_at,silent_since,fees_silent_since,fees_unsaid_at,operations_silent_since FROM provider_rates_read WHERE gate_hash=? AND provider=?", (rs, n) -> {
            Instant unsaid = instant(rs.getObject(5, LocalDateTime.class)), again = instant(rs.getObject(6, LocalDateTime.class)), unread = instant(rs.getObject(7, LocalDateTime.class));
            if (unsaid != null && again.isBefore(unsaid.plus(UNSAID))) unsaid = null;
            return new Heard(rs.getString(1), rs.getInt(2), instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(4, LocalDateTime.class)),
                    unsaid == null || unread != null && unread.isBefore(unsaid) ? unread : unsaid);
        }, gate, provider);
        return rows.isEmpty() ? new Heard(null, 0, null, null, null) : rows.getFirst();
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
                ? name + " ne prend plus les mêmes frais qu’avant.\n\n" + String.join("\n", changes(counted, listed)) + "\n\n" + String.join("\n", effects(counted, listed, 2))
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

    /** Nothing says any more whether its rates are the right ones: the founder looks himself, and is told once a week while it lasts. */
    private boolean tellSilence(Instant now) {
        Heard heard = heard(jdbc, gate, provider.name());
        boolean list = heard.listSilentSince != null && !heard.listSilentSince.isAfter(now.minus(SILENT));
        // Seen without their fees a day apart: two of them the same afternoon, then nothing, is not a day of silence.
        boolean fees = heard.feesSilentSince != null && !heard.feesSilentSince.isAfter(now.minus(SILENT))
                && !jdbc.queryForList("SELECT 1 FROM provider_rates_read WHERE gate_hash=? AND provider=? AND (operations_silent_since<=? OR TIMESTAMPDIFF(SECOND,fees_silent_since,fees_unsaid_at)>=?)",
                        Integer.class, gate, provider.name(), sql(now.minus(SILENT)), SILENT.toSeconds()).isEmpty();
        if (!list && !fees) {
            // Heard again: a next silence is told at once, not at the end of the week.
            if (heard.listSilentSince == null && heard.feesSilentSince == null && notices.lastTold(FounderNotices.Kind.PROVIDER_RATES_SILENT).isAfter(now.minus(SILENT_AGAIN)))
                notices.over(FounderNotices.Kind.PROVIDER_RATES_SILENT);
            return false;
        }
        String name = nameOf(provider.name());
        return notices.tell(FounderNotices.Kind.PROVIDER_RATES_SILENT, SILENT_AGAIN, name + " ne dit plus ses frais", (list
                ? "Depuis plus de 24 heures, Ouimoon n’arrive pas à lire la liste de frais de " + name + "." + (fees ? " " + name + " ne dit pas non plus ce qu’il prend sur chaque opération." : "")
                : "Depuis plus de 24 heures, " + name + " ne dit plus ce qu’il prend sur chaque opération.")
                + "\n\nS’il change ses frais, Ouimoon pourrait ne pas le voir.\n\nRegarde-les dans ton compte " + name + ". S’ils ne sont plus les mêmes, écris-les dans l’administration, section "
                + "« Interrupteurs », partie « Frais de " + name + " » : les frais de retrait se calculent tout seuls.");
    }

    /** The usual sums first, then those where a change may hide: a fixed part that starts earlier, a least fee. */
    private static final long[] PAYMENTS = { 3_000, 1_000, 1_500, 2_000, 500, 10_000, 50_000, 200_000 }, WITHDRAWALS = { 10_000, 50_000, 2_000, 5_000, 1_000, 500, 200_000 };

    /** What it means in francs, on {@code most} payments and as many withdrawals, by the network whose price moved most; a loss and a gain when both exist. What he loses comes first. */
    private List<String> effects(ProviderRates before, ProviderRates after, int most) {
        var losses = new ArrayList<String>();
        var gains = new ArrayList<String>();
        for (boolean incoming : new boolean[] { true, false }) {
            String loss = null, gain = null;
            var moved = new ArrayList<String>();
            var amounts = new java.util.LinkedHashSet<Long>();
            for (long usual : incoming ? PAYMENTS : WITHDRAWALS) amounts.add(usual);
            // Up to this sum, one of the two has no fixed part yet.
            if (incoming) for (int above : new int[] { Math.max(before.mtnIn().aboveXaf(), after.mtnIn().aboveXaf()), Math.max(before.orangeIn().aboveXaf(), after.orangeIn().aboveXaf()) })
                if (above > 0) amounts.add((long) above);
            for (long amount : amounts) {
                long mtn = cost(after, incoming, "cm.mtn", amount) - cost(before, incoming, "cm.mtn", amount), orange = cost(after, incoming, "cm.orange", amount) - cost(before, incoming, "cm.orange", amount);
                if (mtn == 0 && orange == 0) continue;
                moved.add(effect(before, after, incoming, Math.abs(orange) > Math.abs(mtn) ? "cm.orange" : "cm.mtn", amount));
                if (loss == null && Math.max(mtn, orange) > 0) loss = effect(before, after, incoming, orange > mtn ? "cm.orange" : "cm.mtn", amount);
                if (gain == null && Math.min(mtn, orange) < 0) gain = effect(before, after, incoming, orange < mtn ? "cm.orange" : "cm.mtn", amount);
            }
            // Small sums, or one network, may win while the others lose: saying only one of the two would mislead him.
            if (loss != null && gain != null) { losses.add(loss); gains.add(gain); }
            else (loss != null ? losses : gains).addAll(moved.subList(0, Math.min(most, moved.size())));
        }
        losses.addAll(gains);
        return losses;
    }
    private String effect(ProviderRates before, ProviderRates after, boolean incoming, String method, long amount) {
        long was = cost(before, incoming, method, amount), is = cost(after, incoming, method, amount);
        return "Sur un " + (incoming ? "paiement" : "retrait") + " de " + ProviderRates.francs(amount) + " par " + ("cm.mtn".equals(method) ? "MTN" : "Orange") + ", " + nameOf(provider.name()) + " prend "
                + ProviderRates.francs(is) + " au lieu de " + ProviderRates.francs(was) + " : " + ProviderRates.francs(Math.abs(is - was)) + (is > was ? " de perdus pour toi." : " de gagnés pour toi.");
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "ProviderRateWatch[REDACTED]"; }
}
