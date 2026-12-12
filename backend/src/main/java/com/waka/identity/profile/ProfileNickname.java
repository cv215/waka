package com.waka.identity.profile;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * The name a driver calls the client by (founder, 12 December 2026): « rends le choix vraiment libre ne restreint pas
 * sauf aux gros mots ». Any letters, digits, signs and emojis, 1 to 30 characters, except:
 * <ul>
 *   <li>swear words and slurs (French, Cameroonian French and Pidgin, English), listed in
 *       {@code identity/nickname-blocked-words.txt};</li>
 *   <li>a phone number (six digits or more), an e-mail address or a link: the decision of 9 December 2026 that no
 *       number passes between client and driver still holds (form answer « Libre sauf numéros »);</li>
 *   <li>invisible characters that reorder or hide text.</li>
 * </ul>
 */
public final class ProfileNickname {
    public static final int MAX_CODE_POINTS = 30;
    /** Six digits or more is a phone number or the start of one. */
    public static final int MAX_DIGITS = 5;
    /** Any run of spaces, including no-break and other Unicode spaces, and tabs or line breaks. */
    private static final Pattern SPACES = Pattern.compile("[\\p{Z}\\s]+");
    /**
     * A web address: a protocol, \u00AB www. \u00BB, a dot glued between a letter or digit and two letters or more (\u00AB waka.dev \u00BB,
     * \u00AB wa.me \u00BB), or a spaced dot before a usual ending (\u00AB paul . com \u00BB). \u00AB Dr. Ngo \u00BB stays free.
     */
    private static final Pattern LINK = Pattern.compile(
            "(?iu)(https?|www\\s*\\.|://|[\\p{L}\\p{N}]\\.\\p{L}{2,}|[\\p{L}\\p{N}]\\s*\\.\\s*(com|net|org|cm|fr|info|biz|me|io|app|co|ly|link|site|online|xyz|gg|tv|dev|shop|ru|ai|tk)\\b)");
    private static final int ZERO_WIDTH_JOINER = 0x200D;
    /** More combining marks in a row than any written language needs piles signs over the text. */
    private static final int MAX_MARKS_IN_A_ROW = 3;
    /** Characters that show nothing although they are not spaces nor format characters (review of 12 December 2026). */
    private static final Set<Integer> BLANK = Set.of(0x115F, 0x1160, 0x17B4, 0x17B5, 0x2800, 0x3164, 0xFFA0);
    private static final Blocked BLOCKED = Blocked.load();

    private ProfileNickname() { }

    public static String normalize(String input) {
        if (input == null) return null;
        String text = SPACES.matcher(Normalizer.normalize(input, Normalizer.Form.NFC)).replaceAll(" ").strip();
        int count = text.codePointCount(0, text.length());
        if (count < 1 || count > MAX_CODE_POINTS) throw invalid();
        int digits = 0, marks = 0;
        boolean visible = false;
        StringBuilder bare = new StringBuilder(text.length());
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            i += Character.charCount(point);
            int type = Character.getType(point);
            if (type == Character.CONTROL || type == Character.PRIVATE_USE || type == Character.UNASSIGNED || BLANK.contains(point)
                    || type == Character.SURROGATE || (type == Character.FORMAT && point != ZERO_WIDTH_JOINER)) throw invalid();
            boolean mark = type == Character.NON_SPACING_MARK || type == Character.ENCLOSING_MARK || type == Character.COMBINING_SPACING_MARK;
            marks = mark ? marks + 1 : 0;
            if (marks > MAX_MARKS_IN_A_ROW) throw invalid();
            // Every kind of number counts: \u00AB 6 \u00BB, \u00AB \uFF16 \u00BB, \u00AB \u2465 \u00BB, \u00AB \u2076 \u00BB, \u00AB \u2165 \u00BB.
            if (Character.isDigit(point) || type == Character.OTHER_NUMBER || type == Character.LETTER_NUMBER) digits++;
            if (point != ' ' && !mark && point != ZERO_WIDTH_JOINER) visible = true;
            // The joiner only glues emojis together: it never hides a word or an address (\u00AB f\u200Duck \u00BB, \u00AB a\u200D.com \u00BB).
            if (point != ZERO_WIDTH_JOINER) bare.appendCodePoint(point);
        }
        String plain = bare.toString();
        if (!visible || digits > MAX_DIGITS || plain.indexOf('@') >= 0 || plain.indexOf(0xFF20) >= 0 || LINK.matcher(plain).find()) throw invalid();
        if (BLOCKED.matches(plain)) throw invalid();
        return text;
    }

    /**
     * What a driver sees when the client chose nothing: the first word of his name, only if it passes the same rule as a
     * nickname (review of 12 December 2026: a name typed as « 0699123456 » or « a@b.cm Paul » must never reach the
     * driver); otherwise null, and the driver's app says « Client ».
     */
    public static String firstWord(String name) {
        if (name == null) return null;
        String text = SPACES.matcher(name).replaceAll(" ").strip();
        if (text.isEmpty()) return null;
        try { return normalize(text.split(" ")[0]); }
        catch (ProfileException refused) { return null; }
    }

    private static ProfileException invalid() { return new ProfileException(ProfileException.Code.INVALID_REQUEST); }

    /**
     * Lower case without accents, the usual look-alike digits and signs read as letters (« c0nn@rd »), anything else a
     * space, and a letter repeated in a row kept once (« connnnard »). The list is folded the same way.
     */
    static String fold(String text) {
        // NFKD also reads the wide and mathematical forms of a letter as the letter itself (« ｆｕｃｋ », « 𝐟𝐮𝐜𝐤 »).
        String plain = lookAlikes(Normalizer.normalize(text, Normalizer.Form.NFKD).toLowerCase(Locale.ROOT));
        StringBuilder out = new StringBuilder(plain.length());
        int last = -1;
        for (int i = 0; i < plain.length();) {
            int point = plain.codePointAt(i);
            i += Character.charCount(point);
            if (Character.getType(point) == Character.NON_SPACING_MARK) continue;
            int letter = switch (point) {
                case '0' -> 'o'; case '1', '!', '|' -> 'i'; case '3' -> 'e'; case '4', '@' -> 'a';
                case '5', '$' -> 's'; case '7' -> 't'; case '8' -> 'b';
                default -> Character.isLetter(point) ? point : ' ';
            };
            if (letter == last) continue;
            out.appendCodePoint(letter);
            last = letter;
        }
        return out.toString().trim();
    }

    /** Cyrillic and Greek letters drawn like Latin ones, read as those (« fuсk » written with a Cyrillic « с »). */
    private static String lookAlikes(String text) {
        StringBuilder out = new StringBuilder(text.length());
        text.codePoints().forEach(point -> out.appendCodePoint(switch (point) {
            case 0x430, 0x3B1 -> 'a'; case 0x432, 0x3B2 -> 'b'; case 0x441 -> 'c'; case 0x501 -> 'd'; case 0x435, 0x3B5 -> 'e';
            case 0x43D -> 'h'; case 0x456, 0x3B9 -> 'i'; case 0x458 -> 'j'; case 0x43A, 0x3BA -> 'k'; case 0x43C -> 'm';
            case 0x3B7 -> 'n'; case 0x43E, 0x3BF -> 'o'; case 0x440, 0x3C1 -> 'p'; case 0x455, 0x3C2 -> 's';
            case 0x442, 0x3C4 -> 't'; case 0x3C5 -> 'u'; case 0x3BD -> 'v'; case 0x445, 0x3C7 -> 'x'; case 0x443, 0x4AF -> 'y';
            default -> point;
        }));
        return out.toString();
    }

    /** The blocked words: whole words, word beginnings (« fuck* » also takes « fucking »), and long ones anywhere. */
    record Blocked(Set<String> words, List<String> prefixes, List<String> anywhere) {
        /** A blocked word this long is also found glued inside a longer text (« grosconnard »). */
        static final int GLUED = 6;

        boolean matches(String text) {
            String folded = fold(text);
            if (folded.isEmpty()) return false;
            String[] tokens = folded.split(" +");
            StringBuilder letters = new StringBuilder(), spelled = new StringBuilder();
            boolean allSingle = tokens.length > 1;
            for (String token : tokens) {
                if (words.contains(token)) return true;
                for (String prefix : prefixes) if (token.startsWith(prefix)) return true;
                letters.append(token);
                if (token.codePointCount(0, token.length()) == 1) spelled.append(token); else allSingle = false;
            }
            // « p u t e », « f.u.c.k »: letters typed apart.
            if (allSingle) {
                String joined = collapse(spelled.toString());
                if (words.contains(joined)) return true;
                for (String prefix : prefixes) if (joined.startsWith(prefix)) return true;
            }
            String glued = collapse(letters.toString());
            for (String word : anywhere) if (glued.contains(word)) return true;
            return false;
        }

        private static String collapse(String text) { return fold(text).replace(" ", ""); }

        static Blocked load() {
            var stream = ProfileNickname.class.getResourceAsStream("/identity/nickname-blocked-words.txt");
            if (stream == null) throw new IllegalStateException("identity/nickname-blocked-words.txt is missing");
            Set<String> words = new HashSet<>();
            List<String> prefixes = new ArrayList<>(), anywhere = new ArrayList<>();
            try (var reader = new BufferedReader(new InputStreamReader(stream, StandardCharsets.UTF_8))) {
                for (String line; (line = reader.readLine()) != null;) {
                    String entry = line.strip();
                    if (entry.isEmpty() || entry.startsWith("#")) continue;
                    boolean prefix = entry.endsWith("*");
                    String folded = collapse(prefix ? entry.substring(0, entry.length() - 1) : entry);
                    if (folded.isEmpty()) continue;
                    if (prefix) prefixes.add(folded); else words.add(folded);
                    if (folded.length() >= GLUED) anywhere.add(folded);
                }
            } catch (IOException e) {
                throw new UncheckedIOException(e);
            }
            return new Blocked(Set.copyOf(words), List.copyOf(prefixes), List.copyOf(anywhere));
        }
    }
}
