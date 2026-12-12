package com.waka.identity.profile;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/** Founder, 12 December 2026: what a driver calls the client by carries no number, no address and no full name. */
class ProfileNicknameTest {
    @Test void lettersAndTheUsualSignsOfANameAreKept() {
        assertEquals("Paul", ProfileNickname.normalize("  Paul "));
        assertEquals("Jean-Marc", ProfileNickname.normalize("Jean-Marc"));
        assertEquals("Ma'a Ngo", ProfileNickname.normalize("Ma'a   Ngo"));
        assertEquals("Élodie", ProfileNickname.normalize("E" + (char) 0x0301 + "lodie"));
        assertEquals("Dr. Ngo", ProfileNickname.normalize("Dr. Ngo"));
        assertNull(ProfileNickname.normalize(null), "null clears the nickname");
    }

    @Test void numbersAddressesAndLongTextsAreRefused() {
        for (String refused : new String[] { "", "   ", "Paul 6", "699000000", "paul@mail", "Paul_Etoa", "a b c d",
                "x".repeat(31), "--", "<b>Paul</b>", "Paul" + (char) 0x202e, "Paul+237" }) {
            assertThrows(ProfileException.class, () -> ProfileNickname.normalize(refused), refused);
        }
    }

    @Test void theFirstWordIsWhatADriverSawBefore() {
        assertEquals("Etoa", ProfileNickname.firstWord("Etoa Paul"));
        // Review of 12 December 2026: a full name with a no-break space or a tab still gives only its first word.
        assertEquals("Paul", ProfileNickname.firstWord("Paul" + (char) 0x00a0 + "Etoa"));
        assertEquals("Paul", ProfileNickname.firstWord("Paul" + (char) 9 + "Etoa"));
        // A number or an address typed as a name never reaches the driver.
        assertNull(ProfileNickname.firstWord("0699123456"));
        assertNull(ProfileNickname.firstWord("a@b.cm Paul"));
        assertNull(ProfileNickname.firstWord("Paul6 Etoa"));
        assertNull(ProfileNickname.firstWord("  "));
        assertNull(ProfileNickname.firstWord(null));
    }
}
