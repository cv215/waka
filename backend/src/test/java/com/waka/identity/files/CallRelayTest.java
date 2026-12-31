package com.waka.identity.files;

import java.time.Instant;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** K112: what a phone may say to the other through this server, and the access it receives to the relay. */
class CallRelayTest {
    static final String RELAY = "203.0.113.7", SECRET = "s".repeat(40);
    static CallRelay relay() { return new CallRelay(List.of("turn:relais.exemple.cm:3478?transport=udp"), RELAY, SECRET); }
    /** As a browser writes it, one voice reached through the relay. */
    static String voice(String more) {
        return "v=0\r\no=- 46117317 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0\r\nm=audio 50012 UDP/TLS/RTP/SAVPF 111\r\nc=IN IP4 " + RELAY + "\r\n"
                + "a=rtcp:9 IN IP4 0.0.0.0\r\na=candidate:3098175849 1 udp 41885439 " + RELAY + " 50012 typ relay raddr 198.51.100.23 rport 61234 generation 0 network-id 1 network-cost 10\r\n"
                + "a=ice-ufrag:Zx3f\r\na=ice-pwd:kZr2mP0qXw7vB1sD9fG3hJ5l\r\na=fingerprint:sha-256 " + "AB:".repeat(31) + "AB\r\na=setup:actpass\r\na=mid:0\r\na=sendrecv\r\na=rtpmap:111 opus/48000/2\r\n" + more;
    }

    @Test void neitherPhoneLearnsTheAddressOfTheOther() {
        String clean = relay().clean(voice(""));
        assertNotNull(clean);
        assertFalse(clean.contains("198.51.100.23"), "the phone's own address");
        assertTrue(clean.contains(" typ relay raddr 0.0.0.0 rport 0 generation 0"));
        assertTrue(clean.contains("c=IN IP4 0.0.0.0\r\n"));
        assertEquals(clean, relay().clean(clean), "cleaned twice, the same");
        String own = voice("").replace("o=- 46117317 2 IN IP4 127.0.0.1", "o=mozilla 46117317 0 IN IP4 198.51.100.23");
        assertFalse(relay().clean(own).contains("198.51.100.23"));
    }

    @Test void onlyOneVoiceThroughOurRelayIsAccepted() {
        CallRelay relay = relay();
        assertNull(relay.clean(voice("a=candidate:1 1 udp 2122260223 192.168.1.20 61234 typ host\r\n")), "straight to a phone");
        assertNull(relay.clean(voice("a=candidate:2 1 udp 1686052607 198.51.100.23 61234 typ srflx raddr 0.0.0.0 rport 0\r\n")));
        assertNull(relay.clean(voice("a=candidate:3 1 udp 41885439 192.0.2.9 50012 typ relay raddr 0.0.0.0 rport 0\r\n")), "another relay");
        assertNull(relay.clean(voice("m=video 9 UDP/TLS/RTP/SAVPF 96\r\n")));
        assertNull(relay.clean(voice("m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n")));
        assertNull(relay.clean(voice("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n")), "two voices");
        assertNull(relay.clean(voice("<script>alert(1)</script>\r\n")));
        assertNull(relay.clean(voice("a=é\r\n")));
        assertNull(relay.clean(voice("a=x\u0000\r\n")));
        assertNull(relay.clean(voice("a=ssrc:1 cname:x\r\n".repeat(200))), "too many lines");
        assertNull(relay.clean(voice("a=" + "x".repeat(12_000) + "\r\n")));
        assertNull(relay.clean(null));
        assertNull(relay.clean(""));
        assertNull(relay.clean("v=0\r\n"));
        for (String needed : List.of("a=fingerprint:", "a=ice-ufrag:", "a=ice-pwd:", "a=candidate:")) {
            assertNull(relay.clean(voice("").replaceAll("(?m)^" + needed + ".*\r\n", "")), "without " + needed);
        }
    }

    /** The relay finds the same password with the shared secret, and refuses it once the time in the name is over. */
    @Test void theAccessIsForOneCallAndEndsByItself() throws Exception {
        Instant now = Instant.parse("2026-12-31T10:00:00Z");
        var access = relay().access(UUID.fromString("0a1b2c3d-0000-4000-8000-000000000000"), "client", now);
        assertEquals(now.plusSeconds(480).getEpochSecond() + ":0a1b2c3dc", access.username());
        Mac mac = Mac.getInstance("HmacSHA1");
        mac.init(new SecretKeySpec(SECRET.getBytes(), "HmacSHA1"));
        assertEquals(Base64.getEncoder().encodeToString(mac.doFinal(access.username().getBytes())), access.credential());
        assertFalse((access + "" + relay()).contains(access.credential()) || relay().toString().contains(SECRET));
    }

    @Test void aServerWithoutARelayHasNoCallsAndAHalfConfiguredOneDoesNotStart() {
        assertNull(CallRelay.configured(null, "", null));
        assertNotNull(CallRelay.configured("turn:relais.exemple.cm:3478?transport=udp, turn:relais.exemple.cm:3478?transport=tcp", RELAY, SECRET));
        for (String[] wrong : new String[][] {{"turn:relais.exemple.cm:3478?transport=udp", RELAY, null}, {null, RELAY, SECRET}, {"turn:relais.exemple.cm:3478?transport=udp", null, SECRET},
                {"http://relais.exemple.cm", RELAY, SECRET}, {"turn:relais.exemple.cm:3478?transport=udp", RELAY, "court"}}) {
            assertThrows(IllegalArgumentException.class, () -> CallRelay.configured(wrong[0], wrong[1], wrong[2]));
        }
    }
}
