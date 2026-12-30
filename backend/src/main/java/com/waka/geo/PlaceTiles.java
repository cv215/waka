package com.waka.geo;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The names of our own list, written on the clients' map (founder, 16 December 2026: « avec le plus de nom de lieu
 * représenté »). Same cut of the world as any web map, written as a Mapbox vector tile with one layer, « lieux »: name,
 * kind (its drawing) and rank. From far only the main places of each corner are given; from close, all of them.
 */
public final class PlaceTiles {
    public static final int FIRST = 11, LAST = 16;
    static final int EXTENT = 4096;
    /** The square is cut in 4 x 4 corners, so that one busy street does not take every name. */
    private static final int CORNERS = 4;
    private static final int[] PER_CORNER = {2, 3, 4, 8, 16, 60}; // zoom 11 to 16
    private static final byte[] EMPTY = new byte[0];

    record Mark(String id, String name, String kind, int weight, double latitude, double longitude) { }
    private record Spot(Mark mark, double x, double y) { } // 0 to 1 over the whole world

    /** The marks of each square of zoom 14, the most important first. */
    private final Map<Long, List<Spot>> squares = new HashMap<>();
    private static final int STORED = 14;

    PlaceTiles(List<Mark> marks) {
        for (Mark mark : marks) {
            double x = (mark.longitude + 180) / 360;
            double s = Math.sin(Math.toRadians(mark.latitude));
            double y = 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI);
            squares.computeIfAbsent(key((int) (x * (1 << STORED)), (int) (y * (1 << STORED))), k -> new ArrayList<>()).add(new Spot(mark, x, y));
        }
        for (var list : squares.values()) list.sort(PlaceTiles::first);
    }

    private static int first(Spot a, Spot b) {
        int weight = Integer.compare(b.mark.weight, a.mark.weight);
        return weight != 0 ? weight : a.mark.id.compareTo(b.mark.id);
    }

    private static long key(int x, int y) { return (long) x << 32 | y; }

    /** The square, empty where we know nothing; {@link IllegalArgumentException} when it is not a square of the map. */
    public byte[] tile(int zoom, int x, int y) {
        if (zoom < FIRST || zoom > LAST || x < 0 || y < 0 || x >= 1 << zoom || y >= 1 << zoom) throw new IllegalArgumentException("INVALID_TILE");
        List<Spot> here = new ArrayList<>();
        if (zoom <= STORED) {
            int wide = 1 << STORED - zoom;
            for (int i = x * wide; i < (x + 1) * wide; i++) {
                for (int j = y * wide; j < (y + 1) * wide; j++) here.addAll(squares.getOrDefault(key(i, j), List.of()));
            }
            here.sort(PlaceTiles::first);
        } else {
            int up = zoom - STORED;
            for (Spot spot : squares.getOrDefault(key(x >> up, y >> up), List.of())) {
                if ((int) (spot.x * (1 << zoom)) == x && (int) (spot.y * (1 << zoom)) == y) here.add(spot);
            }
        }
        if (here.isEmpty()) return EMPTY;
        int[] taken = new int[CORNERS * CORNERS];
        int most = PER_CORNER[zoom - FIRST];
        var names = new LinkedHashMap<String, Integer>();
        var numbers = new LinkedHashMap<Integer, Integer>();
        var features = new ByteArrayOutputStream();
        List<int[]> chosen = new ArrayList<>(); // x, y, name, kind, rank
        for (Spot spot : here) {
            int px = (int) ((spot.x * (1 << zoom) - x) * EXTENT), py = (int) ((spot.y * (1 << zoom) - y) * EXTENT);
            int corner = py * CORNERS / EXTENT * CORNERS + px * CORNERS / EXTENT;
            if (taken[corner]++ >= most) continue;
            chosen.add(new int[]{px, py, index(names, spot.mark.name), index(names, spot.mark.kind), index(numbers, spot.mark.weight)});
        }
        for (int[] c : chosen) {
            var tags = new ByteArrayOutputStream();
            varint(tags, 0); varint(tags, c[2]);
            varint(tags, 1); varint(tags, c[3]);
            varint(tags, 2); varint(tags, names.size() + c[4]);
            var place = new ByteArrayOutputStream();
            varint(place, 9); // one « move to »
            varint(place, c[0] << 1); varint(place, c[1] << 1); // inside the square: never negative
            var feature = new ByteArrayOutputStream();
            bytes(feature, 2, tags.toByteArray());
            varint(feature, 3 << 3); varint(feature, 1); // a point
            bytes(feature, 4, place.toByteArray());
            bytes(features, 2, feature.toByteArray());
        }
        var layer = new ByteArrayOutputStream();
        bytes(layer, 1, "lieux".getBytes(StandardCharsets.UTF_8));
        layer.writeBytes(features.toByteArray());
        for (String key : List.of("nom", "genre", "rang")) bytes(layer, 3, key.getBytes(StandardCharsets.UTF_8));
        for (String name : names.keySet()) {
            var value = new ByteArrayOutputStream();
            bytes(value, 1, name.getBytes(StandardCharsets.UTF_8));
            bytes(layer, 4, value.toByteArray());
        }
        for (int number : numbers.keySet()) {
            var value = new ByteArrayOutputStream();
            varint(value, 5 << 3); varint(value, number);
            bytes(layer, 4, value.toByteArray());
        }
        varint(layer, 5 << 3); varint(layer, EXTENT);
        varint(layer, 15 << 3); varint(layer, 2); // version of the format
        var out = new ByteArrayOutputStream();
        bytes(out, 3, layer.toByteArray());
        return out.toByteArray();
    }

    private static <T> int index(Map<T, Integer> values, T value) {
        Integer known = values.putIfAbsent(value, values.size());
        return known == null ? values.size() - 1 : known;
    }

    private static void bytes(ByteArrayOutputStream out, int field, byte[] value) {
        varint(out, field << 3 | 2);
        varint(out, value.length);
        out.writeBytes(value);
    }

    private static void varint(ByteArrayOutputStream out, int value) {
        while ((value & ~0x7F) != 0) {
            out.write(value & 0x7F | 0x80);
            value >>>= 7;
        }
        out.write(value);
    }
}
