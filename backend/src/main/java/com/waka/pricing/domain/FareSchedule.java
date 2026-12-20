package com.waka.pricing.domain;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Instantane immuable : aucune modification de grille ne change un calcul deja rendu. */
public record FareSchedule(String version, String currency, List<FareBand> bands, int vipReferralUnits,
        int seatPayerReferralXaf, int seatDriverReferralXaf) {
    /** Bonus VIP d'origine (launch-v1, launch-v2) : celui de dix places, 100/50 F. */
    public static final int ORIGINAL_VIP_REFERRAL_UNITS = 10;
    /** Bonus d'origine par place partagee (jusqu'a launch-v3) ; launch-v4 les ramene a 5 F et 2 F. */
    public static final int ORIGINAL_PAYER_REFERRAL_XAF = 10, ORIGINAL_DRIVER_REFERRAL_XAF = 5;

    public FareSchedule(String version, String currency, List<FareBand> bands) {
        this(version, currency, bands, ORIGINAL_VIP_REFERRAL_UNITS);
    }

    public FareSchedule(String version, String currency, List<FareBand> bands, int vipReferralUnits) {
        this(version, currency, bands, vipReferralUnits, ORIGINAL_PAYER_REFERRAL_XAF, ORIGINAL_DRIVER_REFERRAL_XAF);
    }

    /**
     * Fins de grille adoptees : 17 900 m (launch-v1), 30 000 m (launch-v2, grille validee
     * par le fondateur le 6 decembre 2026) et 60 000 m (launch-v5, 19 decembre 2026 : « La grille continue »).
     * Chaque grille s'arrete a sa propre derniere borne.
     */
    public static final Set<Integer> ADOPTED_LAST_METRES = Set.of(17_900, 30_000, 60_000);
    /**
     * Fondateur, 21 decembre 2026 : « la navigation d'une ville a l'autre doit rester possible tant qu'elle est sous la barre
     * des 60km ». La derniere borne de la grille est la seule limite, dans une ville comme entre deux villes (du 19 au
     * 21 decembre, au-dela de 30 000 m, il fallait rester dans le rayon d'une meme ville).
     */
    public static final int MAX_SUPPORTED_METRE = 60_000;

    public FareSchedule {
        if (version == null || !version.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
                || !"XAF".equals(currency) || bands == null || bands.isEmpty()
                || bands.stream().anyMatch(java.util.Objects::isNull)
                || vipReferralUnits < 0 || vipReferralUnits > ORIGINAL_VIP_REFERRAL_UNITS
                || seatPayerReferralXaf < 0 || seatPayerReferralXaf > ORIGINAL_PAYER_REFERRAL_XAF
                || seatDriverReferralXaf < 0 || seatDriverReferralXaf > ORIGINAL_DRIVER_REFERRAL_XAF) {
            throw invalid();
        }
        bands = List.copyOf(bands);
        var ids = new HashSet<String>();
        int expectedLower = 0;
        // Le prix VIP est ecrit dans toutes les tranches ou dans aucune : jamais un melange des deux regles.
        boolean writtenVip = bands.getFirst().vipPriceXaf() != null;
        for (int i = 0; i < bands.size(); i++) {
            var band = bands.get(i);
            boolean last = i == bands.size() - 1;
            if (!ids.add(band.id()) || band.lowerMetres() != expectedLower
                    || band.upperInclusive() != last
                    || (band.vipPriceXaf() != null) != writtenVip
                    || band.upperMetres() > MAX_SUPPORTED_METRE) {
                throw invalid();
            }
            expectedLower = band.upperMetres();
        }
        if (!ADOPTED_LAST_METRES.contains(expectedLower)) { throw invalid(); }
    }

    /** Derniere distance admise par cette grille, borne incluse. */
    public int lastMetre() {
        return bands.getLast().upperMetres();
    }

    /** Aucun double : les demi-metres restent representes exactement. */
    public int roundedDistance(BigDecimal rawMetres) {
        if (rawMetres == null || rawMetres.signum() < 0) {
            throw new PricingException(PricingException.Code.INVALID_DISTANCE);
        }
        // Comparer avant conversion evite tout debordement pour une tres grande distance.
        if (rawMetres.compareTo(BigDecimal.valueOf(lastMetre()).add(new BigDecimal("0.5"))) >= 0) {
            throw new PricingException(PricingException.Code.DISTANCE_OUT_OF_RANGE);
        }
        return rawMetres.setScale(0, RoundingMode.HALF_UP).intValueExact();
    }

    public FareBand bandAt(int roundedMetres) {
        if (roundedMetres < 0 || roundedMetres > lastMetre()) {
            throw new PricingException(PricingException.Code.DISTANCE_OUT_OF_RANGE);
        }
        return bands.stream().filter(b -> b.contains(roundedMetres)).findFirst()
                .orElseThrow(FareSchedule::invalid);
    }

    private static PricingException invalid() {
        return new PricingException(PricingException.Code.INVALID_FARE_SCHEDULE);
    }
}
