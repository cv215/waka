package com.waka.identity.api;

import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Second review (6 December 2026): the local proxy was recognised only as "127.0.0.1" or "::1". A dual-stack socket gives
 * "::ffff:127.0.0.1" and Java writes "0:0:0:0:0:0:0:1": every visitor then shared the proxy's own bucket.
 */
class AddressLimiterTest {
    @Test void theLocalProxyIsRecognisedInEveryWrittenForm() {
        for (String proxy : new String[] { "127.0.0.1", "::1", "0:0:0:0:0:0:0:1", "::ffff:127.0.0.1", "0:0:0:0:0:ffff:7f00:1",
                "::FFFF:127.0.0.1", "0000:0000:0000:0000:0000:0000:0000:0001" }) {
            assertTrue(AddressLimiter.loopback(proxy), proxy);
        }
        for (String other : new String[] { "127.0.0.2", "::2", "::ffff:127.0.0.2", "10.0.0.1", "203.0.113.7", "2001:db8::1",
                "localhost", "", " 127.0.0.1", "127.0.0.1%eth0", "::1%1" }) {
            assertFalse(AddressLimiter.loopback(other), other);
        }
        assertFalse(AddressLimiter.loopback(null));
    }

    @Test void behindTheProxyTheVisitorsAddressIsCountedWhateverFormTheProxyHas() {
        for (String proxy : new String[] { "127.0.0.1", "::1", "0:0:0:0:0:0:0:1", "::ffff:127.0.0.1" }) {
            assertEquals("v4:cb007107", AddressLimiter.address(from(proxy, "203.0.113.7")), proxy);
            assertEquals("v6:20010db8000a0001", AddressLimiter.address(from(proxy, "2001:db8:a:1:ffff::9")), "per /64 behind " + proxy);
        }
        // A caller that does not come from the proxy cannot choose its address with the header.
        assertEquals("v4:c6336404", AddressLimiter.address(from("198.51.100.4", "203.0.113.7")));
        assertEquals("v4:c6336404", AddressLimiter.address(from("::ffff:198.51.100.4", "203.0.113.7")));
        // Caddy appends the address it saw: the last hop of the first header line.
        assertEquals("v4:cb007107", AddressLimiter.address(from("::ffff:127.0.0.1", "198.51.100.4, 203.0.113.7")));
    }

    private static MockHttpServletRequest from(String remote, String forwarded) {
        var request = new MockHttpServletRequest();
        request.setRemoteAddr(remote);
        request.addHeader("X-Forwarded-For", forwarded);
        return request;
    }
}
