package com.waka.identity.admin;

import com.waka.identity.admin.ConnectionZones.CityCount;
import com.waka.identity.admin.ConnectionZones.Count;
import com.waka.identity.admin.ConnectionZones.Row;
import java.time.Instant;
import java.util.List;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * Connections by town (founder, 7 December 2026): « bleu pour les chauffeurs et vert pour les passagers », « les innactifs
 * en rose ». Each town of the list with its centre and exact counts; elsewhere in Cameroon and no town at all apart; the
 * total is everybody.
 */
class ConnectionZonesTest {
    private static final Instant NOW = Instant.parse("2026-12-07T08:00:00Z");

    @Test void eachTownWithItsCentreTheBusiestFirst() {
        var view = ConnectionZones.assemble(NOW, List.of(new Row("KUMBO", 0, 0, 1), new Row("DOUALA", 2, 5, 1), new Row("YAOUNDE", 1, 4, 5),
                new Row(CameroonCities.OTHER, 1, 2, 0), new Row(null, 0, 3, 4), new Row("VILLE_RETIREE", 0, 1, 2)));
        assertEquals(List.of(new CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 1, 4, 5), new CityCount("DOUALA", "Douala", 4.051, 9.768, 2, 5, 1),
                new CityCount("KUMBO", "Kumbo", 6.2, 10.667, 0, 0, 1)), view.cities(), "the small town too, pink only, with its exact count");
        assertEquals(new Count(1, 3, 2), view.elsewhere(), "elsewhere, and a code the list no longer knows");
        assertEquals(new Count(0, 3, 4), view.unknown());
        assertEquals(new Count(4, 15, 13), view.total(), "everybody");
        assertEquals(30, view.days());
    }

    /**
     * « enleve toute limite de temps » (security review of 7 December 2026): only the closing of an account erases a town,
     * and nothing ever erases the anonymous counts. Any other DELETE on these tables, under whatever name, fails here.
     */
    @Test void onlyTheClosingOfAnAccountErasesATown() throws Exception {
        Pattern erase = Pattern.compile("(DELETE\\s+FROM|TRUNCATE(\\s+TABLE)?)\\s+connection_city(_day)?\\b", Pattern.CASE_INSENSITIVE);
        List<String> found;
        try (Stream<Path> files = Files.walk(Path.of("src/main"))) {
            found = files.filter(Files::isRegularFile).filter(f -> f.toString().endsWith(".java") || f.toString().endsWith(".sql"))
                    .flatMap(f -> {
                        try { return erase.matcher(Files.readString(f)).results().map(m -> f.getFileName() + ":" + m.group()); }
                        catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
                    }).sorted().toList();
        }
        assertEquals(List.of("AccountDeletions.java:DELETE FROM connection_city"), found,
                "the town goes with the account only; the counts by day are never erased");
        String deletions = Files.readString(Path.of("src/main/java/com/waka/identity/session/AccountDeletions.java"));
        assertEquals(1, Pattern.compile("\"connection_city\"").matcher(deletions).results().count(), "and once more, in the final erasure list");
    }

    @Test void nobody() {
        var view = ConnectionZones.assemble(NOW, List.of());
        assertEquals(List.of(), view.cities());
        assertEquals(new Count(0, 0, 0), view.total());
    }
}
