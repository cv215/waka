package com.waka.geo;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.zip.GZIPInputStream;

/**
 * Our own list of places (founder, 15 December 2026: « Notre liste de lieux », « prends le max de sources »): free data
 * put together by {@code tools/lieux/construire.py}. Google's addresses may not be shown on another map. Everything is
 * kept in memory: no call leaves the server, nothing is billed, and what is typed is never logged.
 */
public final class OwnPlacesProvider implements PlacesProvider {
    private static final String LIST = "/geo/lieux-cameroun.tsv.gz", PREFIX = "ouimoon-";
    private static final double MAX_METRES = GooglePlacesProvider.MAX_SUGGESTION_METRES;
    private static final int SHOWN = 5;
    /** Small words nobody has to type right. */
    private static final Set<String> LINKS = Set.of("de", "du", "des", "d", "la", "le", "les", "l", "a", "au", "of", "the", "et", "and");
    /** What an English speaker types (or an abbreviation), as it is written in the list. */
    private static final Map<String, String> SAME = Map.ofEntries(Map.entry("market", "marche"), Map.entry("hospital", "hopital"),
            Map.entry("school", "ecole"), Map.entry("airport", "aeroport"), Map.entry("church", "eglise"), Map.entry("pharmacy", "pharmacie"),
            Map.entry("bakery", "boulangerie"), Map.entry("university", "universite"), Map.entry("stadium", "stade"), Map.entry("junction", "carrefour"),
            Map.entry("crossroads", "carrefour"), Map.entry("roundabout", "rond"), Map.entry("st", "saint"), Map.entry("ste", "sainte"),
            Map.entry("saint", "st"), Map.entry("sainte", "ste"), Map.entry("bvd", "boulevard"), Map.entry("bd", "boulevard"),
            Map.entry("av", "avenue"), Map.entry("chu", "universitaire"), Map.entry("embassy", "ambassade"), Map.entry("station", "gare"));
    private static final int NAME = 0, OTHER = 1, WHERE = 2;

    private record Place(String id, String name, String plain, String where, GeoPoint point, double latitude, double longitude, int weight) { }
    private record Found(Place place, double score) { }

    private final GeoPoint centre;
    private final Place[] places;
    private final Map<String, Place> byId;
    /** Every word of the list in order, and for each the places holding it: {@code place * 4 + field}. */
    private final String[] words;
    private final int[][] holders;
    private final PlaceTiles tiles;

    public OwnPlacesProvider(GeoPoint centre) { this(centre, open()); }

    OwnPlacesProvider(GeoPoint centre, InputStream list) {
        if (centre == null || list == null) throw new IllegalArgumentException("PLACES_CONFIGURATION");
        this.centre = centre;
        List<Place> all = new ArrayList<>();
        List<PlaceTiles.Mark> marks = new ArrayList<>();
        TreeMap<String, List<Integer>> index = new TreeMap<>();
        Map<String, String> shared = new HashMap<>(); // « Bastos, Yaoundé » is written once in memory
        try (var reader = new BufferedReader(new InputStreamReader(list, StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) {
                String[] f = line.split("\t", -1);
                if (f.length != 9) throw new IllegalArgumentException("PLACES_LIST");
                int n = all.size();
                var point = new GeoPoint(new BigDecimal(f[4]), new BigDecimal(f[5]));
                String plain = plain(f[1]);
                all.add(new Place(PREFIX + f[0], f[1], plain, shared.computeIfAbsent(f[3], w -> w), point,
                        point.latitude().doubleValue(), point.longitude().doubleValue(), Integer.parseInt(f[6])));
                // Mapbox already writes the streets, and the towns and districts that come from OpenStreetMap as its own do.
                boolean written = f[8].equals("rue") || Set.of("ville", "quartier", "village").contains(f[8]) && f[7].contains("osm");
                if (!written) marks.add(new PlaceTiles.Mark(f[0], f[1], shared.computeIfAbsent(f[8], k -> k), Integer.parseInt(f[6]),
                        point.latitude().doubleValue(), point.longitude().doubleValue()));
                Set<String> name = wordsOf(plain);
                Set<String> other = new HashSet<>();
                for (String alias : f[2].split("\\|")) other.addAll(wordsOf(plain(alias)));
                other.removeAll(name);
                Set<String> where = new HashSet<>(Arrays.asList(plain(f[3]).split(" ")));
                where.removeAll(name);
                where.removeAll(other);
                put(index, name, n * 4 + NAME);
                put(index, other, n * 4 + OTHER);
                put(index, where, n * 4 + WHERE);
            }
        } catch (IOException error) {
            throw new UncheckedIOException(error);
        }
        places = all.toArray(Place[]::new);
        tiles = new PlaceTiles(marks);
        byId = new HashMap<>(places.length * 2);
        for (Place place : places) byId.put(place.id, place);
        words = index.keySet().toArray(String[]::new);
        holders = index.values().stream().map(l -> l.stream().mapToInt(Integer::intValue).toArray()).toArray(int[][]::new);
    }

    private static InputStream open() {
        try {
            InputStream raw = OwnPlacesProvider.class.getResourceAsStream(LIST);
            if (raw == null) throw new IllegalStateException("PLACES_LIST");
            return new GZIPInputStream(raw);
        } catch (IOException error) {
            throw new UncheckedIOException(error);
        }
    }

    /** How many places the list holds (the founder's map button checks it is not empty). */
    public int size() { return places.length; }

    /** The same places, for the names written on the map. */
    public PlaceTiles tiles() { return tiles; }

    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) {
        if (query == null || query.strip().length() < 2 || query.length() > 100 || !token(sessionToken)) {
            throw new IllegalArgumentException("INVALID_QUERY");
        }
        String plain = plain(query);
        List<String> typed = new ArrayList<>(Arrays.asList(plain.split(" ")));
        if (typed.stream().anyMatch(w -> !LINKS.contains(w))) typed.removeIf(LINKS::contains);
        typed.removeIf(String::isEmpty);
        if (typed.isEmpty()) return List.of();
        // One letter alone matches a large part of the list: the last one typed is enough (« marché b »).
        String last = typed.getLast();
        typed.removeIf(w -> w.length() == 1 && w != last && !Character.isDigit(w.charAt(0)));
        if (typed.size() > 8) typed = typed.subList(0, 8);
        List<Found> found = search(typed, plain, near, false);
        // « bona moussadi », « ekunu »: only when the right spelling gives little.
        if (found.size() < 3 && typed.size() == 2) merge(found, search(List.of(typed.get(0) + typed.get(1)), plain, near, false), 10);
        if (found.size() < 3) merge(found, search(typed, plain, near, true), 25);
        found.sort(Comparator.comparingDouble(Found::score).reversed().thenComparing(f -> f.place.id));
        List<Suggestion> out = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (Found f : found) {
            if (!seen.add(f.place.plain + "/" + f.place.where)) continue;
            out.add(new Suggestion(f.place.id, f.place.name, f.place.where));
            if (out.size() == SHOWN) break;
        }
        return out;
    }

    @Override public GeoPoint location(String placeId, String sessionToken) {
        if (placeId == null || !placeId.matches("[A-Za-z0-9_-]{10,300}") || !token(sessionToken)) {
            throw new IllegalArgumentException("INVALID_PLACE");
        }
        Place place = byId.get(placeId);
        return place == null ? null : place.point;
    }

    private static void merge(List<Found> into, List<Found> more, double less) {
        Set<String> known = new HashSet<>();
        for (Found f : into) known.add(f.place.id);
        for (Found f : more) if (known.add(f.place.id)) into.add(new Found(f.place, f.score - less));
    }

    /** Every typed word must be found in the place: its name, another of its names, or where it is. */
    private List<Found> search(List<String> typed, String whole, GeoPoint near, boolean loose) {
        Map<Integer, Double> kept = null;
        for (String word : typed) {
            Map<Integer, Double> here = new HashMap<>();
            collect(here, word, 1);
            String same = SAME.get(word);
            if (same != null) collect(here, same, 0.95);
            if (loose) misspelt(here, word);
            if (kept != null) {
                Map<Integer, Double> before = kept;
                here.keySet().retainAll(before.keySet());
                here.replaceAll((place, score) -> score + before.get(place));
            }
            if (here.isEmpty()) return new ArrayList<>();
            kept = here;
        }
        GeoPoint around = near == null ? centre : near;
        double latitude = around.latitude().doubleValue(), longitude = around.longitude().doubleValue();
        List<Found> out = new ArrayList<>();
        for (var entry : kept.entrySet()) {
            Place place = places[entry.getKey()];
            double metres = metres(latitude, longitude, place);
            if (near != null && metres > MAX_METRES) continue; // as with Google: never a place of another city
            double match = entry.getValue() / typed.size();
            double score = match * 100 + place.weight * 0.5 - Math.min(40, metres / 1000);
            if (place.plain.equals(whole)) score += 45;
            else if (place.plain.startsWith(whole)) score += 15;
            // « pharmacie » alone: the short names first, not « Pharmacie … » of ten words.
            score -= Math.min(12, Math.max(0, place.plain.length() - whole.length()) * 0.3);
            out.add(new Found(place, score));
        }
        return out;
    }

    private void collect(Map<Integer, Double> here, String word, double worth) {
        int at = Arrays.binarySearch(words, word);
        for (int i = at < 0 ? -at - 1 : at; i < words.length && words[i].startsWith(word); i++) {
            take(here, i, worth * (words[i].length() == word.length() ? 1 : 0.8));
        }
    }

    /** One wrong letter from four letters, two from eight; the first letter is taken as right. */
    private void misspelt(Map<Integer, Double> here, String word) {
        if (word.length() < 4) return;
        int most = word.length() >= 8 ? 2 : 1;
        int at = Arrays.binarySearch(words, word.substring(0, 1));
        for (int i = at < 0 ? -at - 1 : at; i < words.length && words[i].charAt(0) == word.charAt(0); i++) {
            if (Math.abs(words[i].length() - word.length()) <= most && distance(word, words[i], most) <= most) take(here, i, 0.7);
        }
    }

    private void take(Map<Integer, Double> here, int word, double worth) {
        for (int holder : holders[word]) {
            int field = holder & 3;
            here.merge(holder >> 2, worth * (field == NAME ? 1 : field == OTHER ? 0.9 : 0.4), Math::max);
        }
    }

    private static int distance(String a, String b, int most) {
        int[] before = new int[b.length() + 1], now = new int[b.length() + 1];
        for (int j = 0; j <= b.length(); j++) before[j] = j;
        for (int i = 1; i <= a.length(); i++) {
            now[0] = i;
            int best = i;
            for (int j = 1; j <= b.length(); j++) {
                now[j] = Math.min(Math.min(now[j - 1], before[j]) + 1, before[j - 1] + (a.charAt(i - 1) == b.charAt(j - 1) ? 0 : 1));
                best = Math.min(best, now[j]);
            }
            if (best > most) return best;
            int[] swap = before;
            before = now;
            now = swap;
        }
        return before[b.length()];
    }

    /** The words of a name, and its neighbours joined: « Biyem-Assi » is also found by « biyemassi ». */
    private static Set<String> wordsOf(String plain) {
        Set<String> out = new HashSet<>();
        if (plain.isEmpty()) return out;
        String[] parts = plain.split(" ");
        out.addAll(Arrays.asList(parts));
        if (parts.length <= 3) for (int i = 1; i < parts.length; i++) out.add(parts[i - 1] + parts[i]);
        return out;
    }

    private static void put(Map<String, List<Integer>> index, Set<String> words, int holder) {
        for (String word : words) if (!word.isEmpty()) index.computeIfAbsent(word, w -> new ArrayList<>()).add(holder);
    }

    /** Small letters and digits only, without accents, one space between words. */
    static String plain(String text) {
        String flat = Normalizer.normalize(text.toLowerCase(Locale.ROOT).replace("œ", "oe").replace("æ", "ae"), Normalizer.Form.NFD)
                .replaceAll("\\p{M}+", "");
        return flat.replaceAll("[^a-z0-9]+", " ").strip();
    }

    private static double metres(double latitude, double longitude, Place place) {
        return Math.hypot((latitude - place.latitude) * 111_000,
                (longitude - place.longitude) * 111_000 * Math.cos(Math.toRadians(latitude)));
    }

    private static boolean token(String value) { return value != null && value.matches("[A-Za-z0-9_-]{16,64}"); }

    @Override public String toString() { return "OwnPlacesProvider[" + places.length + "]"; }
}
