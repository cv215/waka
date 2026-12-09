package com.waka.identity.files;

import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertFalse;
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

    @Test void ordinaryMessagesPass() {
        for (String text : List.of("J'arrive", "Je suis devant la pharmacie", "Le prix est 2 000 F, j'arrive dans 5 minutes",
                "D'accord. Me voici au carrefour", "J'arrive. To be sure, je suis en bleu", "Rendez-vous à 10 h 30, 2 personnes",
                "Je suis au 3e carrefour après la station", "Ok, merci ! 👍", "Nous sommes 👨‍👩‍👧 trois",
                "Il fait 30 degrés, je suis à l'ombre")) {
            assertFalse(ContactFilter.containsContact(text), text);
        }
    }
}
