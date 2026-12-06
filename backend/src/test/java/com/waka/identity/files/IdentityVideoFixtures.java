package com.waka.identity.files;

import java.security.SecureRandom;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.Instant;
import java.util.HexFormat;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * For the MySQL tests whose subject is not the identity video: a driver's approval needs an accepted video (founder,
 * 6 December 2026). This writes the row an examiner's acceptance leaves, without any content; the video's own path is
 * covered by {@code IdentityVideoMySqlVerificationTest}. Callers clean {@code identity_video} before {@code identity_account}.
 */
public final class IdentityVideoFixtures {
    private static final SecureRandom RANDOM = new SecureRandom();
    private IdentityVideoFixtures() { }

    /** An accepted current video for {@code account}, unless it already has a current video. */
    public static void accepted(JdbcTemplate jdbc, String gate, UUID account, Instant at) {
        Integer current = jdbc.queryForObject("SELECT COUNT(*) FROM identity_video WHERE gate_hash=? AND account_id=? AND current_marker=1",
                Integer.class, gate, account.toString());
        if (current != null && current > 0) return;
        LocalDateTime time = LocalDateTime.ofInstant(at, ZoneOffset.UTC);
        jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,container,byte_size,duration_ms,width,height,"
                + "consent_version,key_id,request_mac,payload_mac,created_at,decided_at,decided_by,decision_request_mac,decision_payload_mac,"
                + "erase_after,content_erased_at) VALUES (?,?,?,1,'accepted','mp4',4096,8000,1280,720,?,?,?,?,?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), account.toString(), IdentityVideoService.CONSENT_VERSION, "fixture", hex(), hex(),
                time, time, UUID.randomUUID().toString(), hex(), hex(), time, time);
    }

    private static String hex() {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        return HexFormat.of().formatHex(bytes);
    }
}
