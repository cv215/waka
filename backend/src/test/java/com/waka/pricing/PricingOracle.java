package com.waka.pricing;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareSchedule;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.List;

/** Donnees attendues preparees separement AVANT le moteur, sans recalcul d'oracle. */
final class PricingOracle {
    private PricingOracle() { }

    static List<String[]> rows(String resource) {
        try (var input = PricingOracle.class.getResourceAsStream("/pricing/" + resource)) {
            if (input == null) { throw new IllegalStateException("MISSING_ORACLE"); }
            try (var reader = new BufferedReader(new InputStreamReader(input, StandardCharsets.UTF_8))) {
                return reader.lines().skip(1).filter(line -> !line.isBlank())
                        .map(line -> line.split(",", -1)).toList();
            }
        } catch (java.io.IOException e) {
            throw new IllegalStateException("UNREADABLE_ORACLE");
        }
    }

    static FareSchedule schedule() {
        var bands = rows("07_oracles_bands.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]),
                Boolean.parseBoolean(row[3]), Integer.parseInt(row[4]))).toList();
        return new FareSchedule("launch-v1", "XAF", bands);
    }

    /** launch-v3, decision of 15 December 2026: every seat and VIP price typed in the oracle, bonus units 2. */
    static FareSchedule belowYangoSchedule() { return writtenVip("launch-v3", "09_grille_sous_yango.csv", 10, 5); }

    /** launch-v4, decision of 16 December 2026: the seats of launch-v3, the whole car 100 to 300 F above Yango at most. */
    static FareSchedule vipCloseToYango() { return writtenVip("launch-v4", "10_grille_vip_proche_yango.csv", 5, 2); }

    /**
     * launch-v5, decision of 19 December 2026 (« La grille continue »): launch-v4 unchanged up to 30 000 m included (its last
     * band now ends before 30 001 m), then the bands of the founder's rule, +60 F a seat and +150 F the car every 1 100 m.
     */
    static FareSchedule cityBeyondThirtyKm() {
        var bands = new java.util.ArrayList<FareBand>();
        for (FareBand band : vipCloseToYango().bands()) {
            // 30 000 m itself keeps the price of launch-v4: its last band now ends before 30 001 m.
            int upper = band.upperMetres() == 30_000 ? 30_001 : band.upperMetres();
            bands.add(new FareBand(band.id(), band.lowerMetres(), upper, false, band.unitPriceXaf(), band.vipPriceXaf()));
        }
        for (String[] row : rows("11_grille_ville_au_dela_30km.csv")) {
            bands.add(new FareBand(row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]),
                    Boolean.parseBoolean(row[3]), Integer.parseInt(row[4]), Integer.valueOf(row[5])));
        }
        return new FareSchedule("launch-v5", "XAF", bands, 2, 5, 2);
    }

    /**
     * launch-v6, typed from the founder's choice of 21 December 2026 (« 20% », « Moitié-moitié »): every shared seat of
     * launch-v5 plus 20 %, rounded to 10 F; the VIP price unchanged; the launch-v5 seat price kept as the base of the
     * commission and of the VIP.
     */
    static FareSchedule sharedSeatsPlusTwenty() {
        var bands = rows("12_grille_places_plus_20.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]))).toList();
        return new FareSchedule("launch-v6", "XAF", bands, 2, 5, 2);
    }

    /** launch-v7 (founder, 21 December 2026: « VIP + 10% », « Moitié-moitié »): the launch-v6 grid, each VIP plus 10 %. */
    static FareSchedule vipPlusTen() {
        var bands = rows("13_grille_vip_plus_10.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]), Integer.valueOf(row[7]))).toList();
        return new FareSchedule("launch-v7", "XAF", bands, 2, 5, 2);
    }

    /**
     * launch-v8 (founder, 25 December 2026: « +25 % », « le prix minimal devra monter à 250 »): the launch-v7 grid, each
     * shared seat plus 25 %, never under 250 F, and two seats never dearer than the whole car; the same bases, the same VIP.
     */
    static FareSchedule sharedSeatsPlusTwentyFive() {
        var bands = rows("14_grille_places_plus_25.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]), Integer.valueOf(row[7]))).toList();
        return new FareSchedule("launch-v8", "XAF", bands, 2, 5, 2);
    }

    /**
     * launch-v9 (founder, 26 December 2026: « 420 francs même » at 3 km, « on va rester 85% », « mets le VIP en question à 1000
     * francs »): the launch-v8 grid, each seat and VIP plus 20 %, the VIP never under 1 000 F nor under two seats; Ouimoon
     * never keeps more than 15 % of a ride.
     */
    static FareSchedule driverEightyFivePercent() {
        var bands = rows("15_grille_places_vip_plus_20.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]), Integer.valueOf(row[7]))).toList();
        return new FareSchedule("launch-v9", "XAF", bands, 2, 5, 2, 15);
    }

    /**
     * launch-v10 (founder, 26 December 2026: « on refais le calcul sur cette base pour le partagé », then « Continuer ton
     * rythme » after 35 km): his own table for a seat from 7 km on; the VIP keeps its price and its parts at any distance.
     */
    static FareSchedule foundersSharedTable() {
        var bands = rows("16_grille_partage_du_fondateur.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]), Integer.valueOf(row[7]),
                row.length < 9 || row[8].isBlank() ? null : Integer.valueOf(row[8]))).toList();
        return new FareSchedule("launch-v10", "XAF", bands, 2, 5, 2, 15);
    }

    /** launch-v11 (V123): launch-v10 with every VIP at Yango's price plus 50 F, 700 F at least (founder, 30 December 2026). */
    static FareSchedule vipNearYango() {
        var bands = rows("17_grille_vip_proche_de_yango.csv").stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]), Boolean.parseBoolean(row[3]),
                Integer.parseInt(row[4]), Integer.valueOf(row[5]), Integer.valueOf(row[6]), null, Integer.valueOf(row[8]))).toList();
        return new FareSchedule("launch-v11", "XAF", bands, 2, 5, 2, 15);
    }

    private static FareSchedule writtenVip(String version, String file, int payer, int driver) {
        var bands = rows(file).stream().map(row -> new FareBand(
                row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]),
                Boolean.parseBoolean(row[3]), Integer.parseInt(row[4]), Integer.valueOf(row[6]))).toList();
        return new FareSchedule(version, "XAF", bands, 2, payer, driver);
    }

    /**
     * launch-v2 rebuilt from the oracles only: the 19 launch-v1 bands (the 19th now ends before 17 900 m)
     * then the founder's table of 6 December 2026, typed from his validated grid, never from the engine.
     */
    static FareSchedule thirtyKmSchedule() {
        var bands = new java.util.ArrayList<FareBand>();
        for (FareBand band : schedule().bands()) {
            bands.add(new FareBand(band.id(), band.lowerMetres(), band.upperMetres(), false, band.unitPriceXaf()));
        }
        for (String[] row : rows("08_grille_30km_fondateur.csv")) {
            bands.add(new FareBand(row[0], Integer.parseInt(row[1]), Integer.parseInt(row[2]),
                    Boolean.parseBoolean(row[3]), Integer.parseInt(row[4])));
        }
        return new FareSchedule("launch-v2", "XAF", bands);
    }
}
