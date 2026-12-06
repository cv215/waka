package com.waka.identity.files;

import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** E6: the name of a file in the library, and the name of the downloaded file. */
class MediaLibraryNamesTest {
    private static final char RLO = (char) 0x202E, LRI = (char) 0x2066, NBSP = (char) 0xA0, IDEO_SPACE = (char) 0x3000;

    @Test void aNameIsTrimmedAndKeptOtherwise() {
        assertEquals("Affiche lancement", MediaLibrary.cleanName("Affiche lancement"));
        assertEquals("Affiche lancement", MediaLibrary.cleanName("  Affiche lancement  "));
        assertEquals("Affiche été", MediaLibrary.cleanName(NBSP + "Affiche été" + IDEO_SPACE));
        assertEquals("Promo " + new String(Character.toChars(0x1F697)), MediaLibrary.cleanName("Promo " + new String(Character.toChars(0x1F697))));
        assertEquals("x".repeat(80), MediaLibrary.cleanName("x".repeat(80)));
        assertEquals("y".repeat(80), MediaLibrary.cleanName("   " + "y".repeat(80) + "   "));
    }

    @Test void hiddenCharactersAndWrongLengthsAreRefused() {
        for (String name : new String[] { null, "", "   ", NBSP + "", "x".repeat(81), "Affiche\tlancement", "Affiche\nlancement",
                "\tAffiche", "Affiche" + (char) 0x7F, "Affiche" + (char) 0x85, "gpj" + RLO + ".exe", "Affiche" + LRI + "x",
                "Affiche" + (char) 0x200E, "Affiche" + (char) 0x061C, "Affiche" + (char) 0x2028, "Affiche" + (char) 0xFEFF,
                "Affiche" + (char) 0xD83D, (char) 0xDE97 + "Affiche", "Affiche" + (char) 0xFFFF, "z".repeat(400) }) {
            var error = assertThrows(MediaException.class, () -> MediaLibrary.cleanName(name), String.valueOf(name == null ? null : name.length()));
            assertEquals(MediaException.Code.INVALID_REQUEST, error.code());
        }
    }

    @Test void theDownloadNameIsPlainAsciiWithoutAnythingAQuoteOrAPathCouldUse() {
        assertEquals("Affiche lancement", MediaLibrary.downloadName("Affiche lancement"));
        assertEquals("Affiche ete Douala", MediaLibrary.downloadName("Affiche été : Douala"));
        assertEquals("etc passwd", MediaLibrary.downloadName("../../etc/passwd"));
        assertEquals("a b c", MediaLibrary.downloadName("a\"b\\c"));
        assertEquals("fichier", MediaLibrary.downloadName("日本"));
        assertEquals("fichier", MediaLibrary.downloadName("..."));
        assertEquals("Plan-media_2027", MediaLibrary.downloadName("Plan-media_2027"));
        assertTrue(MediaLibrary.downloadName("é".repeat(80)).matches("e{80}"));
    }
}
