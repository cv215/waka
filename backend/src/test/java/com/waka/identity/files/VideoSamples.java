package com.waka.identity.files;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

/**
 * Synthetic identity videos for the tests: the containers' structure only (boxes, elements), with filler instead of
 * pictures, so that the server's check can be exercised without a real recording.
 */
public final class VideoSamples {
    private VideoSamples() { }

    /** The place of recording a phone may write in the metadata; the check must zero it. */
    public static final String PLACE = "+03.8480+011.5020/";

    // ---- MP4 ----

    public static byte[] box(String type, byte[]... parts) {
        var body = new ByteArrayOutputStream();
        for (byte[] part : parts) body.writeBytes(part);
        var out = new ByteArrayOutputStream();
        out.writeBytes(u32(8 + body.size()));
        out.writeBytes(type.getBytes(StandardCharsets.ISO_8859_1));
        out.writeBytes(body.toByteArray());
        return out.toByteArray();
    }
    public static byte[] u32(long value) {
        return new byte[] { (byte) (value >>> 24), (byte) (value >>> 16), (byte) (value >>> 8), (byte) value };
    }
    static byte[] u64(long value) {
        var out = new ByteArrayOutputStream();
        out.writeBytes(u32(value >>> 32)); out.writeBytes(u32(value));
        return out.toByteArray();
    }
    static byte[] zeros(int count) { return new byte[count]; }
    static byte[] concat(byte[]... parts) {
        var out = new ByteArrayOutputStream();
        for (byte[] part : parts) out.writeBytes(part);
        return out.toByteArray();
    }

    public static byte[] ftyp(String brand) { return box("ftyp", ascii(brand), u32(0x200), ascii(brand), ascii("mp42")); }
    static byte[] mvhd(long timescale, long duration) {
        return box("mvhd", zeros(4), u32(0), u32(0), u32(timescale), u32(duration), zeros(80));
    }
    static byte[] tkhd(long trackId, int width, int height) {
        return box("tkhd", u32(3), u32(0), u32(0), u32(trackId), zeros(4), u32(0), zeros(8), zeros(8), zeros(36),
                u32((long) width << 16), u32((long) height << 16));
    }
    static byte[] mdia(String handler, long timescale) {
        return box("mdia", box("mdhd", zeros(4), u32(0), u32(0), u32(timescale), u32(0), zeros(4)),
                box("hdlr", zeros(4), u32(0), ascii(handler), zeros(12), new byte[] { 0 }),
                box("minf", box("vmhd", zeros(12))));
    }
    public static byte[] trak(long trackId, String handler, int width, int height) {
        return box("trak", tkhd(trackId, width, height), mdia(handler, 90_000));
    }
    static byte[] udta() { return box("udta", box("loci", ascii(PLACE))); }
    public static byte[] mdat(int bytes) {
        byte[] filler = new byte[bytes];
        for (int i = 0; i < bytes; i++) filler[i] = (byte) (i * 31 + 7);
        return box("mdat", filler);
    }

    /** A plain MP4 of the given duration and size, with the place of recording in its metadata. */
    public static byte[] mp4(int durationMs, int width, int height) {
        return concat(ftyp("isom"), box("moov", mvhd(1000, durationMs), trak(1, "vide", width, height), udta()), mdat(4096));
    }
    public static byte[] mp4() { return mp4(8_000, 1280, 720); }

    /** A fragmented MP4 (a browser's recording): no duration in the header, {@code fragments} of one second each. */
    public static byte[] fragmented(int fragments) {
        var out = new ByteArrayOutputStream();
        out.writeBytes(ftyp("iso5"));
        out.writeBytes(box("moov", mvhd(1000, 0), trak(1, "vide", 640, 480), box("mvex", box("trex", zeros(4), u32(1), zeros(16)))));
        for (int i = 0; i < fragments; i++) {
            // tfhd: default sample duration (flag 0x08) of 3 000 at 90 000 per second, 30 samples: one second.
            byte[] traf = box("traf", box("tfhd", u32(0x08), u32(1), u32(3_000)), box("tfdt", u32(0x01000000), u64(i * 90_000L)),
                    box("trun", u32(0x000001), u32(30), u32(0)));
            out.writeBytes(box("moof", box("mfhd", zeros(4), u32(i + 1)), traf));
            out.writeBytes(mdat(512));
        }
        return out.toByteArray();
    }

    // ---- WebM ----

    static byte[] ebml(long id, byte[]... parts) {
        var body = new ByteArrayOutputStream();
        for (byte[] part : parts) body.writeBytes(part);
        return concat(id(id), size(body.size()), body.toByteArray());
    }
    static byte[] unknown(long id, byte[]... parts) {
        var body = new ByteArrayOutputStream();
        for (byte[] part : parts) body.writeBytes(part);
        return concat(id(id), new byte[] { 0x01, (byte) 0xFF, (byte) 0xFF, (byte) 0xFF, (byte) 0xFF, (byte) 0xFF, (byte) 0xFF, (byte) 0xFF },
                body.toByteArray());
    }
    static byte[] id(long id) {
        int length = id > 0xFFFFFF ? 4 : id > 0xFFFF ? 3 : id > 0xFF ? 2 : 1;
        byte[] out = new byte[length];
        for (int i = 0; i < length; i++) out[i] = (byte) (id >>> (8 * (length - 1 - i)));
        return out;
    }
    /** An 8-byte size, as the browsers write it. */
    static byte[] size(long size) {
        byte[] out = new byte[8];
        long value = size | (1L << 56);
        for (int i = 0; i < 8; i++) out[i] = (byte) (value >>> (8 * (7 - i)));
        return out;
    }
    static byte[] uint(long id, long value) { return ebml(id, u32(value)); }
    static byte[] text(long id, String value) { return ebml(id, ascii(value)); }
    static byte[] block(int relativeMs) {
        byte[] frame = new byte[64];
        for (int i = 0; i < frame.length; i++) frame[i] = (byte) (i * 13 + 1);
        return ebml(0xA3, new byte[] { (byte) 0x81, (byte) (relativeMs >>> 8), (byte) relativeMs, (byte) 0x80 }, frame);
    }
    static byte[] webmHeader() {
        return ebml(0x1A45DFA3L, uint(0x4286, 1), uint(0x42F7, 1), uint(0x42F2, 4), uint(0x42F3, 8), text(0x4282, "webm"),
                uint(0x4287, 4), uint(0x4285, 2));
    }
    static byte[] tracks(long type, String codec, int width, int height) {
        return ebml(0x1654AE6BL, ebml(0xAE, uint(0xD7, 1), uint(0x83, type), text(0x86, codec),
                ebml(0xE0, uint(0xB0, width), uint(0xBA, height))));
    }
    static byte[] tags() {
        return ebml(0x1254C367L, ebml(0x7373, ebml(0x67C8, text(0x45A3, "LOCATION"), text(0x4487, PLACE))));
    }

    /** A browser's WebM: unknown sizes, no duration, two clusters; lasts about {@code seconds} seconds. */
    public static byte[] webm(int seconds) {
        int half = seconds * 500;
        return concat(webmHeader(), unknown(0x18538067L,
                ebml(0x1549A966L, uint(0x2AD7B1, 1_000_000), text(0x4D80, "Chrome"), text(0x5741, "Chrome")),
                tracks(1, "V_VP8", 640, 480),
                tags(),
                unknown(0x1F43B675L, uint(0xE7, 0), block(0), block(half / 2)),
                unknown(0x1F43B675L, uint(0xE7, half), block(0), block(half))));
    }

    /** A WebM carrying an attached file: refused. */
    public static byte[] webmWithAttachment() {
        return concat(webmHeader(), unknown(0x18538067L,
                ebml(0x1549A966L, uint(0x2AD7B1, 1_000_000)),
                tracks(1, "V_VP8", 640, 480),
                ebml(0x1941A469L, ebml(0x61A7, text(0x466E, "lettre.pdf"), ebml(0x465C, ascii("%PDF-1.4")))),
                unknown(0x1F43B675L, uint(0xE7, 0), block(0), block(4000))));
    }

    /** A WebM whose only track is the given type and codec. */
    public static byte[] webmTrack(long type, String codec) {
        return concat(webmHeader(), unknown(0x18538067L, ebml(0x1549A966L, uint(0x2AD7B1, 1_000_000)), tracks(type, codec, 640, 480),
                unknown(0x1F43B675L, uint(0xE7, 0), block(0), block(5000))));
    }

    static byte[] ascii(String value) { return value.getBytes(StandardCharsets.ISO_8859_1); }

    public static boolean contains(byte[] haystack, byte[] needle) {
        outer:
        for (int i = 0; i + needle.length <= haystack.length; i++) {
            for (int j = 0; j < needle.length; j++) if (haystack[i + j] != needle[j]) continue outer;
            return true;
        }
        return false;
    }
}
