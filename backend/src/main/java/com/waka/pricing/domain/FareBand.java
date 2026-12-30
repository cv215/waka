package com.waka.pricing.domain;

/**
 * Bornes en metres entiers ; seule la derniere tranche inclut sa borne haute.
 * vipPriceXaf : prix de la voiture entiere ecrit dans la grille (depuis launch-v3), ou null pour la
 * regle d'origine (launch-v1, launch-v2 : 25/2 places).
 * baseUnitPriceXaf : depuis launch-v6 (fondateur, 21 decembre 2026 : « 20% », « Moitie-moitie »), le prix de place
 * d'avant la hausse ; la regle R03 et le VIP restent calcules sur lui, et Ouimoon garde la moitie de la hausse.
 * Null : la place n'a pas monte, la base est le prix de la place. launch-v8 (25 decembre 2026 : « +25 % », 250 F au moins)
 * garde les memes bases : la hausse nouvelle se partage aussi en deux.
 * baseVipPriceXaf : depuis launch-v7 (fondateur, 21 decembre 2026 : « VIP + 10% », « Moitie-moitie »), le prix VIP
 * d'avant la hausse ; la commission VIP reste calculee sur lui, et Ouimoon garde la moitie de la hausse.
 * Null : le VIP n'a pas monte.
 * vipRuleUnitPriceXaf : depuis V99 (fondateur, 21 decembre 2026 : les prix en pourcentage depuis l'administration), le prix
 * de place sur lequel la commission R03 du VIP est calculee quand la place est descendue sous sa base : bouger les places
 * ne change alors ni le VIP ni ses parts. Null : la base de la place, comme avant.
 */
public record FareBand(String id, int lowerMetres, int upperMetres,
                       boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf, Integer baseUnitPriceXaf,
                       Integer baseVipPriceXaf, Integer vipRuleUnitPriceXaf) {
    public FareBand(String id, int lowerMetres, int upperMetres, boolean upperInclusive, int unitPriceXaf, Integer vipPriceXaf,
                    Integer baseUnitPriceXaf, Integer baseVipPriceXaf) {
        this(id, lowerMetres, upperMetres, upperInclusive, unitPriceXaf, vipPriceXaf, baseUnitPriceXaf, baseVipPriceXaf, null);
    }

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
                        || (vipPriceXaf - baseVipPriceXaf) % 2 != 0))
                || (vipRuleUnitPriceXaf != null && (vipRuleUnitPriceXaf <= 0 || vipPriceXaf == null))) {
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

    /** Le prix de place sur lequel la commission R03 du VIP est calculee. */
    public int vipRuleUnitXaf() {
        return vipRuleUnitPriceXaf != null ? vipRuleUnitPriceXaf : commissionBaseXaf();
    }

    /**
     * La meme tranche, la place et le VIP montes ou baisses de ces pourcentages, arrondis a 10 F. Les bases restent celles de
     * {@code first}, la meme tranche de la grille de depart : au-dessus, la hausse (ou la baisse) se partage moitie-moitie ; en
     * dessous, la regle R03 s'applique au nouveau prix, et chacun baisse en proportion de sa part. Les parts ne dependent donc
     * que du prix (et du plafond de la grille, depuis launch-v9) : descendre puis remonter ne change rien pour le chauffeur. Une place ne descend pas
     * sous {@code leastSeat}, ni le VIP sous {@code leastVip}.
     */
    FareBand adjusted(int seatPercent, int vipPercent, int leastSeat, int leastVip, FareBand first) {
        int seat = Math.max(leastSeat, percent(unitPriceXaf, seatPercent)), vip = Math.max(leastVip, percent(vipPriceXaf, vipPercent));
        int seatBase = Math.min(seat, first.commissionBaseXaf()), vipBase = Math.min(vip, first.vipBaseXaf());
        return new FareBand(id, lowerMetres, upperMetres, upperInclusive, seat, vip, seatBase == seat ? null : seatBase,
                vipBase == vip ? null : vipBase, first.vipRuleUnitXaf());
    }

    private static int percent(int price, int percent) {
        return percent == 0 ? price : Math.toIntExact(((long) price * (100 + percent) + 500) / 1000 * 10);
    }

    public boolean contains(int metres) {
        return metres >= lowerMetres && (metres < upperMetres
                || (upperInclusive && metres == upperMetres));
    }
}
