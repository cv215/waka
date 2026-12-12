package com.waka.identity.profile;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/**
 * Founder, 12 December 2026: « rends le choix vraiment libre ne restreint pas sauf aux gros mots »; and no phone number,
 * e-mail address or link, so that no number passes between client and driver (form answer « Libre sauf numéros »).
 */
class ProfileNicknameTest {
    @Test void theChoiceIsFree() {
        assertEquals("Franck", ProfileNickname.normalize("  Franck "));
        assertEquals("Jean-Marc", ProfileNickname.normalize("Jean-Marc"));
        assertEquals("Ma'a Ngo", ProfileNickname.normalize("Ma'a   Ngo"));
        assertEquals("Élodie", ProfileNickname.normalize("E" + (char) 0x0301 + "lodie"));
        assertEquals("Franck237", ProfileNickname.normalize("Franck237"));
        assertEquals("Le Grand Tonton du Mfoundi", ProfileNickname.normalize("Le Grand Tonton du Mfoundi"));
        assertEquals("Paul_Etoa", ProfileNickname.normalize("Paul_Etoa"));
        assertEquals("Boss 😎", ProfileNickname.normalize("Boss 😎"));
        assertEquals("👨‍👩‍👧", ProfileNickname.normalize("👨‍👩‍👧"), "an emoji sequence keeps its joiners");
        assertEquals("Dr. Ngo", ProfileNickname.normalize("Dr. Ngo"));
        // Names that only contain a blocked word inside them stay free.
        for (String name : new String[] { "Constance", "Dickson", "Pascal", "Cunégonde", "Bitang", "Nicole", "Toto" }) {
            assertEquals(name, ProfileNickname.normalize(name), name);
        }
        assertNull(ProfileNickname.normalize(null), "null clears the nickname");
    }

    @Test void numbersAddressesLinksAndHiddenCharactersAreRefused() {
        for (String refused : new String[] { "", "   ", "699000000", "6 99 00 00", "Paul 237 699", "paul@mail", "paul＠mail",
                "www.ouimoon", "wa.me/2376", "paul.com", "https://x", "x".repeat(31), "Paul" + (char) 0x202e,
                "Pa" + (char) 0x200B + "ul", "" + (char) 0x0301 }) {
            assertThrows(ProfileException.class, () -> ProfileNickname.normalize(refused), refused);
        }
    }

    @Test void swearWordsAreRefusedEvenDisguised() {
        for (String refused : new String[] { "Connard", "CONNNARD", "c0nn@rd", "Gros connard", "grosconnard", "Salope",
                "Fils de pute", "P U T E", "f.u.c.k", "Fucking boss", "Enculé", "Ashawo", "Wolowoss", "Motherfucker", "Bitch",
                "Le con", "Nique ta mère", "Bâtard" }) {
            assertThrows(ProfileException.class, () -> ProfileNickname.normalize(refused), refused);
        }
    }

    /** Review of 12 December 2026: the tricks that drew the same thing on screen while passing the rule. */
    @Test void disguisesSeenByTheReviewAreRefused() {
        String joiner = cp(0x200D);
        for (String refused : new String[] {
                "f" + joiner + "uck", "a" + joiner + ".com",                         // a joiner hiding a word or an address
                cp(0xFF46, 0xFF55, 0xFF43, 0xFF4B),                                   // wide « ｆｕｃｋ »
                cp(0x1D41F, 0x1D42E, 0x1D41C, 0x1D424),                               // mathematical bold « fuck »
                "fu" + cp(0x441) + "k", cp(0x441, 0x43E) + "n",                       // Cyrillic look-alikes
                "waka.dev", "x.shop", "x.ru",                                         // any glued web address
                cp(0x2460, 0x2461, 0x2462, 0x2463, 0x2464, 0x2465), "12" + cp(0x2076, 0x2077, 0x2078, 0x2079), // ①②③④⑤⑥, 12⁶⁷⁸⁹
                cp(0x3164), cp(0x2800, 0x2800),                                       // characters that show nothing
                "a" + cp(0x0301, 0x0302, 0x0303, 0x0304, 0x0305) }) {                 // signs piled up
            assertThrows(ProfileException.class, () -> ProfileNickname.normalize(refused), refused);
        }
        // Real first names that are swear words elsewhere stay free.
        for (String name : new String[] { "Dick", "Nazi", "Shittu", "Shitta", "Niquet" }) {
            assertEquals(name, ProfileNickname.normalize(name), name);
        }
    }

    private static String cp(int... points) { return new String(points, 0, points.length); }

    @Test void theFirstWordIsWhatADriverSawBefore() {
        assertEquals("Etoa", ProfileNickname.firstWord("Etoa Paul"));
        // Review of 12 December 2026: a full name with a no-break space or a tab still gives only its first word.
        assertEquals("Paul", ProfileNickname.firstWord("Paul" + (char) 0x00a0 + "Etoa"));
        assertEquals("Paul", ProfileNickname.firstWord("Paul" + (char) 9 + "Etoa"));
        assertEquals("Paul6", ProfileNickname.firstWord("Paul6 Etoa"));
        // A number, an address or a swear word typed as a name never reaches the driver.
        assertNull(ProfileNickname.firstWord("0699123456"));
        assertNull(ProfileNickname.firstWord("a@b.cm Paul"));
        assertNull(ProfileNickname.firstWord("Connard Paul"));
        assertNull(ProfileNickname.firstWord("  "));
        assertNull(ProfileNickname.firstWord(null));
    }
}
