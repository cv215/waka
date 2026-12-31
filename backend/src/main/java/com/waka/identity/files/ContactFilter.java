package com.waka.identity.files;

import java.text.Normalizer;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Founder, 9 December 2026: « le fait de laisser circuler les numéros de téléphone c'est aussi un problème ». A message
 * of a ride may not carry a phone number, a link or an e-mail address, even split with spaces, dots, dashes or any
 * other sign, hidden with invisible characters, or written with other digits (full-width, Arabic-Indic). Prices and
 * short numbers (« 2 000 F », « dans 5 minutes ») pass.
 */
public final class ContactFilter {
    /** Eight digits or more once the separators are removed: every Cameroon number has nine. */
    private static final Pattern PHONE = Pattern.compile("[0-9]{8,}");
    /** Invisible characters (zero-width spaces and joiners, soft hyphen, word joiner, byte order mark). */
    private static final Pattern INVISIBLE = Pattern.compile("[\\p{Cf}\\u00AD]");
    /** Everything that is neither a letter nor a digit: spaces, punctuation, dashes, bullets, symbols. */
    private static final Pattern SEPARATORS = Pattern.compile("[^\\p{L}\\p{Nd}]+");
    private static final Pattern EMAIL = Pattern.compile("[\\p{L}0-9._%+-]\\s*(@|\\(at\\)|\\[at\\]|\\barobase\\b)\\s*[\\p{L}0-9-]");
    /** Endings of an address typed with spaces around the dot (« exemple . com »): only those no sentence ends with. */
    private static final String SPACED = "com|net|org|cm|fr|info|biz|xyz|online|site|store|shop";
    /** Endings of an address typed as it is (« exemple.dev »). */
    private static final String JOINED = SPACED + "|io|me|app|ly|gl|co|link|page|to|dev|ai|tv|cc|ru|de|uk|us|eu|be|ca|ci|sn|ga|cg|ng"
            + "|ma|tn|cd|bj|tg|ml|bf|ne|td|gq|cf|gg|sh|cam|top|club|pro|live|blog|tech|space|website|click|me\\.uk|co\\.uk";
    private static final Pattern LINK = Pattern.compile("(https?:|www\\s*\\.|\\b(wa|t)\\s*\\.\\s*me\\b"
            + "|\\b[\\p{L}0-9-]{2,}\\s*\\.\\s*(" + SPACED + ")\\b|\\b[\\p{L}0-9-]{2,}\\.(" + JOINED + ")\\b)");

    private ContactFilter() { }

    public static boolean containsContact(String text) {
        if (text == null) return false;
        String plain = INVISIBLE.matcher(asciiDigits(Normalizer.normalize(text, Normalizer.Form.NFKC))).replaceAll("").toLowerCase(Locale.ROOT);
        // Letters that are often typed for digits in a number: « O » for 0, « l » or « I » for 1.
        String digits = SEPARATORS.matcher(plain).replaceAll("").replace('o', '0').replace('l', '1').replace('i', '1');
        return PHONE.matcher(onlyDigitRuns(digits)).find() || EMAIL.matcher(plain).find() || LINK.matcher(plain).find();
    }

    /** What the other person reads in place of a phone number, a link or an e-mail address. */
    public static final String HIDDEN = "[coordonnées masquées]";

    private static final Pattern EMAILS = Pattern.compile("[\\p{L}0-9._%+-]+\\s*(@|\\(at\\)|\\[at\\]|\\barobase\\b)\\s*[\\p{L}0-9-]+(\\.[\\p{L}0-9-]+)*", Pattern.CASE_INSENSITIVE);
    private static final Pattern LINKS = Pattern.compile("(https?:|www\\s*\\.|\\b(wa|t)\\s*\\.\\s*me\\b)\\S*"
            + "|\\b[\\p{L}0-9-]{2,}\\s*\\.\\s*(" + SPACED + ")\\b(/\\S*)?|\\b[\\p{L}0-9-]{2,}(\\.[\\p{L}0-9-]+)*\\.(" + JOINED + ")\\b(/\\S*)?", Pattern.CASE_INSENSITIVE);
    /** Eight digits or more, whatever separates them; a lone « O », « l » or « I » among them counts as one. */
    private static final Pattern NUMBERS = Pattern.compile("\\+?[0-9](?:[^\\p{L}\\p{Nd}]*(?:[0-9]|(?<!\\p{L})[OolLiI](?!\\p{L}))){7,}");

    /**
     * Founder, 31 December 2026 (« les deux parties ne peuvent plus se contacter »): the text as the other person reads it,
     * its phone numbers, links and e-mail addresses replaced. A trick these patterns do not isolate hides the whole text.
     */
    public static String hidden(String text) {
        if (!containsContact(text)) return text;
        String shown = INVISIBLE.matcher(asciiDigits(Normalizer.normalize(text, Normalizer.Form.NFKC))).replaceAll("");
        for (Pattern contact : List.of(EMAILS, LINKS, NUMBERS)) shown = contact.matcher(shown).replaceAll(HIDDEN);
        return containsContact(shown) ? HIDDEN : shown;
    }

    /** Every decimal digit of any script (Arabic-Indic, Devanagari, ...) as its ASCII digit. */
    private static String asciiDigits(String text) {
        StringBuilder out = new StringBuilder(text.length());
        text.codePoints().forEach(c -> {
            int digit = Character.getType(c) == Character.DECIMAL_DIGIT_NUMBER ? Character.digit(c, 10) : -1;
            if (digit >= 0) out.append((char) ('0' + digit)); else out.appendCodePoint(c);
        });
        return out.toString();
    }

    /**
     * Keeps the digits that follow one another once letters standing for digits were replaced, so « 69O 12 34 56 »
     * counts as nine digits, while « 2000 F pour 3 places » keeps its runs apart.
     */
    private static String onlyDigitRuns(String text) {
        StringBuilder runs = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            runs.append(c >= '0' && c <= '9' ? c : ' ');
        }
        return runs.toString();
    }
}
