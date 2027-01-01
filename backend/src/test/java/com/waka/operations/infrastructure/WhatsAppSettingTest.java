package com.waka.operations.infrastructure;

import com.waka.mobility.ride.SilentArrivals;
import com.waka.notifications.WhatsAppSender;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Founder, 1 January 2027 (« À la main, puis automatique »): Ouimoon writes by itself only once its WhatsApp account is set, as each message is paid. */
class WhatsAppSettingTest {
    private static final String TOKEN = "EAAG" + "x".repeat(40);

    @Test void withoutItsTwoSettingsOuimoonWritesToNobody() {
        for (String[] missing : new String[][] {{null, null}, {TOKEN, null}, {TOKEN, " "}, {null, "123456789"}, {"", "123456789"}}) {
            assertSame(WhatsAppSender.NONE, LocalAppAssembly.whatsApp(missing[0], missing[1], null));
        }
        assertNotSame(WhatsAppSender.NONE, LocalAppAssembly.whatsApp(" " + TOKEN + " ", "123456789", " "));
        assertEquals("INVALID_WHATSAPP_CONFIGURATION", assertThrows(IllegalArgumentException.class,
                () -> LocalAppAssembly.whatsApp(TOKEN, "pas-un-numero", null)).getMessage(), "said at the start, never with the key");
    }

    @Test void theDaysLimitStaysAnExactNumber() {
        assertEquals(SilentArrivals.WRITTEN_PER_DAY, LocalAppAssembly.perDay(null));
        assertEquals(SilentArrivals.WRITTEN_PER_DAY, LocalAppAssembly.perDay(" "));
        assertEquals(250, LocalAppAssembly.perDay(" 250 "));
        assertEquals(0, LocalAppAssembly.perDay("0"));
        for (String wrong : new String[] {"-1", "1e3", "beaucoup", "999999"}) assertThrows(IllegalStateException.class, () -> LocalAppAssembly.perDay(wrong));
    }
}
