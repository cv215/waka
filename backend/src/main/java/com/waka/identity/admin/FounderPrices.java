package com.waka.identity.admin;

import com.waka.finance.ProviderRates;
import com.waka.finance.RatesInForce;
import com.waka.controls.AppControls;
import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import com.waka.pricing.infrastructure.JdbcFareScheduleRepository;
import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 21 December 2026 (« Les trois blocs »): the city prices of the seats and of the VIP, up or down by a whole
 * percentage of those on sale, looked at before they are confirmed, and the prices before given back in one touch. A new
 * grid is published under a new name; none is ever changed or erased, so a price already given, a ride under way and its
 * shares keep their own. Above the price the commission was made for, half of a rise goes to the driver, half to Ouimoon, as
 * for his +20 % and +10 %; below it, each keeps his usual part of the price. In every case Ouimoon never keeps more than the
 * ceiling of the first grid (15 %: « 85 % partout », 25 December 2026). The shares depend on the price alone, never on
 * the way it was reached, and the first prices (launch-v11 since 30 December 2026) come back in one touch. Every price stays
 * between half and twice the first one, and no seat goes under the cheapest of them (300 F; first 250 F: « le prix minimal devra monter à
 * 250 meme pour une courte distance »): a slip of the finger never sells a ride for nothing. CONTROLS only, with
 * the limits, the history and the audit of {@link FounderControls}.
 */
public final class FounderPrices {
    /** The trips shown, in kilometres. */
    static final List<String> TRIPS = List.of("1.5", "4.5", "8", "15", "30", "60");

    /** One trip: the prices, each party's part, and what is left to Ouimoon once the payment is paid for (may be negative). */
    public record TripPrice(String kilometres, long seatXaf, long seatDriverXaf, long seatOuimoonXaf, long seatLeftXaf, long vipXaf, long vipDriverXaf,
            long vipOuimoonXaf, long vipLeftXaf, double vipInSeats) { }
    public record PricesView(String version, String previousVersion, Instant changedAt, List<TripPrice> trips, int minPercent, int maxPercent,
            int changesLeftToday) { }
    public record Preview(String from, int seatPercent, int vipPercent, List<TripPrice> before, List<TripPrice> after) { }

    private final PersistentAdminService admin;
    private final FounderControls controls;
    private final JdbcFareScheduleRepository fares;
    private final JdbcTemplate jdbc;
    private final String gate, provider;
    private final PricingEngine engine = new PricingEngine();

    /** {@code provider}: the one whose fee is taken off each ride. */
    public FounderPrices(PersistentAdminService admin, FounderControls controls, JdbcFareScheduleRepository fares, String provider) {
        this.admin = Objects.requireNonNull(admin);
        this.controls = Objects.requireNonNull(controls);
        this.fares = Objects.requireNonNull(fares);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.provider = Objects.requireNonNull(provider);
    }

    public PricesView view(char[] token, String client, char[] adminToken) {
        return read(token, client, adminToken, session -> {
            Sold sold = sold(false);
            return new PricesView(sold.version, sold.previous, sold.changedAt, trips(fares.findByVersion(sold.version)), FareSchedule.MIN_PERCENT,
                    FareSchedule.MAX_PERCENT, controls.changesLeft(session.serverTime(), session.accountId().toString()));
        });
    }

    /** What {@link #change} would sell; nothing is kept. */
    public Preview preview(char[] token, String client, char[] adminToken, String from, int seatPercent, int vipPercent) {
        return read(token, client, adminToken, session -> {
            Sold sold = sold(false);
            if (!sold.version.equals(from)) throw new AdminException(AdminException.Code.PRICES_CHANGED);
            FareSchedule now = fares.findByVersion(sold.version);
            return new Preview(from, seatPercent, vipPercent, trips(now), trips(adjusted(now, "apercu", seatPercent, vipPercent)));
        });
    }

    /** {@code from}: the grid he was looking at; another one on sale meanwhile is PRICES_CHANGED. */
    public PricesView change(char[] token, String client, char[] adminToken, UUID key, String from, int seatPercent, int vipPercent) {
        controls.change(token, client, adminToken, key, "prices", from + "|" + seatPercent + "|" + vipPercent, (now, actor) -> {
            Sold sold = sold(true);
            if (!sold.version.equals(from)) return FounderControls.Step.refused(AdminException.Code.PRICES_CHANGED);
            if (seatPercent == 0 && vipPercent == 0) return FounderControls.Step.NOTHING;
            String version = "prix-" + DateTimeFormatter.ofPattern("yyyyMMdd-HHmm").format(now.atOffset(ZoneOffset.UTC)) + "-" + UUID.randomUUID().toString().substring(0, 8);
            FareSchedule next;
            try { next = adjusted(fares.findByVersion(sold.version), version, seatPercent, vipPercent); }
            catch (AdminException refused) { return FounderControls.Step.refused(refused.code()); }
            return FounderControls.Step.of("seats:" + seatPercent + ":vip:" + vipPercent + ":" + version, "PRICES_CHANGED", "fare_schedule", version,
                    "SEATS_" + seatPercent + "_VIP_" + vipPercent, () -> { fares.publish(next); sell(version, sold.version, now, actor); });
        });
        return view(token, client, adminToken);
    }

    /** The prices sold before the last change, on sale again; asked twice, it comes back to the first ones. */
    public PricesView restore(char[] token, String client, char[] adminToken, UUID key, String from) {
        controls.change(token, client, adminToken, key, "prices", "restore|" + from, (now, actor) -> {
            Sold sold = sold(true);
            if (!sold.version.equals(from)) return FounderControls.Step.refused(AdminException.Code.PRICES_CHANGED);
            if (sold.previous == null) return FounderControls.Step.NOTHING;
            return FounderControls.Step.of("restored:" + sold.previous, "PRICES_RESTORED", "fare_schedule", sold.previous, "FOUNDER_CHOICE",
                    () -> sell(sold.previous, sold.version, now, actor));
        });
        return view(token, client, adminToken);
    }

    /** The first prices ({@link AppControls#DEFAULT_FARES}, 30 December 2026), on sale again however many changes came after. */
    public PricesView first(char[] token, String client, char[] adminToken, UUID key, String from) {
        controls.change(token, client, adminToken, key, "prices", "first|" + from, (now, actor) -> {
            Sold sold = sold(true);
            if (!sold.version.equals(from)) return FounderControls.Step.refused(AdminException.Code.PRICES_CHANGED);
            if (sold.version.equals(AppControls.DEFAULT_FARES)) return FounderControls.Step.NOTHING;
            return FounderControls.Step.of("restored:" + AppControls.DEFAULT_FARES, "PRICES_RESTORED", "fare_schedule", AppControls.DEFAULT_FARES,
                    "FOUNDER_CHOICE", () -> sell(AppControls.DEFAULT_FARES, sold.version, now, actor));
        });
        return view(token, client, adminToken);
    }

    private void sell(String version, String previous, Instant now, String actor) {
        jdbc.update("INSERT INTO fare_choice (gate_hash,version,previous_version,changed_at,changed_by) VALUES (?,?,?,?,?) "
                + "ON DUPLICATE KEY UPDATE version=?,previous_version=?,changed_at=?,changed_by=?", gate, version, previous, sql(now), actor,
                version, previous, sql(now), actor);
    }

    /** A grid with every price between half and twice its first price, no seat under the cheapest, the VIP always dearer than the seat. */
    private FareSchedule adjusted(FareSchedule now, String version, int seatPercent, int vipPercent) {
        if (seatPercent < FareSchedule.MIN_PERCENT || seatPercent > FareSchedule.MAX_PERCENT || vipPercent < FareSchedule.MIN_PERCENT
                || vipPercent > FareSchedule.MAX_PERCENT) throw new AdminException(AdminException.Code.SETTING_OUT_OF_RANGE);
        FareSchedule first = fares.findByVersion(AppControls.DEFAULT_FARES), next;
        try { next = now.adjusted(version, seatPercent, vipPercent, first); }
        catch (PricingException impossible) { throw new AdminException(AdminException.Code.PRICES_OUT_OF_RANGE); }
        for (FareBand band : next.bands()) {
            FareBand known = first.bands().stream().filter(b -> b.id().equals(band.id())).findFirst().orElse(null);
            if (known == null || !within(band.unitPriceXaf(), known.unitPriceXaf()) || !within(band.vipPriceXaf(), known.vipPriceXaf())) {
                throw new AdminException(AdminException.Code.PRICES_OUT_OF_RANGE);
            }
        }
        return next;
    }
    private static boolean within(int price, int known) { return price * 2 >= known && price <= known * 2; }

    /** The rides of the table at the prices on sale, with what the provider would take at these rates (K108). */
    List<TripPrice> onSale(ProviderRates rates) { return trips(fares.findByVersion(sold(false).version), rates); }

    private List<TripPrice> trips(FareSchedule grid) { return trips(grid, RatesInForce.of(jdbc, gate, provider)); }
    private List<TripPrice> trips(FareSchedule grid, ProviderRates rates) {
        return TRIPS.stream().filter(km -> new BigDecimal(km).movePointRight(3).intValueExact() <= grid.lastMetre()).map(km -> {
            BigDecimal metres = new BigDecimal(km).movePointRight(3);
            FareCalculation seat = engine.shared(grid, metres, 1, false, false), vip = engine.vip(grid, metres, false, false);
            return new TripPrice(km, seat.priceXaf(), seat.driverXaf(), seat.commissionXaf(), left(seat, rates), vip.priceXaf(), vip.driverXaf(),
                    vip.commissionXaf(), left(vip, rates), Math.round(vip.priceXaf() * 10.0 / seat.priceXaf()) / 10.0);
        }).toList();
    }
    /** What SasPay keeps of the payment is taken from Ouimoon's part. */
    private static long left(FareCalculation fare, ProviderRates rates) {
        return fare.commissionXaf() - rates.collectCost(fare.priceXaf());
    }

    private record Sold(String version, String previous, Instant changedAt) { }
    private Sold sold(boolean locked) {
        var rows = jdbc.query("SELECT version,previous_version,changed_at FROM fare_choice WHERE gate_hash=?" + (locked ? " FOR UPDATE" : ""),
                (rs, n) -> new Sold(rs.getString(1), rs.getString(2), rs.getObject(3, LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate);
        return rows.isEmpty() ? new Sold(AppControls.DEFAULT_FARES, null, null) : rows.getFirst();
    }

    <T> T read(char[] token, String client, char[] adminToken,
            java.util.function.Function<com.waka.identity.session.PersistentSessionService.AuthenticatedSession, T> reading) {
        AdminException[] refusal = new AdminException[1];
        T value = admin.withAdmin(token, client, adminToken, AdminFunction.CONTROLS, (session, context) -> {
            try { return reading.apply(session); }
            catch (AdminException refused) { refusal[0] = refused; return null; }
        }, code -> { refusal[0] = new AdminException(code); return null; });
        if (refusal[0] != null) throw refusal[0];
        return value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "FounderPrices[REDACTED]"; }
}
