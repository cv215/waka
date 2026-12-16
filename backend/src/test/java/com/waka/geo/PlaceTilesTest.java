package com.waka.geo;

import static org.junit.jupiter.api.Assertions.*;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

class PlaceTilesTest {
    private static final PlaceTiles REAL = new OwnPlacesProvider(new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"))).tiles();

    private static int column(double longitude, int zoom) { return (int) ((longitude + 180) / 360 * (1 << zoom)); }
    private static int row(double latitude, int zoom) {
        double s = Math.sin(Math.toRadians(latitude));
        return (int) ((0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * (1 << zoom));
    }
    private static String at(double latitude, double longitude, int zoom) {
        return new String(REAL.tile(zoom, column(longitude, zoom), row(latitude, zoom)), StandardCharsets.UTF_8);
    }

    @Test void oneMarkIsWrittenAsTheFormatAsks() {
        var tiles = new PlaceTiles(List.of(new PlaceTiles.Mark("a", "Akwa", "marche", 70, 4.05, 9.70)));
        byte[] tile = tiles.tile(16, column(9.70, 16), row(4.05, 16));
        int px = (int) (((9.70 + 180) / 360 * 65536 - column(9.70, 16)) * 4096);
        List<Integer> all = new ArrayList<>();
        for (byte b : tile) all.add(b & 0xFF);
        assertEquals(List.of(0x1A, tile.length - 2, 0x0A, 5), all.subList(0, 4));
        assertEquals("lieux", new String(tile, 4, 5, StandardCharsets.UTF_8));
        // feature: tags (0,0)(1,1)(2,2), a point, then « move to » and x doubled.
        assertEquals(List.of(0x12, 6, 0, 0, 1, 1, 2, 2, 0x18, 1, 0x22), all.subList(11, 22));
        assertEquals(9, all.get(23));
        assertEquals(px * 2, all.get(24) & 0x7F | (all.get(25) & 0x7F) << 7);
        assertEquals(List.of(0x28, 0x80, 0x20, 0x78, 2), all.subList(tile.length - 5, tile.length));
    }

    @Test void theMapOfYaoundeAndDoualaCarriesTheirNames() {
        assertTrue(at(3.8609, 11.5206, 16).contains("Poste Centrale"));
        assertTrue(at(4.0468, 9.7023, 16).contains("Laquintinie"));
        assertTrue(at(4.0468, 9.7023, 14).contains("Laquintinie"), "a hospital is seen from further away");
    }

    @Test void everySquareStaysLight() {
        int biggest = 0;
        for (int zoom = PlaceTiles.FIRST; zoom <= PlaceTiles.LAST; zoom++) {
            for (double[] c : new double[][]{{3.866, 11.517}, {4.05, 9.70}, {3.848, 11.50}, {4.043, 9.743}, {5.96, 10.15}}) {
                for (int i = -2; i <= 2; i++) for (int j = -2; j <= 2; j++) {
                    biggest = Math.max(biggest, REAL.tile(zoom, column(c[1], zoom) + i, row(c[0], zoom) + j).length);
                }
            }
        }
        System.out.println("place tiles: biggest " + biggest + " bytes");
        assertTrue(biggest < 40_000, "biggest " + biggest);
    }

    @Test void nothingOutsideTheMap() {
        assertEquals(0, REAL.tile(14, column(2.35, 14), row(48.85, 14)).length);
        for (int[] bad : new int[][]{{10, 1, 1}, {17, 1, 1}, {14, -1, 1}, {14, 1, 1 << 14}, {14, 1 << 14, 1}}) {
            assertThrows(IllegalArgumentException.class, () -> REAL.tile(bad[0], bad[1], bad[2]));
        }
    }
}
