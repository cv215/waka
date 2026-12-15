package com.waka.pricing.domain;

/**
 * Bornes en metres entiers ; seule la derniere tranche inclut sa borne haute.
 * vipPriceXaf : prix de la voiture entiere ecrit dans la grille (depuis launch-v3), ou null pour la
 * regle d'origine (launch-v1, launch-v2 : 25/2 places).
 */
public record FareBand(String id, int lowerMetres, int upperMetres,
                       boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf) {
    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, null);
    }

    public FareBand {
        if (id == null || !id.matches("B[0-9]{2}") || lowerMetres < 0
                || upperMetres <= lowerMetres || unitPriceXaf <= 0
                || (vipPriceXaf != null && vipPriceXaf < unitPriceXaf)) {
            throw new PricingException(PricingException.Code.INVALID_FARE_SCHEDULE);
        }
    }

    public boolean contains(int metres) {
        return metres >= lowerMetres && (metres < upperMetres
                || (upperInclusive && metres == upperMetres));
    }
}
