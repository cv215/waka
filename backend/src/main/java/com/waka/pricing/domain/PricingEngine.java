package com.waka.pricing.domain;

import java.math.BigDecimal;
import java.util.Objects;

/** R03/R04 uniquement. Aucun acces reseau, compte, paiement ou droit accorde ici. */
public final class PricingEngine {
    public FareCalculation shared(FareSchedule schedule, BigDecimal distanceMetres, int paidSeats,
            boolean payerReferrerEligible, boolean driverReferrerEligible) {
        if (paidSeats < 1 || paidSeats > 5) {
            throw new PricingException(PricingException.Code.INVALID_SHARED_SEATS);
        }
        Objects.requireNonNull(schedule, "fareSchedule");
        FareBand band = schedule.bandAt(schedule.roundedDistance(distanceMetres));
        return calculate(schedule, distanceMetres, FareCalculation.Mode.SHARED, paidSeats, 1, band.unitPriceXaf(), band.commissionBaseXaf(), 0,
                paidSeats, schedule.seatPayerReferralXaf(), schedule.seatDriverReferralXaf(), payerReferrerEligible, driverReferrerEligible);
    }

    /**
     * Aucun nombre d'occupants. Le coefficient m du VIP est 25/2 dans les grilles d'origine ; depuis
     * launch-v3 il vaut V/p, ou V est le prix VIP ecrit dans la tranche : le prix est donc exactement V
     * et la commission garde la formule R03, m x (p + 300) / 15. Depuis launch-v6, p est le prix de place d'avant la
     * hausse (la base de la tranche) : ni le prix VIP, ni sa commission, ni la part du chauffeur ne bougent.
     * Depuis launch-v7 (fondateur, 21 decembre 2026 : « VIP + 10% », « Moitie-moitie »), la commission VIP est celle
     * du prix VIP d'avant la hausse, plus la moitie de la hausse : m = Vb/p pour R03, puis (V - Vb) / 2, un seul arrondi.
     */
    public FareCalculation vip(FareSchedule schedule, BigDecimal distanceMetres,
            boolean payerReferrerEligible, boolean driverReferrerEligible) {
        Objects.requireNonNull(schedule, "fareSchedule");
        FareBand band = schedule.bandAt(schedule.roundedDistance(distanceMetres));
        boolean written = band.vipPriceXaf() != null;
        return calculate(schedule, distanceMetres, FareCalculation.Mode.VIP,
                written ? band.vipPriceXaf() : 25, written ? band.vipRuleUnitXaf() : 2, band.vipRuleUnitXaf(), band.vipRuleUnitXaf(),
                written ? band.vipPriceXaf() - band.vipBaseXaf() : 0,
                schedule.vipReferralUnits(), FareSchedule.ORIGINAL_PAYER_REFERRAL_XAF,
                FareSchedule.ORIGINAL_DRIVER_REFERRAL_XAF, payerReferrerEligible, driverReferrerEligible);
    }

    /** Une voiture entiere a n'importe quelle distance : ce que paie le client, ce que garde Ouimoon, ce que touche le chauffeur. */
    public record LongVip(int distanceMetres, long priceXaf, long commissionXaf, long driverXaf) { }

    /** Au-dela, le chauffeur n'est plus dans le pays : aucun prix. */
    public static final int LONGEST_VIP_METRES = 2_000_000;

    /**
     * Le retour paye d'un objet oublie (fondateur, 31 decembre 2026 : « Prix VIP, aller simple », puis « Calculer le prix quand
     * meme » quand le chauffeur est loin). Jusqu'a la derniere borne de la grille, exactement le prix et les parts du VIP.
     * Au-dela, le prix continue au meme rythme que ses dernieres tranches : une marche de plus tous les {@code width} metres,
     * de la hausse moyenne des huit dernieres ; le chauffeur garde la meme part que dans la derniere tranche.
     */
    public LongVip vipAnyDistance(FareSchedule schedule, BigDecimal distanceMetres) {
        Objects.requireNonNull(schedule, "fareSchedule");
        if (distanceMetres == null || distanceMetres.signum() < 0) throw new PricingException(PricingException.Code.INVALID_DISTANCE);
        int lastMetre = schedule.lastMetre();
        if (distanceMetres.compareTo(BigDecimal.valueOf(lastMetre).add(new BigDecimal("0.5"))) < 0) {
            FareCalculation fare = vip(schedule, distanceMetres, false, false);
            return new LongVip(fare.distanceMetres(), fare.priceXaf(), fare.commissionXaf(), fare.driverXaf());
        }
        if (distanceMetres.compareTo(BigDecimal.valueOf(LONGEST_VIP_METRES)) > 0) {
            throw new PricingException(PricingException.Code.DISTANCE_OUT_OF_RANGE);
        }
        int metres = distanceMetres.setScale(0, java.math.RoundingMode.HALF_UP).intValueExact();
        var bands = schedule.bands();
        FareBand last = bands.getLast(), whole = bands.size() > 1 ? bands.get(bands.size() - 2) : last;
        int width = whole.upperMetres() - whole.lowerMetres();
        FareBand before = bands.stream().filter(b -> b.lowerMetres() >= last.lowerMetres() - 8 * width).findFirst().orElse(last);
        FareCalculation atTheEnd = vip(schedule, BigDecimal.valueOf(lastMetre), false, false);
        long price = atTheEnd.priceXaf();
        if (before != last) {
            long rise = price - vip(schedule, BigDecimal.valueOf((before.lowerMetres() + before.upperMetres()) / 2), false, false).priceXaf();
            long steps = (metres - last.lowerMetres()) / width;
            // Arrondi a 10 F, comme les prix changes en pourcentage depuis l'administration.
            price += 10 * halfUp(rise * width * steps, 10L * (last.lowerMetres() - before.lowerMetres()));
        }
        long commission = halfUp(atTheEnd.commissionXaf() * price, atTheEnd.priceXaf());
        return new LongVip(metres, price, commission, price - commission);
    }

    private FareCalculation calculate(FareSchedule schedule, BigDecimal rawMetres,
            FareCalculation.Mode mode, int numerator, int denominator, int seatPriceXaf, int base, int vipRiseXaf, int referrals,
            int payerReferralXaf, int driverReferralXaf, boolean payerEligible, boolean driverEligible) {
        Objects.requireNonNull(schedule, "fareSchedule");
        int metres = schedule.roundedDistance(rawMetres);
        FareBand band = schedule.bandAt(metres);
        // p est un int positif ; ces produits longs restent tres inferieurs a Long.MAX_VALUE.
        long price = halfUp((long) numerator * seatPriceXaf, denominator);
        // R03 sur la base, m x (b + 300) / 15, plus la moitie de la hausse de la place, m x (s - b) / 2 (fondateur,
        // 21 decembre 2026, « Moitie-moitie ») : un seul nombre rationnel, arrondi une seule fois. Sans hausse (s = b),
        // c'est exactement la formule d'origine.
        // VIP de launch-v7 : la commission R03 du prix VIP d'avant (V - h au lieu de V), plus h / 2, h la hausse du VIP,
        // d = p : (V - h) x 2 (b + 300) / 30 p + h / 2, toujours en un seul arrondi. Sans hausse (h = 0), rien ne change.
        long commission = halfUp(((long) numerator - vipRiseXaf) * (2L * (base + 300L) + 15L * (seatPriceXaf - base))
                + 15L * denominator * vipRiseXaf, denominator * 30L);
        // Depuis launch-v9 (fondateur, 25 decembre 2026 : « 85 % partout ») : jamais plus que ce pourcentage du prix pour
        // Ouimoon. Le plus petit des deux : un chauffeur qui touchait deja davantage (VIP longs) ne perd rien.
        if (schedule.commissionCeilingPercent() != null) commission = Math.min(commission, halfUp(price * schedule.commissionCeilingPercent(), 100));
        long payerBonus = payerEligible ? (long) payerReferralXaf * referrals : 0;
        long driverBonus = driverEligible ? (long) driverReferralXaf * referrals : 0;
        return new FareCalculation(schedule.version(), schedule.currency(), metres, band, mode,
                numerator, denominator, referrals, payerEligible, driverEligible,
                price, commission, price - commission, payerBonus, driverBonus,
                commission - payerBonus - driverBonus);
    }

    /** Division rationnelle exacte, arrondie une seule fois au franc final. */
    private static long halfUp(long numerator, long denominator) {
        return numerator / denominator + (2 * (numerator % denominator) >= denominator ? 1 : 0);
    }
}
