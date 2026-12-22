package com.waka.mobility.voyage;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;

/**
 * Founder, 22 December 2026 (« élargis juste la liste des villes et fais leur calcul »): the towns and villages of Cameroon a
 * voyage may stop at, taken from our own list of places. The driver chooses a stop in it; the server alone knows where it is.
 */
public final class VoyagePlaces {
    /** At most this many suggestions for one search. */
    public static final int SHOWN = 10;
    private static final String LIST = "/geo/lieux-cameroun.tsv.gz";
    private static final Pattern ID = Pattern.compile("[A-Za-z0-9_-]{1,40}");
    /** Two places of the same name and region closer than this are one place. */
    private static final double SAME_METRES = 2_000;

    /**
     * A town or village. {@code near}: for a village, the nearest town; for a town that shares its name with another town of
     * its region, the nearest town of another name; null otherwise.
     */
    public record Place(String id, String name, String region, String near, double latitude, double longitude, boolean town) { }

    private record Row(String id, String name, String plain, String region, double latitude, double longitude, int weight, boolean town,
            String[] words) { }

    private final Place[] places;
    private final String[] plains;
    private final String[][] words;
    private final Map<String, Integer> byId;
    private final TreeMap<String, int[]> index;

    public VoyagePlaces(InputStream tsv) {
        if (tsv == null) throw new IllegalArgumentException("VOYAGE_PLACES");
        List<Row> rows = new ArrayList<>();
        try (var reader = new BufferedReader(new InputStreamReader(tsv, StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) {
                if (line.isBlank()) continue;
                String[] f = line.split("\t", -1);
                if (f.length != 9) throw new IllegalArgumentException("VOYAGE_PLACES");
                boolean town = f[8].equals("ville");
                if (!town && !f[8].equals("village")) continue;
                if (!ID.matcher(f[0]).matches()) continue;
                String plain = plain(f[1]);
                if (plain.isEmpty()) continue;
                Set<String> w = new LinkedHashSet<>(Arrays.asList(plain.split(" ")));
                for (String alias : f[2].split("\\|")) if (!alias.isBlank()) w.addAll(Arrays.asList(plain(alias).split(" ")));
                w.remove("");
                rows.add(new Row(f[0], f[1], plain, f[3], Double.parseDouble(f[4]), Double.parseDouble(f[5]), Integer.parseInt(f[6]), town,
                        w.toArray(String[]::new)));
            }
        } catch (IOException error) {
            throw new UncheckedIOException(error);
        }
        // The towns first, then the most known: the one kept among namesakes, and the order of the suggestions.
        rows.sort(Comparator.comparing((Row r) -> !r.town).thenComparing(r -> -r.weight).thenComparing(Row::plain).thenComparing(Row::id));
        List<Row> kept = new ArrayList<>();
        Map<String, List<Row>> sameName = new HashMap<>();
        for (Row row : rows) {
            List<Row> named = sameName.computeIfAbsent(row.plain + "\t" + row.region, k -> new ArrayList<>());
            if (named.stream().anyMatch(o -> metres(o.latitude, o.longitude, row.latitude, row.longitude) < SAME_METRES)) continue;
            named.add(row);
            kept.add(row);
        }
        List<Row> towns = kept.stream().filter(Row::town).toList();
        places = new Place[kept.size()];
        plains = new String[kept.size()];
        words = new String[kept.size()][];
        byId = new HashMap<>(kept.size() * 2);
        TreeMap<String, List<Integer>> words = new TreeMap<>();
        for (int i = 0; i < kept.size(); i++) {
            Row row = kept.get(i);
            // Only another town makes a town ambiguous: a village of the same name (Douala, 41 km away) does not.
            boolean namesake = row.town && sameName.get(row.plain + "\t" + row.region).stream().filter(Row::town).count() > 1;
            String near = row.town && !namesake ? null : nearest(towns, row);
            places[i] = new Place(row.id, row.name, row.region, near, row.latitude, row.longitude, row.town);
            plains[i] = row.plain;
            this.words[i] = row.words;
            byId.put(row.id, i);
            for (String word : row.words) words.computeIfAbsent(word, k -> new ArrayList<>()).add(i);
        }
        index = new TreeMap<>();
        words.forEach((word, holders) -> index.put(word, holders.stream().mapToInt(Integer::intValue).toArray()));
    }

    /** Our own list, read once. */
    public static VoyagePlaces load() {
        try (InputStream raw = VoyagePlaces.class.getResourceAsStream(LIST)) {
            if (raw == null) throw new IllegalStateException("VOYAGE_PLACES");
            return new VoyagePlaces(new GZIPInputStream(raw));
        } catch (IOException error) {
            throw new UncheckedIOException(error);
        }
    }

    public int size() { return places.length; }

    /**
     * The places whose names (or other names) start with each word typed: towns first, then the best known. Between 2 and 100
     * characters, otherwise nothing.
     */
    public List<Place> search(String query) {
        if (query == null) return List.of();
        String typed = query.strip();
        if (typed.length() < 2 || typed.length() > 100) return List.of();
        String plain = plain(typed);
        if (plain.isEmpty()) return List.of();
        String[] asked = plain.split(" ");
        String longest = Arrays.stream(asked).max(Comparator.comparingInt(String::length)).orElseThrow();
        Set<Integer> found = new LinkedHashSet<>();
        for (int[] holders : index.subMap(longest, true, longest + Character.MAX_VALUE, true).values()) {
            for (int holder : holders) found.add(holder);
        }
        return found.stream().filter(i -> Arrays.stream(asked).allMatch(a -> Arrays.stream(words[i]).anyMatch(w -> w.startsWith(a))))
                .sorted(Comparator.comparing((Integer i) -> !places[i].town())
                        .thenComparing(i -> !plains[i].startsWith(plain))
                        .thenComparing(i -> i))
                .limit(SHOWN).map(i -> places[i]).toList();
    }

    public Optional<Place> byId(String id) {
        if (id == null || !ID.matcher(id).matches()) return Optional.empty();
        Integer i = byId.get(id);
        return i == null ? Optional.empty() : Optional.of(places[i]);
    }

    private static String nearest(List<Row> towns, Row from) {
        Row best = null;
        double bestMetres = Double.MAX_VALUE;
        for (Row town : towns) {
            if (town.plain.equals(from.plain)) continue;
            double m = metres(town.latitude, town.longitude, from.latitude, from.longitude);
            if (m < bestMetres) {
                bestMetres = m;
                best = town;
            }
        }
        return best == null ? null : best.name;
    }

    static double metres(double latitude, double longitude, double otherLatitude, double otherLongitude) {
        return Math.hypot((latitude - otherLatitude) * 111_000,
                (longitude - otherLongitude) * 111_000 * Math.cos(Math.toRadians(latitude)));
    }

    /** Small letters and digits only, without accents, one space between words. */
    static String plain(String text) {
        String flat = Normalizer.normalize(text.toLowerCase(Locale.ROOT).replace("œ", "oe").replace("æ", "ae"), Normalizer.Form.NFD)
                .replaceAll("\\p{M}+", "");
        return flat.replaceAll("[^a-z0-9]+", " ").strip();
    }

    @Override public String toString() { return "VoyagePlaces[" + places.length + "]"; }
}
