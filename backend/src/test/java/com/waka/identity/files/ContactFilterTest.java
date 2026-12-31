package com.waka.identity.files;

import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Founder, 9 December 2026: no phone number, link or e-mail address in the messages of a ride, whatever the way it is
 * written; the review of the same day listed the tricks a user would try (other digits, invisible characters, other
 * separators, other address endings).
 */
class ContactFilterTest {
    @Test void aNumberIsFoundHoweverItIsWritten() {
        for (String text : List.of("Appelle-moi au 690123456", "6 90 12 34 56", "+237 690-123-456", "69O.12.34.56", "690|12|34|56",
                "690~12~34~56", "690 – 12 – 34 – 56", "690•12•34•56", "690=12=34=56",
                "690​12​34​56", "690­12­34­56", "690⁠12﻿34‍56",
                "٦٩٠١٢٣٤٥٦", "६९०१२३४५६",
                "６９０１２３４５６", "690\n12\n34\n56", "six cent: 690 l2 34 56")) {
            assertTrue(ContactFilter.containsContact(text), text);
        }
    }

    @Test void anAddressOrALinkIsFound() {
        for (String text : List.of("paul.etoa@exemple.cm", "paul​@​exemple​.com", "paul arobase exemple point cm",
                "https://exemple.cm/ma-position", "www.exemple.com", "wa.me/237690123456", "t.me/pauletoa", "exemple . com",
                "exemple.dev", "exemple.ai", "exemple.tv", "exemple.ru", "exemple.de", "exemple.co.uk", "exemple​.sh")) {
            assertTrue(ContactFilter.containsContact(text), text);
        }
    }

    /** Founder, 31 December 2026: in a request to the assistance, the other person reads the words, never the way to reach. */
    @Test void onlyTheContactIsHidden() {
        String h = ContactFilter.HIDDEN;
        assertEquals("Le sac est noir, appelle le " + h + " merci", ContactFilter.hidden("Le sac est noir, appelle le 6 90 12 34 56 merci"));
        assertEquals("Mon sac : " + h + ". Il est noir.", ContactFilter.hidden("Mon sac : +237 690-123-456. Il est noir."));
        assertEquals("Écris à " + h + " ou " + h, ContactFilter.hidden("Écris à paul.etoa@exemple.cm ou https://exemple.cm/ma-position"));
        assertEquals("Payé 2 000 F, référence " + h + ", à 10 h 30", ContactFilter.hidden("Payé 2 000 F, référence 8412345678, à 10 h 30"));
        for (String kept : List.of("Le prix est 2 000 F, j'arrive dans 5 minutes", "Un sac noir, à l'arrière.\nIl y a 3 cahiers dedans.")) assertEquals(kept, ContactFilter.hidden(kept));
        assertNull(ContactFilter.hidden(null));
    }

    /** Whatever the trick, nothing readable is left: at worst the whole text is hidden from the other person. */
    @Test void noTrickIsLeftReadable() {
        for (String text : List.of("Appelle-moi au 690123456", "69O.12.34.56", "690|12|34|56", "690\n12\n34\n56", "six cent: 690 l2 34 56",
                "６９０１２３４５６", "\u0666\u0669\u0660\u0661\u0662\u0663\u0664\u0665\u0666", "690\u200b12\u200b34\u200b56", "paul arobase exemple point cm",
                "paul\u200b@\u200bexemple\u200b.com", "exemple . com", "wa.me/237690123456", "exemple\u200b.sh")) {
            String shown = ContactFilter.hidden("Mon sac est noir. " + text);
            assertFalse(ContactFilter.containsContact(shown), text);
            assertTrue(shown.contains(ContactFilter.HIDDEN), text);
        }
    }

    @Test void ordinaryMessagesPass() {
        for (String text : List.of("J'arrive", "Je suis devant la pharmacie", "Le prix est 2 000 F, j'arrive dans 5 minutes",
                "D'accord. Me voici au carrefour", "J'arrive. To be sure, je suis en bleu", "Rendez-vous à 10 h 30, 2 personnes",
                "Je suis au 3e carrefour après la station", "Ok, merci ! 👍", "Nous sommes 👨‍👩‍👧 trois",
                "Il fait 30 degrés, je suis à l'ombre")) {
            assertFalse(ContactFilter.containsContact(text), text);
        }
    }
}
