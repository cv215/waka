package com.waka.operations.infrastructure;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/** Founder, 19 December 2026 (« Les 4 corrections »): a maps allowance set in the server's settings, never removed by a typing error. */
class MapsLimitSettingTest {
    @Test void nothingSetKeepsTheStandardAllowance() {
        assertEquals(3_000, LocalAppAssembly.mapsLimit(null, 3_000, "WAKA_MAPBOX_DAILY_LIMIT"));
        assertEquals(3_000, LocalAppAssembly.mapsLimit("  ", 3_000, "WAKA_MAPBOX_DAILY_LIMIT"));
    }

    @Test void aValueFromOneHundredToOneHundredThousandIsTaken() {
        assertEquals(100, LocalAppAssembly.mapsLimit("100", 3_000, "WAKA_MAPBOX_DAILY_LIMIT"));
        assertEquals(6_000, LocalAppAssembly.mapsLimit(" 6000 ", 3_000, "WAKA_MAPBOX_DAILY_LIMIT"));
        assertEquals(100_000, LocalAppAssembly.mapsLimit("100000", 3_000, "WAKA_MAPBOX_DAILY_LIMIT"));
    }

    @Test void anythingElseStopsTheStartInsteadOfRemovingTheLimit() {
        for (String wrong : new String[] { "99", "100001", "0", "-5", "6 000", "6000x", "1e5", "99999999999" }) {
            assertThrows(IllegalStateException.class, () -> LocalAppAssembly.mapsLimit(wrong, 3_000, "WAKA_MAPBOX_DAILY_LIMIT"), wrong);
        }
    }
}
