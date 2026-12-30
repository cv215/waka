package com.waka.identity.email;

import java.security.SecureRandom;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** K41: the addresses Ouimoon keeps and the passwords it accepts. */
class EmailAddressPasswordTest {

    @Test void addressesAreTrimmedAndLowerCased() {
        assertEquals("paul.etoa@gmail.com", EmailAddress.normalize("  Paul.Etoa@Gmail.COM "));
        assertEquals("a+b@mail.example.cm", EmailAddress.normalize("a+b@mail.example.cm"));
    }

    @Test void unusualOrDangerousAddressesAreRefused() {
        for (String value : new String[] { null, "", "   ", "paul", "@gmail.com", "paul@", "paul@@gmail.com", "pa@ul@gmail.com",
                "paul@gmail", "paul@gmail.c0m", "paul@-gmail.com", "paul@gmail..com", ".paul@gmail.com", "paul.@gmail.com",
                "pa ul@gmail.com", "\"paul\"@gmail.com", "paul@[127.0.0.1]", "pàul@gmail.com", "paul@gmail.com\r\nBcc: x@y.com",
                "paul<script>@gmail.com", "a".repeat(65) + "@gmail.com", "a@" + "b".repeat(250) + ".com" }) {
            assertThrows(IllegalArgumentException.class, () -> EmailAddress.normalize(value), String.valueOf(value));
        }
    }

    @Test void passwordRulesFollowLengthAndCommonListOnly() {
        String email = "paul.etoa@gmail.com";
        assertTrue(PasswordHasher.acceptable("Soleil de Kribi 7".toCharArray(), email));
        assertTrue(PasswordHasher.acceptable("motsimplesansmajuscule".toCharArray(), email), "no forced mix of characters");
        assertFalse(PasswordHasher.acceptable("Court9!".toCharArray(), email), "too short");
        assertFalse(PasswordHasher.acceptable("x".repeat(129).toCharArray(), email), "too long");
        assertFalse(PasswordHasher.acceptable("aaaaaaaaaaaa".toCharArray(), email), "too few different characters");
        assertFalse(PasswordHasher.acceptable("Azertyuiop".toCharArray(), email), "common");
        assertFalse(PasswordHasher.acceptable("Motdepasse123".toCharArray(), email), "common");
        assertFalse(PasswordHasher.acceptable(email.toUpperCase().toCharArray(), email), "the address");
        assertFalse(PasswordHasher.acceptable("paul.etoa2026".toCharArray(), email), "built on the address");
        assertFalse(PasswordHasher.acceptable("ligne\nnouvelle1".toCharArray(), email), "control character");
        assertFalse(PasswordHasher.acceptable(null, email));
        assertTrue(PasswordHasher.acceptable("Soleil de Kribi 7".toCharArray(), null));
    }

    @Test void onlyASaltedSlowHashIsKeptAndChecked() {
        var hasher = new PasswordHasher(1_000, new SecureRandom());
        char[] password = "Soleil de Kribi 7".toCharArray();
        String first = hasher.hash(password), second = hasher.hash(password);
        assertNotEquals(first, second, "a new salt each time");
        assertFalse(first.contains("Soleil"));
        assertTrue(first.startsWith("pbkdf2-sha256$1000$"));
        assertTrue(hasher.matches(password, first));
        assertFalse(hasher.matches("Soleil de Kribi 8".toCharArray(), first));
        assertFalse(hasher.matches(password, null), "unknown account: dummy check, refused");
        assertFalse(hasher.matches(password, "pbkdf2-sha256$abc$def$ghi"));
        assertFalse(hasher.matches(password, "md5$1$2$3"));
        assertFalse(hasher.matches(null, first));
        assertTrue(new PasswordHasher(2_000, new SecureRandom()).outdated(first), "redone with more iterations later");
        assertFalse(hasher.outdated(first));
        assertThrows(IllegalArgumentException.class, () -> new PasswordHasher(10, new SecureRandom()));
    }

    @Test void messagesNeverPrintTheirContent() {
        var message = new EmailSender.Message("paul.etoa@gmail.com", "Ton code Ouimoon : 123456", "123456");
        assertFalse(message.toString().contains("123456"));
        assertFalse(message.toString().contains("paul"));
        assertThrows(IllegalArgumentException.class, () -> new EmailSender.Message("a@b.cm", "x".repeat(201), "y"));
    }
}
