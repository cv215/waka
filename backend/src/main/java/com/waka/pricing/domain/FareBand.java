package com.waka.pricing.domain;

/**
 * Bornes en metres entiers ; seule la derniere tranche inclut sa borne haute.
 * vipPriceXaf : prix de la voiture entiere ecrit dans la grille (depuis launch-v3), ou null pour la
 * regle d'origine (launch-v1, launch-v2 : 25/2 places).
 * baseUnitPriceXaf : depuis launch-v6 (fondateur, 21 decembre 2026 : « 20% », « Moitie-moitie »), le prix de place
 * d'avant la hausse ; la regle R03 et le VIP restent calcules sur lui, et Ouimoon garde la moitie de la hausse.
 * Null : la place n'a pas monte, la base est le prix de la place.
 * baseVipPriceXaf : depuis launch-v7 (fondateur, 21 decembre 2026 : « VIP + 10% », « Moitie-moitie »), le prix VIP
 * d'avant la hausse ; la commission VIP reste calculee sur lui, et Ouimoon garde la moitie de la hausse.
 * Null : le VIP n'a pas monte.
 */
public record FareBand(String id, int lowerMetres, int upperMetres,
                       boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf, Integer baseUnitPriceXaf,
                       Integer baseVipPriceXaf) {
    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, null, null, null);
    }

    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, vipPriceXaf, null, null);
    }

    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf,
                    Integer baseUnitPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, vipPriceXaf, baseUnitPriceXaf, null);
    }

    public FareBand {
        if (id == null || !id.matches("B[0-9]{2}") || lowerMetres < 0
                || upperMetres <= lowerMetres || unitPriceXaf <= 0
                || (vipPriceXaf != null && vipPriceXaf < unitPriceXaf)
                // Une hausse seulement, paire pour se partager en deux au franc pres, et jamais sans prix VIP ecrit :
                // le VIP d'origine (25/2 places) suivrait la place.
                || (baseUnitPriceXaf != null && (baseUnitPriceXaf <= 0 || baseUnitPriceXaf > unitPriceXaf
                        || (unitPriceXaf - baseUnitPriceXaf) % 2 != 0 || vipPriceXaf == null))
                // De meme pour le VIP : une hausse paire, sur un prix VIP ecrit.
                || (baseVipPriceXaf != null && (vipPriceXaf == null || baseVipPriceXaf <= 0 || baseVipPriceXaf > vipPriceXaf
                        || (vipPriceXaf - baseVipPriceXaf) % 2 != 0))) {
            throw new PricingException(PricingException.Code.INVALID_FARE_SCHEDULE);
        }
    }

    /** Le prix de place sur lequel la commission R03 et le VIP sont calcules. */
    public int commissionBaseXaf() {
        return baseUnitPriceXaf != null ? baseUnitPriceXaf : unitPriceXaf;
    }

    /** Le prix VIP sur lequel sa commission R03 est calculee (le prix VIP ecrit s'il n'a pas monte), ou null. */
    public Integer vipBaseXaf() {
        return baseVipPriceXaf != null ? baseVipPriceXaf : vipPriceXaf;
    }

    public boolean contains(int metres) {
        return metres >= lowerMetres && (metres < upperMetres
                || (upperInclusive && metres == upperMetres));
    }
}
