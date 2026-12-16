package com.waka.finance;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.time.LocalDateTime;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres »): the seal of a ledger
 * line, HMAC-SHA256 of its whole content with a key derived from the server's master key. The key is never in the
 * database: someone who only holds the access to the database can copy a line, change it or add one, never seal it.
 * Every field is written with its length, so two different lines never give the same bytes.
 */
final class LedgerSeal {
    static final int BYTES = 32;
    private final SecretKeySpec key;
    private final String gate;

    LedgerSeal(byte[] key, String gate) {
        if (key == null || key.length != BYTES || gate == null) throw new IllegalArgumentException("LEDGER_SEAL_KEY");
        this.key = new SecretKeySpec(key.clone(), "HmacSHA256");
        this.gate = gate;
    }

    /** {@code at} in whole microseconds, as the database keeps it. */
    byte[] line(String journal, int lineNo, String debit, String credit, long amountXaf, LocalDateTime at) {
        return mac(bytes("ledger-line-v1", gate, journal, lineNo, debit, credit, amountXaf, at));
    }

    /** For a line without a seal of its own: its place in the history counts too. */
    byte[] late(long id, String journal, int lineNo, String debit, String credit, long amountXaf, LocalDateTime at) {
        return mac(bytes("ledger-late-v1", gate, id, journal, lineNo, debit, credit, amountXaf, at));
    }

    byte[] checkpoint(int seq, String kind, long upToId, long lineCount, byte[] digest, long alarmId, int strangers, String createdBy, LocalDateTime at) {
        return mac(bytes("ledger-checkpoint-v1", gate, seq, kind, upToId, lineCount, digest, alarmId, strangers, createdBy == null ? "" : createdBy, at));
    }

    /** A row of another table from which the server writes a line or grants a right ({@link MoneySeals}). */
    byte[] row(String kind, String id, Object... figures) {
        Object[] content = new Object[figures.length + 4];
        content[0] = "row-v1";
        content[1] = gate;
        content[2] = kind;
        content[3] = id;
        System.arraycopy(figures, 0, content, 4, figures.length);
        return mac(bytes(content));
    }

    static boolean same(byte[] expected, byte[] found) { return found != null && MessageDigest.isEqual(expected, found); }

    static byte[] bytes(Object... fields) {
        var buffer = new ByteArrayOutputStream(256);
        try (var out = new DataOutputStream(buffer)) {
            for (Object field : fields) {
                switch (field) {
                    case null -> out.writeByte('z');
                    case String text -> { out.writeByte('s'); out.writeUTF(text); }
                    case Integer number -> { out.writeByte('n'); out.writeLong(number); }
                    case Long number -> { out.writeByte('n'); out.writeLong(number); }
                    case byte[] raw -> { out.writeByte('b'); out.writeInt(raw.length); out.write(raw); }
                    case LocalDateTime at -> { out.writeByte('t'); out.writeLong(at.toEpochSecond(java.time.ZoneOffset.UTC)); out.writeInt(at.getNano()); }
                    default -> throw new IllegalArgumentException("LEDGER_SEAL_FIELD");
                }
            }
        } catch (IOException impossible) { throw new IllegalStateException("LEDGER_SEAL", impossible); }
        return buffer.toByteArray();
    }

    private byte[] mac(byte[] content) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(key);
            return mac.doFinal(content);
        } catch (GeneralSecurityException impossible) { throw new IllegalStateException("LEDGER_SEAL"); }
    }

    @Override public String toString() { return "LedgerSeal[REDACTED]"; }
}
