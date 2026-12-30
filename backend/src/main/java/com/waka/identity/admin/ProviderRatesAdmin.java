package com.waka.identity.admin;

import com.waka.finance.PaymentProvider;
import com.waka.finance.ProviderRateWatch;
import com.waka.finance.ProviderRates;
import com.waka.finance.RatesInForce;
import com.waka.finance.WithdrawalMinimum;
import java.time.Instant;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K108 (founder, 30 December 2026: « le mettre dans l'app pour recalculer au cas où », « Prévenir, je valide », « Les
 * retraits seulement »): the rates of the payment provider, those Ouimoon counts with and those it announces, with what each
 * makes of a withdrawal and of a ride. CONTROLS only, by the rules of {@link FounderControls#change}: one key, one change,
 * forty a day, a line of history and of audit. Applying them changes what the next withdrawals cost and nothing else: the
 * rides keep their prices, a withdrawal already asked keeps its fee.
 */
public final class ProviderRatesAdmin {
    /**
     * The withdrawal prices that follow are null when these rates cannot be applied here ({@code usable} false). {@code leastXaf}:
     * the smallest withdrawal that still brings something with them, null when they are out of bounds altogether; over the
     * minimum of the moment, that minimum has to be raised first.
     */
    public record Rates(String code, ProviderRates.In mtnIn, ProviderRates.In orangeIn, ProviderRates.Out mtnOut, ProviderRates.Out orangeOut, boolean usable, Integer leastXaf,
            ProviderRates.Price earningsMtn, ProviderRates.Price earningsOrange, ProviderRates.Price creditMtn, ProviderRates.Price creditOrange) {
        static Rates of(ProviderRates r, boolean usable) {
            return new Rates(r.code(), r.mtnIn(), r.orangeIn(), r.mtnOut(), r.orangeOut(), usable, r.bounded() ? r.leastWithdrawalXaf() : null, usable ? r.price("earnings", "cm.mtn") : null,
                    usable ? r.price("earnings", "cm.orange") : null, usable ? r.price("credit", "cm.mtn") : null, usable ? r.price("credit", "cm.orange") : null);
        }
    }
    /** {@code source}: « list », with {@code rates}; « payment », with the operation on which something else was taken. */
    public record Notice(UUID id, String source, Rates rates, Boolean incoming, String method, Long amountXaf, Long expectedXaf, Long takenXaf, Instant foundAt) { }
    /** What is left to Ouimoon of a city ride once the provider is paid; {@code next…}: with the other rates, null without any. */
    public record Ride(String km, long seatPriceXaf, long seatLeftXaf, Long seatNextXaf, long vipPriceXaf, long vipLeftXaf, Long vipNextXaf) { }
    /**
     * {@code listed}: the provider gives its rates by itself; {@code readAt}: when they were last read. {@code compared}: it says
     * what it took on each operation. {@code listSilentSince}, {@code feesSilentSince}: since when it no longer does. {@code version}:
     * given back with an answer.
     */
    public record RatesView(String providerName, boolean listed, boolean compared, Instant readAt, Instant listSilentSince, Instant feesSilentSince, String version, Instant appliedAt, Rates inForce, Notice notice, List<Ride> rides,
            int changesLeft) { }
    public record Preview(Rates rates, List<Ride> rides) { }

    private final PersistentAdminService admin;
    private final FounderControls controls;
    private final FounderPrices prices;
    private final String provider;
    private final boolean listed, compared;
    private final JdbcTemplate jdbc;
    private final String gate;

    public ProviderRatesAdmin(PersistentAdminService admin, FounderControls controls, FounderPrices prices, PaymentProvider provider) {
        this.admin = Objects.requireNonNull(admin);
        this.controls = Objects.requireNonNull(controls);
        this.prices = Objects.requireNonNull(prices);
        this.provider = provider.name();
        this.listed = provider.givesRates();
        this.compared = provider.givesFees();
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public RatesView view(char[] token, String client, char[] adminToken) {
        return prices.read(token, client, adminToken, session -> {
            var counted = RatesInForce.last(jdbc, gate, provider);
            var open = ProviderRateWatch.open(jdbc, gate, provider);
            ProviderRates announced = open == null || open.rates() == null ? null : ProviderRates.parse(open.rates());
            Notice notice = open == null ? null : new Notice(UUID.fromString(open.id()), open.source(), announced == null ? null : Rates.of(announced, usable(announced)), open.incoming(),
                    open.method(), open.amountXaf(), open.expectedXaf(), open.takenXaf(), open.foundAt());
            var heard = ProviderRateWatch.heard(jdbc, gate, provider);
            return new RatesView(ProviderRateWatch.nameOf(provider), listed, compared, heard.readAt(), heard.listSilentSince(), heard.feesSilentSince(), version(counted, open), counted.at(),
                    Rates.of(counted.rates(), true), notice, rides(counted.rates(), announced != null && announced.bounded() ? announced : null), controls.changesLeft(session.serverTime(), session.accountId().toString()));
        });
    }

    /** What these rates would make of the withdrawals and of the rides, or the minimum to raise first; nothing is kept. */
    public Preview preview(char[] token, String client, char[] adminToken, String code) {
        return prices.read(token, client, adminToken, session -> {
            ProviderRates asked = ProviderRates.parse(code);
            if (asked == null || !asked.bounded()) throw new AdminException(AdminException.Code.SETTING_OUT_OF_RANGE);
            return new Preview(Rates.of(asked, usable(asked)), rides(RatesInForce.of(jdbc, gate, provider), asked));
        });
    }

    /** The rates that apply and the difference that waits: an answer is only good for what was on the screen. */
    private static String version(RatesInForce.Applied counted, ProviderRateWatch.Notice open) { return counted.id() + (open == null ? "" : "." + open.id()); }

    /** {@code from}: the version he was looking at; other rates applied meanwhile, or another difference, are PRICES_CHANGED. */
    public RatesView apply(char[] token, String client, char[] adminToken, UUID key, String from, String code) {
        controls.change(token, client, adminToken, key, "provider_rates", from + "|" + code, (now, actor) -> {
            var counted = RatesInForce.last(jdbc, gate, provider, true);
            var open = ProviderRateWatch.open(jdbc, gate, provider);
            if (!version(counted, open).equals(from)) return FounderControls.Step.refused(AdminException.Code.PRICES_CHANGED);
            ProviderRates asked;
            try { asked = usable(code); } catch (AdminException refused) { return FounderControls.Step.refused(refused.code()); }
            boolean same = asked.equals(counted.rates());
            if (same && open == null) return FounderControls.Step.NOTHING;
            return FounderControls.Step.of(provider + ":" + (same ? "kept" : asked.code()), same ? "PROVIDER_RATES_KEPT" : "PROVIDER_RATES_APPLIED", "provider_rates", provider, "FOUNDER_CHOICE", () -> {
                var heard = ProviderRateWatch.heard(jdbc, gate, provider);
                // A list read once is known all the same when it says what was already counted here.
                String known = heard.known() == null && counted.rates().code().equals(heard.rates()) ? heard.rates() : heard.known();
                if (!same) RatesInForce.apply(jdbc, gate, provider, asked, known, now, actor);
                ProviderRateWatch.answered(jdbc, gate, provider, asked, !same, now, actor);
            });
        });
        return view(token, client, adminToken);
    }

    /** « Garder mes tarifs »: this difference is answered, and is told again only when the provider moves again. */
    public RatesView keep(char[] token, String client, char[] adminToken, UUID key, UUID notice) {
        if (notice == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        controls.change(token, client, adminToken, key, "provider_rates", "keep|" + notice, (now, actor) -> {
            var open = ProviderRateWatch.open(jdbc, gate, provider);
            if (open == null || !open.id().equals(notice.toString())) return FounderControls.Step.refused(AdminException.Code.PRICES_CHANGED);
            return FounderControls.Step.of(provider + ":kept", "PROVIDER_RATES_KEPT", "provider_rates", provider, "FOUNDER_CHOICE",
                    () -> ProviderRateWatch.kept(jdbc, gate, provider, notice.toString(), now, actor));
        });
        return view(token, client, adminToken);
    }

    /** With the smallest withdrawal he chose: raised first when these rates would leave nothing of it. */
    private boolean usable(ProviderRates rates) { return rates.usable(WithdrawalMinimum.xaf(jdbc, gate)); }
    private ProviderRates usable(String code) {
        ProviderRates rates = ProviderRates.parse(code);
        if (rates == null || !usable(rates)) throw new AdminException(AdminException.Code.SETTING_OUT_OF_RANGE);
        return rates;
    }

    private List<Ride> rides(ProviderRates counted, ProviderRates next) {
        var now = prices.onSale(counted);
        var then = next == null ? null : prices.onSale(next);
        return java.util.stream.IntStream.range(0, now.size()).mapToObj(i -> {
            var ride = now.get(i);
            return new Ride(ride.kilometres(), ride.seatXaf(), ride.seatLeftXaf(), then == null ? null : then.get(i).seatLeftXaf(), ride.vipXaf(), ride.vipLeftXaf(),
                    then == null ? null : then.get(i).vipLeftXaf());
        }).toList();
    }
    @Override public String toString() { return "ProviderRatesAdmin[REDACTED]"; }
}
