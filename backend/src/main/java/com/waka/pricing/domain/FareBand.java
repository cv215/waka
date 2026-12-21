package com.waka.pricing.domain;

/**
 * Bornes en metres entiers ; seule la derniere tranche inclut sa borne haute.
 * vipPriceXaf : prix de la voiture entiere ecrit dans la grille (depuis launch-v3), ou null pour la
 * regle d'origine (launch-v1, launch-v2 : 25/2 places).
 * baseUnitPriceXaf : depuis launch-v6 (fondateur, 21 decembre 2026 : « 20% », « Moitie-moitie »), le prix de place
 * d'avant la hausse ; la regle R03 et le VIP restent calcules sur lui, et Ouimoon garde la moitie de la hausse.
 * Null : la place n'a pas monte, la base est le prix de la place.
 */
public record FareBand(String id, int lowerMetres, int upperMetres,
                       boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf, Integer baseUnitPriceXaf) {
    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, null, null);
    }

    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, vipPriceXaf, null);
    }

    public FareBand {
        if (id == null || !id.matches("B[0-9]{2}") || lowerMetres < 0
                || upperMetres <= lowerMetres || unitPriceXaf <= 0
                || (vipPriceXaf != null && vipPriceXaf < unitPriceXaf)
                // Une hausse seulement, paire pour se partager en deux au franc pres, et jamais sans prix VIP ecrit :
                // le VIP d'origine (25/2 places) suivrait la place.
                || (baseUnitPriceXaf != null && (baseUnitPriceXaf <= 0 || baseUnitPriceXaf > unitPriceXaf
                        || (unitPriceXaf - baseUnitPriceXaf) % 2 != 0 || vipPriceXaf == null))) {
            throw new PricingException(PricingException.Code.INVALID_FARE_SCHEDULE);
        }
    }

    /** Le prix de place sur lequel la commission R03 et le VIP sont calcules. */
    public int commissionBaseXaf() {
        return baseUnitPriceXaf != null ? baseUnitPriceXaf : unitPriceXaf;
    }

    public boolean contains(int metres) {
        return metres >= lowerMetres && (metres < upperMetres
                || (upperInclusive && metres == upperMetres));
    }
}
