package com.waka.identity.profile;

import java.text.Normalizer;
import java.util.regex.Pattern;

/**
 * The first name or nickname a driver calls the client by (founder, 12 December 2026): 1 to 30 characters, at most three
 * words, letters only with spaces, hyphens, apostrophes and dots between them. No digit, so no phone number, and no
 * {@code @}, so no address, can be passed to the driver through it.
 */
public final class ProfileNickname {
    public static final int MAX_CODE_POINTS = 30;
    public static final int MAX_WORDS = 3;
    /** Any run of spaces, including no-break and other Unicode spaces, and tabs or line breaks. */
    private static final Pattern SPACES = Pattern.compile("[\\p{Z}\\s]+");
    private ProfileNickname() { }

    public static String normalize(String input) {
        if (input == null) return null;
        String text = SPACES.matcher(Normalizer.normalize(input, Normalizer.Form.NFC)).replaceAll(" ").strip();
        int count = text.codePointCount(0, text.length());
        if (count < 1 || count > MAX_CODE_POINTS || text.split(" ").length > MAX_WORDS) throw invalid();
        boolean letter = false;
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            int type = Character.getType(point);
            if (Character.isLetter(point)) letter = true;
            else if (!(type == Character.NON_SPACING_MARK || type == Character.COMBINING_SPACING_MARK
                    || point == ' ' || point == '-' || point == '\'' || point == 0x2019 || point == '.')) throw invalid();
            i += Character.charCount(point);
        }
        if (!letter) throw invalid();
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
}
