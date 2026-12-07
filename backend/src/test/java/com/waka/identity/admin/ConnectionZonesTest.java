package com.waka.identity.admin;

import com.waka.identity.admin.ConnectionZones.Cell;
import com.waka.identity.admin.ConnectionZones.Group;
import com.waka.identity.admin.ConnectionZones.Zone;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.assertEquals;

/**
 * Security review of 7 December 2026 (M1, M2): what the counts let an agent learn. A zone under 5 people is never
 * listed, nor its square; those people make « autres zones » with the people without a square; hidden under 5, that
 * group is left out of the total, so that the total minus the zones listed never gives it.
 */
class ConnectionZonesTest {
    private static final Instant NOW = Instant.parse("2026-12-07T08:00:00Z");

    @Test void aZoneUnderFiveIsNeverListedNorItsSquare() {
        var view = ConnectionZones.assemble(NOW, List.of(new Cell(389, 1151, 7, 3, 1), new Cell(405, 970, 2, 2, 2),
                new Cell(386, 1151, 5, 0, 5), new Cell(null, null, 1, 0, 0)));
        assertEquals(List.of(new Zone(389, 1151, 7, 43, 14), new Zone(386, 1151, 5, 0, 100)), view.zones(), "busiest first");
        assertEquals(new Group(null, null, null, true), view.others(), "Akwa's two and one without a square: under 5");
        assertEquals(new Group(12L, 25, 50, false), view.total(), "the hidden three are left out: 12, never 15");
    }

    @Test void fiveOthersOrMoreAreShownAndCounted() {
        var view = ConnectionZones.assemble(NOW, List.of(new Cell(389, 1151, 6, 0, 0), new Cell(405, 970, 3, 3, 0),
                new Cell(406, 970, 1, 0, 1), new Cell(null, null, 2, 0, 0)));
        assertEquals(1, view.zones().size());
        assertEquals(new Group(6L, 50, 17, false), view.others(), "3 + 1 + 2 people: shown with their shares, no square");
        assertEquals(new Group(12L, 25, 8, false), view.total());
    }

    @Test void nobodyAndAFewAreToldApart() {
        assertEquals(new Group(null, null, null, false), ConnectionZones.assemble(NOW, List.of()).total());
        var few = ConnectionZones.assemble(NOW, List.of(new Cell(389, 1151, 3, 0, 0)));
        assertEquals(List.of(), few.zones());
        assertEquals(new Group(null, null, null, true), few.others());
        assertEquals(new Group(null, null, null, false), few.total(), "nothing shown, nothing that gives the three");
    }
}
