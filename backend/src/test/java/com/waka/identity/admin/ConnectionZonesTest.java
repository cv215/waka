package com.waka.identity.admin;

import com.waka.identity.admin.ConnectionZones.CityCount;
import com.waka.identity.admin.ConnectionZones.Count;
import com.waka.identity.admin.ConnectionZones.Row;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * Connections by town (founder, 7 December 2026): « bleu pour les chauffeurs et vert pour les passagers ». Each town of
 * the list with its centre and exact counts; elsewhere in Cameroon and no town at all apart; the total is everybody.
 */
class ConnectionZonesTest {
    private static final Instant NOW = Instant.parse("2026-12-07T08:00:00Z");

    @Test void eachTownWithItsCentreTheBusiestFirst() {
        var view = ConnectionZones.assemble(NOW, List.of(new Row("KUMBO", 0, 1), new Row("DOUALA", 2, 5), new Row("YAOUNDE", 1, 9),
                new Row(CameroonCities.OTHER, 1, 2), new Row(null, 0, 3), new Row("VILLE_RETIREE", 0, 1)));
        assertEquals(List.of(new CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 1, 9), new CityCount("DOUALA", "Douala", 4.051, 9.768, 2, 5),
                new CityCount("KUMBO", "Kumbo", 6.2, 10.667, 0, 1)), view.cities(), "the small town too, with its exact count");
        assertEquals(new Count(1, 3), view.elsewhere(), "elsewhere, and a code the list no longer knows");
        assertEquals(new Count(0, 3), view.unknown());
        assertEquals(new Count(4, 21), view.total(), "everybody");
        assertEquals(30, view.days());
    }

    @Test void nobody() {
        var view = ConnectionZones.assemble(NOW, List.of());
        assertEquals(List.of(), view.cities());
        assertEquals(new Count(0, 0), view.total());
    }
}
