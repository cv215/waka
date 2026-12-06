package com.waka.pricing.domain;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Instantane immuable : aucune modification de grille ne change un calcul deja rendu. */
public record FareSchedule(String version, String currency, List<FareBand> bands) {
    /**
     * Fins de grille adoptees : 17 900 m (launch-v1) et 30 000 m (launch-v2, grille validee
     * par le fondateur le 6 decembre 2026). Chaque grille s'arrete a sa propre derniere borne.
     */
    public static final Set<Integer> ADOPTED_LAST_METRES = Set.of(17_900, 30_000);
    public static final int MAX_SUPPORTED_METRE = 30_000;

    public FareSchedule {
        if (version == null || !version.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
                || !"XAF".equals(currency) || bands == null || bands.isEmpty()
                || bands.stream().anyMatch(java.util.Objects::isNull)) {
            throw invalid();
        }
        bands = List.copyOf(bands);
        var ids = new HashSet<String>();
        int expectedLower = 0;
        for (int i = 0; i < bands.size(); i++) {
            var band = bands.get(i);
            boolean last = i == bands.size() - 1;
            if (!ids.add(band.id()) || band.lowerMetres() != expectedLower
                    || band.upperInclusive() != last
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
