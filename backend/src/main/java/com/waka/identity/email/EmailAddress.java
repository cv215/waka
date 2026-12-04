package com.waka.identity.email;

import java.util.Locale;
import java.util.regex.Pattern;

/**
 * An e-mail address as Ouimoon keeps it (K41): spaces around it removed, all lower case, plain ASCII, at most 254
 * characters. Addresses with quotes, comments, IP literals or non-ASCII letters are refused: Ouimoon only needs the
 * ordinary addresses of Gmail, Yahoo, Outlook and company domains.
 */
public final class EmailAddress {
    private static final Pattern LOCAL = Pattern.compile("[a-z0-9!#$%&'*+/=?^_`{|}~-]+(\\.[a-z0-9!#$%&'*+/=?^_`{|}~-]+)*");
    private static final Pattern LABEL = Pattern.compile("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?");

    private EmailAddress() { }

    /** @throws IllegalArgumentException when the value is not an address Ouimoon accepts */
    public static String normalize(String value) {
        if (value == null || value.length() > 320) throw new IllegalArgumentException("EMAIL_INVALID");
        String email = value.strip().toLowerCase(Locale.ROOT);
        if (email.isEmpty() || email.length() > 254 || !email.chars().allMatch(c -> c > 32 && c < 127)) {
            throw new IllegalArgumentException("EMAIL_INVALID");
        }
        int at = email.lastIndexOf('@');
        if (at < 1 || at != email.indexOf('@') || at == email.length() - 1) throw new IllegalArgumentException("EMAIL_INVALID");
        String local = email.substring(0, at), domain = email.substring(at + 1);
        if (local.length() > 64 || !LOCAL.matcher(local).matches()) throw new IllegalArgumentException("EMAIL_INVALID");
        String[] labels = domain.split("\\.", -1);
        if (labels.length < 2 || domain.length() > 253) throw new IllegalArgumentException("EMAIL_INVALID");
        for (String label : labels) {
            if (!LABEL.matcher(label).matches()) throw new IllegalArgumentException("EMAIL_INVALID");
        }
        if (!labels[labels.length - 1].matches("[a-z]{2,63}")) throw new IllegalArgumentException("EMAIL_INVALID");
        return email;
    }

    /** The part before the @, used only to refuse a password equal to it. */
    static String localPart(String normalized) { return normalized.substring(0, normalized.indexOf('@')); }
}
