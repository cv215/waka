package com.waka.notifications;

import com.waka.identity.profile.ProfileCrypto;
import java.security.KeyPair;
import java.security.SecureRandom;
import java.security.interfaces.ECPrivateKey;
import java.security.interfaces.ECPublicKey;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The server's own Web Push key pair (VAPID), made the first time it is needed and kept encrypted in the database with
 * the same key as the phones' tokens: nobody has to create it in a console, and the private half never leaves the server.
 * Two servers starting together keep the first one written. Should the key become unreadable (its encryption key
 * replaced, a damaged row), a new pair replaces it: the browsers subscribe again with it at their next visit.
 */
public final class WebPushKeys {
    private WebPushKeys() { }

    public static KeyPair loadOrCreate(JdbcTemplate jdbc, String gate, ProfileCrypto vault, SecureRandom random, Instant now) {
        Objects.requireNonNull(jdbc); Objects.requireNonNull(gate); Objects.requireNonNull(vault); Objects.requireNonNull(random);
        Row existing = row(jdbc, gate);
        KeyPair readable = existing == null ? null : open(existing, gate, vault);
        if (readable != null) return readable;
        try {
            KeyPair fresh = WebPushSender.generate(random);
            byte[] scalar = WebPushSender.scalar((ECPrivateKey) fresh.getPrivate());
            String publicKey = Base64.getUrlEncoder().withoutPadding().encodeToString(WebPushSender.raw((ECPublicKey) fresh.getPublic()));
            byte[] cipher;
            try { cipher = vault.encrypt(scalar, aad(gate, publicKey)); }
            finally { Arrays.fill(scalar, (byte) 0); }
            Timestamp at = Timestamp.from(now.truncatedTo(ChronoUnit.MICROS));
            if (existing == null) {
                // The first one: a pair written meanwhile by another server is kept.
                jdbc.update("INSERT IGNORE INTO web_push_key (gate_hash,public_key,private_cipher,key_id,created_at) VALUES (?,?,?,?,?)",
                        gate, publicKey, cipher, vault.keyId(), at);
            } else {
                // Security review of 13 December 2026: an unreadable pair (its encryption key replaced, a damaged row) is
                // replaced, unless another server replaced it first; the server never stops starting because of it.
                jdbc.update("UPDATE web_push_key SET public_key=?,private_cipher=?,key_id=?,created_at=? WHERE gate_hash=? AND public_key=? "
                        + "AND private_cipher=? AND key_id=?", publicKey, cipher, vault.keyId(), at, gate, existing.publicKey(), existing.cipher(),
                        existing.keyId());
            }
        } catch (Exception broken) {
            throw new IllegalStateException("WEB_PUSH_KEY");
        }
        Row stored = row(jdbc, gate);
        KeyPair pair = stored == null ? null : open(stored, gate, vault);
        if (pair == null) throw new IllegalStateException("WEB_PUSH_KEY");
        return pair;
    }

    private record Row(String publicKey, byte[] cipher, String keyId) { }

    private static Row row(JdbcTemplate jdbc, String gate) {
        List<Row> rows = jdbc.query("SELECT public_key,private_cipher,key_id FROM web_push_key WHERE gate_hash=?",
                (rs, n) -> new Row(rs.getString(1), rs.getBytes(2), rs.getString(3)), gate);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** The pair, or null when it cannot be read with this server's key. */
    private static KeyPair open(Row row, String gate, ProfileCrypto vault) {
        if (!vault.keyId().equals(row.keyId())) return null;
        byte[] scalar = null;
        try {
            scalar = vault.decrypt(row.cipher(), aad(gate, row.publicKey()));
            ECPublicKey publicKey = WebPushSender.publicKey(Base64.getUrlDecoder().decode(row.publicKey()));
            // The halves belong together: the private half was encrypted bound to this very public half (its AAD).
            ECPrivateKey privateKey = WebPushSender.privateKey(scalar);
            return new KeyPair(publicKey, privateKey);
        } catch (Exception unreadable) {
            return null;
        } finally {
            if (scalar != null) Arrays.fill(scalar, (byte) 0);
        }
    }

    private static byte[] aad(String gate, String publicKey) { return ProfileCrypto.aad("waka-web-push-vapid-v1", gate, publicKey); }
}
