package com.waka.identity.files;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;

/**
 * The identity video (founder, 6 December 2026): the person films themself holding their identity card. Only the two
 * containers the app records are accepted: ISO base media (MP4, the QuickTime variant and the fragmented MP4 of a
 * browser) and WebM. Nothing is decoded or played on the server: the structure is read box by box (element by element
 * for WebM), every size must fit inside its parent, and the content type sent must match the bytes.
 *
 * <p>Refused: any other container, more than 10 MiB, a size that does not add up, more than 20 000 boxes or 10 000
 * fragment samples (so that a small file never makes the server count for long), no video
 * track, a track that is neither video nor sound, a WebM attachment or an unknown top-level part, a duration under
 * 2 s or over 31 s (or none at all), a picture smaller than 240 pixels on its short side.
 *
 * <p>Removed in place, at the same length so that every offset of the file stays right: the metadata boxes ({@code udta},
 * {@code meta}: the place where it was filmed, the phone model) become free space, and the WebM tags and chapters become
 * a Void element; their bytes are zeroed.
 */
public final class VideoSanitizer {
    public static final int MAX_BYTES = 10 * 1024 * 1024;
    public static final int MIN_DURATION_MS = 2_000, MAX_DURATION_MS = 31_000;
    static final int MAX_PARTS = 20_000, MIN_SIDE = 240, MAX_SIDE = 8_000;
    /** Samples of all the fragment runs together: 31 s of video at 60 images a second and its sound stay far below. */
    static final int MAX_SAMPLES = 10_000;
    public static final Set<String> TYPES = Set.of("video/mp4", "video/quicktime", "video/webm");

    public record Checked(String container, byte[] bytes, int durationMs, int width, int height) {
        @Override public String toString() { return "Checked[" + container + "," + durationMs + "ms," + width + "x" + height + "]"; }
    }

    private VideoSanitizer() { }

    /** Checks a received video and returns a cleaned copy; the received array is left unchanged. */
    public static Checked check(byte[] received, String declaredType) {
        if (received == null || declaredType == null || !TYPES.contains(declaredType)) throw rejected();
        if (received.length < 32 || received.length > MAX_BYTES) throw rejected();
        byte[] copy = received.clone();
        try {
            Checked checked = "video/webm".equals(declaredType) ? new WebM(copy).check() : new Mp4(copy).check();
            if (checked.durationMs < MIN_DURATION_MS || checked.durationMs > MAX_DURATION_MS
                    || Math.min(checked.width, checked.height) < MIN_SIDE || Math.max(checked.width, checked.height) > MAX_SIDE) {
                throw rejected();
            }
            return checked;
        } catch (RuntimeException refused) {
            Arrays.fill(copy, (byte) 0);
            throw refused instanceof FileException file ? file : rejected();
        }
    }

    static FileException rejected() { return new FileException(FileException.Code.INVALID_FILE); }

    // ---- ISO base media (MP4, QuickTime, fragmented MP4) ----

    private static final class Mp4 {
        private static final Set<String> BRANDS = Set.of("isom", "iso2", "iso3", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1",
                "M4V ", "qt  ", "3gp4", "3gp5", "3gp6", "3g2a", "dash", "mp4v");
        private static final Set<String> MOOV = Set.of("mvhd", "trak", "mvex", "iods", "udta", "meta", "free", "skip");
        private static final Set<String> TRAK = Set.of("tkhd", "mdia", "edts", "tref", "udta", "meta", "free", "skip");
        private static final Set<String> MDIA = Set.of("mdhd", "hdlr", "minf", "elng", "udta", "meta", "free", "skip");
        private static final Set<String> MVEX = Set.of("mehd", "trex", "free", "skip");
        private static final Set<String> MOOF = Set.of("mfhd", "traf", "free", "skip");
        private static final Set<String> TRAF = Set.of("tfhd", "tfdt", "trun", "sbgp", "sgpd", "subs", "saiz", "saio", "free", "skip");
        private record Box(int start, int body, int end, String type) { }

        private final byte[] b;
        private int parts;
        private long movieScale, movieDuration, fragmentDuration;
        private final Map<Long, Long> trackScales = new HashMap<>();
        private long fragmentEndMs, samples;
        private boolean video;
        private int width, height;
        // Track being read.
        private long trackId;
        private String handler;
        private int trackWidth, trackHeight;
        private long trackScale;
        // Fragment being read.
        private long fragmentTrack, defaultSampleDuration, baseDecodeTime;

        Mp4(byte[] bytes) { this.b = bytes; }

        Checked check() {
            int pos = 0;
            boolean first = true, moov = false, mdat = false;
            while (pos < b.length) {
                Box box = box(pos, b.length, true);
                if (first != "ftyp".equals(box.type)) throw rejected();
                first = false;
                switch (box.type) {
                    case "ftyp" -> brands(box);
                    case "moov" -> { if (moov) throw rejected(); moov = true; moov(box); }
                    case "mdat" -> mdat = true;
                    case "moof" -> moof(box);
                    case "udta", "meta" -> erase(box);
                    case "free", "skip", "wide", "mfra", "sidx", "styp" -> { }
                    default -> throw rejected();
                }
                pos = box.end;
            }
            if (!moov || !mdat || !video) throw rejected();
            long ms = movieDuration > 0 && movieScale > 0 ? millis(movieDuration, movieScale)
                    : fragmentDuration > 0 && movieScale > 0 ? millis(fragmentDuration, movieScale) : fragmentEndMs;
            return new Checked("mp4", b, (int) Math.min(ms, Integer.MAX_VALUE), width, height);
        }

        private void brands(Box box) {
            if (box.end - box.body < 8) throw rejected();
            boolean known = BRANDS.contains(text(box.body));
            for (int at = box.body + 8; at + 4 <= box.end; at += 4) known |= BRANDS.contains(text(at));
            if (!known) throw rejected();
        }

        private void moov(Box moov) {
            for (int pos = moov.body; pos < moov.end;) {
                Box box = box(pos, moov.end, false);
                if (!MOOV.contains(box.type)) throw rejected();
                switch (box.type) {
                    case "mvhd" -> mvhd(box);
                    case "trak" -> trak(box);
                    case "mvex" -> mvex(box);
                    case "udta", "meta" -> erase(box);
                    default -> { }
                }
                pos = box.end;
            }
        }

        private void mvhd(Box box) {
            int v = version(box);
            int need = v == 1 ? 32 : 20;
            if (box.end - box.body < need) throw rejected();
            movieScale = v == 1 ? u32(box.body + 20) : u32(box.body + 12);
            movieDuration = v == 1 ? u64(box.body + 24) : u32(box.body + 16);
            if (movieScale == 0 || movieDuration < 0) throw rejected();
        }

        private void mvex(Box mvex) {
            for (int pos = mvex.body; pos < mvex.end;) {
                Box box = box(pos, mvex.end, false);
                if (!MVEX.contains(box.type)) throw rejected();
                if ("mehd".equals(box.type)) {
                    int v = version(box);
                    if (box.end - box.body < (v == 1 ? 12 : 8)) throw rejected();
                    fragmentDuration = v == 1 ? u64(box.body + 4) : u32(box.body + 4);
                }
                pos = box.end;
            }
        }

        private void trak(Box trak) {
            trackId = -1; handler = null; trackWidth = 0; trackHeight = 0; trackScale = 0;
            for (int pos = trak.body; pos < trak.end;) {
                Box box = box(pos, trak.end, false);
                if (!TRAK.contains(box.type)) throw rejected();
                switch (box.type) {
                    case "tkhd" -> tkhd(box);
                    case "mdia" -> mdia(box);
                    case "udta", "meta" -> erase(box);
                    default -> { }
                }
                pos = box.end;
            }
            if (handler == null || trackId < 0 || trackScale == 0) throw rejected();
            if (!"vide".equals(handler) && !"soun".equals(handler)) throw rejected();
            trackScales.put(trackId, trackScale);
            if ("vide".equals(handler) && !video) {
                video = true; width = trackWidth; height = trackHeight;
            }
        }

        private void tkhd(Box box) {
            int v = version(box);
            int need = v == 1 ? 96 : 84;
            if (box.end - box.body < need) throw rejected();
            trackId = v == 1 ? u32(box.body + 20) : u32(box.body + 12);
            // 16.16 fixed point; the fraction is dropped.
            trackWidth = (int) (u32(box.body + need - 8) >>> 16);
            trackHeight = (int) (u32(box.body + need - 4) >>> 16);
        }

        private void mdia(Box mdia) {
            for (int pos = mdia.body; pos < mdia.end;) {
                Box box = box(pos, mdia.end, false);
                if (!MDIA.contains(box.type)) throw rejected();
                switch (box.type) {
                    case "mdhd" -> {
                        int v = version(box);
                        if (box.end - box.body < (v == 1 ? 32 : 20)) throw rejected();
                        trackScale = v == 1 ? u32(box.body + 20) : u32(box.body + 12);
                    }
                    case "hdlr" -> {
                        if (box.end - box.body < 12 || handler != null) throw rejected();
                        handler = text(box.body + 8);
                    }
                    case "udta", "meta" -> erase(box);
                    default -> { }
                }
                pos = box.end;
            }
        }

        private void moof(Box moof) {
            for (int pos = moof.body; pos < moof.end;) {
                Box box = box(pos, moof.end, false);
                if (!MOOF.contains(box.type)) throw rejected();
                if ("traf".equals(box.type)) traf(box);
                pos = box.end;
            }
        }

        private void traf(Box traf) {
            fragmentTrack = -1; defaultSampleDuration = 0; baseDecodeTime = 0;
            long total = 0;
            for (int pos = traf.body; pos < traf.end;) {
                Box box = box(pos, traf.end, false);
                if (!TRAF.contains(box.type)) throw rejected();
                switch (box.type) {
                    case "tfhd" -> tfhd(box);
                    case "tfdt" -> {
                        int v = version(box);
                        if (box.end - box.body < (v == 1 ? 12 : 8)) throw rejected();
                        baseDecodeTime = v == 1 ? u64(box.body + 4) : u32(box.body + 4);
                        if (baseDecodeTime < 0) throw rejected();
                    }
                    case "trun" -> total += trun(box);
                    default -> { }
                }
                pos = box.end;
            }
            Long scale = trackScales.get(fragmentTrack);
            if (scale == null || scale == 0) throw rejected();
            long end = baseDecodeTime + total;
            if (end < 0) throw rejected();
            fragmentEndMs = Math.max(fragmentEndMs, millis(end, scale));
        }

        private void tfhd(Box box) {
            if (box.end - box.body < 8) throw rejected();
            int flags = (int) (u32(box.body) & 0xFFFFFF);
            fragmentTrack = u32(box.body + 4);
            int at = box.body + 8;
            if ((flags & 0x1) != 0) at += 8;
            if ((flags & 0x2) != 0) at += 4;
            if ((flags & 0x8) != 0) {
                if (at + 4 > box.end) throw rejected();
                defaultSampleDuration = u32(at);
            }
        }

        /** The sum of the sample durations of one run, in the track's own timescale. */
        private long trun(Box box) {
            if (box.end - box.body < 8) throw rejected();
            int flags = (int) (u32(box.body) & 0xFFFFFF);
            long count = u32(box.body + 4);
            int at = box.body + 8;
            if ((flags & 0x1) != 0) at += 4;
            if ((flags & 0x4) != 0) at += 4;
            int per = Integer.bitCount(flags & 0xF00) * 4;
            // Counted before the loop: a run with no per-sample field takes no room, so its size alone bounds nothing.
            samples += count;
            if (samples > MAX_SAMPLES || at > box.end || (long) per * count > box.end - at) throw rejected();
            long sum = 0;
            for (long i = 0; i < count; i++) {
                sum += (flags & 0x100) != 0 ? u32(at) : defaultSampleDuration;
                at += per;
            }
            return sum;
        }

        /** A duration in milliseconds that cannot overflow: the whole seconds first, then the rest. */
        private static long millis(long units, long scale) {
            long seconds = units / scale;
            if (seconds > Integer.MAX_VALUE / 1000) return Integer.MAX_VALUE;
            return seconds * 1000 + units % scale * 1000 / scale;
        }

        /** Metadata box turned into free space of the same size, its content zeroed. */
        private void erase(Box box) {
            byte[] free = "free".getBytes(StandardCharsets.US_ASCII);
            System.arraycopy(free, 0, b, box.start + 4, 4);
            Arrays.fill(b, box.body, box.end, (byte) 0);
        }

        private Box box(int pos, int limit, boolean top) {
            if (++parts > MAX_PARTS || limit - pos < 8) throw rejected();
            long size = u32(pos);
            String type = text(pos + 4);
            for (int i = pos + 4; i < pos + 8; i++) if (b[i] < 0x20 || b[i] > 0x7E) throw rejected();
            int body = pos + 8;
            long end;
            if (size == 1) {
                if (limit - pos < 16) throw rejected();
                long large = u64(pos + 8);
                if (large < 16) throw rejected();
                body = pos + 16;
                end = pos + large;
            } else if (size == 0) {
                // To the end of the file: only the media data at the top level.
                if (!top || !"mdat".equals(type)) throw rejected();
                end = limit;
            } else {
                if (size < 8) throw rejected();
                end = pos + size;
            }
            if (end > limit || end < body) throw rejected();
            return new Box(pos, body, (int) end, type);
        }

        private int version(Box box) {
            if (box.end - box.body < 4) throw rejected();
            int v = b[box.body] & 0xFF;
            if (v > 1) throw rejected();
            return v;
        }
        private String text(int at) { return new String(b, at, 4, StandardCharsets.ISO_8859_1); }
        private long u32(int at) {
            if (at < 0 || at + 4 > b.length) throw rejected();
            return ((long) (b[at] & 0xFF) << 24) | ((b[at + 1] & 0xFF) << 16) | ((b[at + 2] & 0xFF) << 8) | (b[at + 3] & 0xFF);
        }
        private long u64(int at) {
            long high = u32(at), low = u32(at + 4);
            if (high > 0x7FFFFFFFL) throw rejected();
            return (high << 32) | low;
        }
    }

    // ---- WebM (Matroska subset) ----

    private static final class WebM {
        private static final long EBML = 0x1A45DFA3L, DOC_TYPE = 0x4282L, DOC_READ = 0x4285L, MAX_ID = 0x42F2L, MAX_SIZE = 0x42F3L;
        private static final long SEGMENT = 0x18538067L, SEEK_HEAD = 0x114D9B74L, INFO = 0x1549A966L, TRACKS = 0x1654AE6BL,
                CLUSTER = 0x1F43B675L, CUES = 0x1C53BB6BL, TAGS = 0x1254C367L, CHAPTERS = 0x1043A770L, VOID = 0xECL, CRC = 0xBFL;
        private static final Set<Long> LEVEL1 = Set.of(SEEK_HEAD, INFO, TRACKS, CLUSTER, CUES, TAGS, CHAPTERS, 0x1941A469L);
        private static final long TIMECODE_SCALE = 0x2AD7B1L, DURATION = 0x4489L, TRACK_ENTRY = 0xAEL, TRACK_TYPE = 0x83L,
                VIDEO = 0xE0L, PIXEL_WIDTH = 0xB0L, PIXEL_HEIGHT = 0xBAL, CODEC = 0x86L, TIMECODE = 0xE7L, SIMPLE_BLOCK = 0xA3L,
                BLOCK_GROUP = 0xA0L, BLOCK = 0xA1L;
        private static final Set<Long> CLUSTER_CHILDREN = Set.of(TIMECODE, SIMPLE_BLOCK, BLOCK_GROUP, 0xA7L, 0xABL, VOID, CRC, 0x5854L);
        private static final Set<String> CODECS = Set.of("V_VP8", "V_VP9", "V_AV1", "V_MPEG4/ISO/AVC", "A_OPUS", "A_VORBIS");
        private record Element(int start, long id, int idLength, int sizeLength, int body, int end, boolean unknownSize) { }

        private final byte[] b;
        private int parts;
        private long scale = 1_000_000L;
        private double duration = -1;
        private long maxTime;
        private boolean video;
        private int width, height;

        WebM(byte[] bytes) { this.b = bytes; }

        Checked check() {
            Element header = element(0, b.length);
            if (header.id != EBML || header.unknownSize) throw rejected();
            header(header);
            Element segment = element(header.end, b.length);
            if (segment.id != SEGMENT) throw rejected();
            int end = segment.unknownSize ? b.length : segment.end;
            if (end != b.length) throw rejected();
            boolean tracks = false;
            for (int pos = segment.body; pos < end;) {
                Element child = element(pos, end);
                if (child.id == CLUSTER) { pos = cluster(child, end); continue; }
                if (child.unknownSize) throw rejected();
                if (child.id == INFO) info(child);
                else if (child.id == TRACKS) { tracks = true; tracks(child); }
                else if (child.id == TAGS || child.id == CHAPTERS) toVoid(child);
                else if (child.id != SEEK_HEAD && child.id != CUES && child.id != VOID && child.id != CRC) throw rejected();
                pos = child.end;
            }
            if (!tracks || !video) throw rejected();
            double ms = duration > 0 ? duration * scale / 1_000_000d : (double) maxTime * scale / 1_000_000d;
            return new Checked("webm", b, (int) Math.min(ms, Integer.MAX_VALUE), width, height);
        }

        private void header(Element header) {
            String docType = null;
            for (int pos = header.body; pos < header.end;) {
                Element e = element(pos, header.end);
                if (e.unknownSize) throw rejected();
                if (e.id == DOC_TYPE) docType = new String(b, e.body, e.end - e.body, StandardCharsets.US_ASCII).replace("\0", "");
                else if (e.id == DOC_READ && uint(e) > 4) throw rejected();
                else if (e.id == MAX_ID && uint(e) > 4) throw rejected();
                else if (e.id == MAX_SIZE && uint(e) > 8) throw rejected();
                pos = e.end;
            }
            if (!"webm".equals(docType)) throw rejected();
        }

        private void info(Element info) {
            for (int pos = info.body; pos < info.end;) {
                Element e = element(pos, info.end);
                if (e.unknownSize) throw rejected();
                if (e.id == TIMECODE_SCALE) {
                    scale = uint(e);
                    if (scale < 1_000 || scale > 1_000_000_000L) throw rejected();
                } else if (e.id == DURATION) {
                    int length = e.end - e.body;
                    if (length == 4) duration = Float.intBitsToFloat((int) raw(e.body, 4));
                    else if (length == 8) duration = Double.longBitsToDouble(raw(e.body, 8));
                    else throw rejected();
                    if (Double.isNaN(duration) || duration < 0) throw rejected();
                }
                pos = e.end;
            }
        }

        private void tracks(Element tracks) {
            for (int pos = tracks.body; pos < tracks.end;) {
                Element entry = element(pos, tracks.end);
                if (entry.unknownSize) throw rejected();
                if (entry.id == TRACK_ENTRY) entry(entry);
                else if (entry.id != VOID && entry.id != CRC) throw rejected();
                pos = entry.end;
            }
        }

        private void entry(Element entry) {
            long type = -1;
            String codec = null;
            int w = 0, h = 0;
            for (int pos = entry.body; pos < entry.end;) {
                Element e = element(pos, entry.end);
                if (e.unknownSize) throw rejected();
                if (e.id == TRACK_TYPE) type = uint(e);
                else if (e.id == CODEC) codec = new String(b, e.body, e.end - e.body, StandardCharsets.US_ASCII).replace("\0", "");
                else if (e.id == VIDEO) {
                    for (int at = e.body; at < e.end;) {
                        Element v = element(at, e.end);
                        if (v.unknownSize) throw rejected();
                        if (v.id == PIXEL_WIDTH) w = (int) Math.min(uint(v), Integer.MAX_VALUE);
                        else if (v.id == PIXEL_HEIGHT) h = (int) Math.min(uint(v), Integer.MAX_VALUE);
                        at = v.end;
                    }
                }
                pos = e.end;
            }
            if ((type != 1 && type != 2) || codec == null || !CODECS.contains(codec)) throw rejected();
            if (type == 1 && !video) { video = true; width = w; height = h; }
        }

        /** Reads one cluster, of known or unknown size, and returns where the next level-1 element starts. */
        private int cluster(Element cluster, int segmentEnd) {
            int end = cluster.unknownSize ? segmentEnd : cluster.end;
            long time = 0;
            int pos = cluster.body;
            while (pos < end) {
                Element e = element(pos, end);
                if (cluster.unknownSize && (LEVEL1.contains(e.id) || e.id == EBML)) return pos;
                if (e.unknownSize || !CLUSTER_CHILDREN.contains(e.id)) throw rejected();
                if (e.id == TIMECODE) time = uint(e);
                else if (e.id == SIMPLE_BLOCK) block(e, time);
                else if (e.id == BLOCK_GROUP) {
                    for (int at = e.body; at < e.end;) {
                        Element g = element(at, e.end);
                        if (g.unknownSize) throw rejected();
                        if (g.id == BLOCK) block(g, time);
                        at = g.end;
                    }
                }
                pos = e.end;
            }
            return end;
        }

        private void block(Element block, long clusterTime) {
            int at = block.body;
            if (at >= block.end) throw rejected();
            int length = vintLength(b[at]);
            if (at + length + 2 > block.end) throw rejected();
            int relative = (short) (((b[at + length] & 0xFF) << 8) | (b[at + length + 1] & 0xFF));
            long time = clusterTime + relative;
            if (time > maxTime) maxTime = time;
        }

        /** Tags or chapters (free text) become a Void element of the same total length, zeroed. */
        private void toVoid(Element e) {
            // One Void over the whole element: its 1-byte identifier, a size of up to 8 bytes, then zeros to the same end.
            long total = e.end - e.start;
            int sizeLength = (int) Math.min(8, total - 1);
            long payload = total - 1 - sizeLength;
            if (sizeLength < 1 || payload >= (1L << (7 * sizeLength)) - 1) throw rejected();
            b[e.start] = (byte) 0xEC;
            long value = payload | (1L << (7 * sizeLength));
            for (int i = 0; i < sizeLength; i++) b[e.start + 1 + i] = (byte) (value >>> (8 * (sizeLength - 1 - i)));
            Arrays.fill(b, e.body, e.end, (byte) 0);
        }

        private Element element(int pos, int limit) {
            if (++parts > MAX_PARTS || pos >= limit) throw rejected();
            int idLength = vintLength(b[pos]);
            if (idLength > 4 || pos + idLength > limit) throw rejected();
            long id = raw(pos, idLength);
            int sizeAt = pos + idLength;
            if (sizeAt >= limit) throw rejected();
            int sizeLength = vintLength(b[sizeAt]);
            if (sizeAt + sizeLength > limit) throw rejected();
            long size = raw(sizeAt, sizeLength) & ((1L << (7 * sizeLength)) - 1);
            boolean unknown = size == (1L << (7 * sizeLength)) - 1;
            int body = sizeAt + sizeLength;
            long end = unknown ? limit : body + size;
            if (end > limit) throw rejected();
            return new Element(pos, id, idLength, sizeLength, body, (int) end, unknown);
        }

        private static int vintLength(byte first) {
            int value = first & 0xFF;
            if (value == 0) throw rejected();
            return Integer.numberOfLeadingZeros(value) - 23;
        }
        private long uint(Element e) {
            int length = e.end - e.body;
            if (length > 8) throw rejected();
            long value = raw(e.body, length);
            if (value < 0) throw rejected();
            return value;
        }
        private long raw(int at, int length) {
            if (at + length > b.length) throw rejected();
            long value = 0;
            for (int i = 0; i < length; i++) value = (value << 8) | (b[at + i] & 0xFF);
            return value;
        }
    }
}
