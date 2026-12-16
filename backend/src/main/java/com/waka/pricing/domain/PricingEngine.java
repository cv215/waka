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
        return calculate(schedule, distanceMetres, FareCalculation.Mode.SHARED, paidSeats, 1,
                paidSeats, schedule.seatPayerReferralXaf(), schedule.seatDriverReferralXaf(), payerReferrerEligible, driverReferrerEligible);
    }

    /**
     * Aucun nombre d'occupants. Le coefficient m du VIP est 25/2 dans les grilles d'origine ; depuis
     * launch-v3 il vaut V/p, ou V est le prix VIP ecrit dans la tranche : le prix est donc exactement V
     * et la commission garde la formule R03, m x (p + 300) / 15.
     */
    public FareCalculation vip(FareSchedule schedule, BigDecimal distanceMetres,
            boolean payerReferrerEligible, boolean driverReferrerEligible) {
        Objects.requireNonNull(schedule, "fareSchedule");
        FareBand band = schedule.bandAt(schedule.roundedDistance(distanceMetres));
        boolean written = band.vipPriceXaf() != null;
        return calculate(schedule, distanceMetres, FareCalculation.Mode.VIP,
                written ? band.vipPriceXaf() : 25, written ? band.unitPriceXaf() : 2,
                schedule.vipReferralUnits(), FareSchedule.ORIGINAL_PAYER_REFERRAL_XAF,
                FareSchedule.ORIGINAL_DRIVER_REFERRAL_XAF, payerReferrerEligible, driverReferrerEligible);
    }

    private FareCalculation calculate(FareSchedule schedule, BigDecimal rawMetres,
            FareCalculation.Mode mode, int numerator, int denominator, int referrals,
            int payerReferralXaf, int driverReferralXaf, boolean payerEligible, boolean driverEligible) {
        Objects.requireNonNull(schedule, "fareSchedule");
        int metres = schedule.roundedDistance(rawMetres);
        FareBand band = schedule.bandAt(metres);
        // p est un int positif ; ces produits longs restent tres inferieurs a Long.MAX_VALUE.
        long price = halfUp((long) numerator * band.unitPriceXaf(), denominator);
        long commission = halfUp((long) numerator * (band.unitPriceXaf() + 300L), denominator * 15L);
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
