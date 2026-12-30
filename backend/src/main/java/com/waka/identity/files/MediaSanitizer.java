package com.waka.identity.files;

import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageReader;
import javax.imageio.ImageTypeSpecifier;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.ImageInputStream;
import javax.imageio.stream.MemoryCacheImageInputStream;
import javax.imageio.stream.ImageOutputStreamImpl;

/**
 * E6, media library: what a file of the library may be. The type comes from the first bytes only; a declared type or a
 * file name extension can refuse a file, never accept one. Sibling of {@link PhotoSanitizer}, which stays as it is.
 * <ul>
 *   <li>PNG and JPEG: a single frame, the header dimensions checked before any pixel is allocated (8 000 pixels per side,
 *   17.5 million pixels, 70 MB of decoded pixels), then decoded and written again by the server: PNG as PNG (transparency
 *   kept), JPEG as JPEG at quality 0.9, with no metadata (no GPS position, no camera, no text chunk).</li>
 *   <li>PDF: starts with {@code %PDF-}, ends with {@code %%EOF}, kept as it is; it is only ever served as a download. One
 *   naming an action, a script, an embedded file, rich media, a form or encryption ({@link #ACTIVE_PDF_NAMES}) is refused.</li>
 *   <li>Anything else (SVG, HTML, GIF, WebP...), a file whose structure hides other content (bytes after the end of the
 *   image, markup in a text chunk or a comment, an animated PNG), or a file that cannot be decoded: UNSUPPORTED_MEDIA.</li>
 * </ul>
 * One conversion at a time for the whole server, behind its own semaphore: after 10 seconds of waiting, or when the memory
 * runs out during the conversion, SERVICE_UNAVAILABLE. Images are decoded and encoded in memory only (no cache file on disk).
 */
public final class MediaSanitizer {
    /** The three kinds the library keeps, with the type served and the extension of the downloaded file. */
    public enum Kind {
        PNG("image/png", "png"), JPEG("image/jpeg", "jpg"), PDF("application/pdf", "pdf");
        private final String contentType, extension;
        Kind(String contentType, String extension) { this.contentType = contentType; this.extension = extension; }
        public String contentType() { return contentType; }
        public String extension() { return extension; }
        public boolean image() { return this != PDF; }
        public static Kind ofContentType(String contentType) {
            for (Kind kind : values()) if (kind.contentType.equals(contentType)) return kind;
            return null;
        }
    }
    /** {@code width} and {@code height} are null for a PDF. */
    public record Sanitized(Kind kind, byte[] bytes, Integer width, Integer height) {
        @Override public String toString() { return "SanitizedMedia[REDACTED]"; }
    }

    public static final int MAX_BYTES = 10 * 1024 * 1024;
    public static final int MAX_SIDE = 8000;
    /** An A3 page at 300 dpi is 17.4 million pixels. */
    public static final long MAX_PIXELS = 17_500_000L;
    /**
     * The decoded pixels of one conversion stay within 70 MB, the size of 17.5 million pixels of 4 bytes, on a server of
     * 768 MB: an image of 16 bits per channel is held to half as many pixels.
     */
    static final long MAX_DECODED_BYTES = 70_000_000L;
    static final long WAIT_MILLIS = 10_000;
    private static final Semaphore CONVERSIONS = new Semaphore(1, true);
    private static final byte[] PNG_SIGNATURE = { (byte) 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
    private static final byte[] JPEG_SIGNATURE = { (byte) 0xFF, (byte) 0xD8, (byte) 0xFF };
    private static final byte[] PDF_SIGNATURE = { '%', 'P', 'D', 'F', '-' };
    private static final byte[] PDF_END = { '%', '%', 'E', 'O', 'F' };

    /**
     * Markup that makes a file readable as a web page or a script. A tag must be followed by a space, {@code >} or
     * {@code /}; the short ones ({@code everywhere} false) are looked for only where text is expected, so that compressed
     * bytes do not match them by chance.
     */
    private record Tag(byte[] text, boolean delimited, boolean everywhere) { }
    private static final Tag[] TAGS = {
        tag("<script", true, true), tag("<!doctype", false, true), tag("<html", true, true), tag("<head", true, true),
        tag("<body", true, true), tag("<iframe", true, true), tag("<object", true, true), tag("<embed", true, true),
        tag("<meta", true, true), tag("<?php", true, true), tag("<svg", true, false),
    };

    /**
     * PDF names that run something, open another file or another program, carry a file or rich media, send or import form
     * data, or hide the content behind encryption. Matched as whole names, after the {@code #xx} escapes are decoded.
     * {@code /OpenAction} and {@code /ObjStm} are left alone: most exported documents have them.
     */
    static final Set<String> ACTIVE_PDF_NAMES = Set.of("JavaScript", "JS", "Launch", "EmbeddedFile", "EmbeddedFiles",
            "RichMedia", "XFA", "AA", "Encrypt", "SubmitForm", "ImportData", "GoToE", "GoToR");
    /**
     * Only these two are short enough to appear by chance in compressed data (together about once in 128 MiB, so about one
     * PDF of 5 MiB of pictures in 25 would be refused): inside the data of a stream they are not taken as names. Every other
     * name is refused wherever it appears; a JavaScript action also carries {@code /S /JavaScript}.
     */
    private static final Set<String> SHORT_PDF_NAMES = Set.of("JS", "AA");
    private static final int LONGEST_PDF_NAME = 13;
    private static final byte[] STREAM = { 's', 't', 'r', 'e', 'a', 'm' };
    private static final byte[] END_STREAM = { 'e', 'n', 'd', 's', 't', 'r', 'e', 'a', 'm' };

    /** The image conversion; the checks of this package replace it to reach its failures. */
    @FunctionalInterface interface Conversion { Sanitized convert(byte[] input, Kind kind); }

    private MediaSanitizer() { }

    public static Sanitized sanitize(byte[] input, String declaredType, String fileName) {
        return sanitize(input, declaredType, fileName, WAIT_MILLIS);
    }

    static Sanitized sanitize(byte[] input, String declaredType, String fileName, long waitMillis) {
        return sanitize(input, declaredType, fileName, waitMillis, MediaSanitizer::convert);
    }

    static Sanitized sanitize(byte[] input, String declaredType, String fileName, long waitMillis, Conversion conversion) {
        if (input == null || input.length == 0) throw unsupported();
        if (input.length > MAX_BYTES) throw new MediaException(MediaException.Code.MEDIA_TOO_LARGE);
        Kind kind = detect(input);
        if (kind == null || !declaredTypeFits(declaredType, kind) || !extensionFits(fileName, kind)) throw unsupported();
        switch (kind) {
            case PNG -> checkPng(input);
            case JPEG -> checkJpeg(input);
            case PDF -> checkPdf(input);
        }
        if (kind == Kind.PDF) return new Sanitized(kind, input.clone(), null, null);
        boolean acquired;
        try { acquired = CONVERSIONS.tryAcquire(waitMillis, TimeUnit.MILLISECONDS); }
        catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); acquired = false; }
        if (!acquired) throw new MediaException(MediaException.Code.SERVICE_UNAVAILABLE);
        try {
            return conversion.convert(input, kind);
        } catch (OutOfMemoryError exhausted) {
            // Only the conversion is guarded. Its decoded and written images were locals of the conversion, already out of
            // reach here; the refusal allocates no stack trace. The permit is given back below, then the next upload may try.
            throw new MediaException(MediaException.Code.SERVICE_UNAVAILABLE);
        } finally { CONVERSIONS.release(); }
    }

    /** The type by the first bytes only; null for anything else. */
    public static Kind detect(byte[] data) {
        if (data == null) return null;
        if (startsWith(data, PNG_SIGNATURE)) return Kind.PNG;
        if (startsWith(data, JPEG_SIGNATURE)) return Kind.JPEG;
        if (startsWith(data, PDF_SIGNATURE)) return Kind.PDF;
        return null;
    }

    /** Held by the conversion under way; visible to the checks of this package only. */
    static Semaphore conversions() { return CONVERSIONS; }

    // ---- What the sender says: may refuse, never accepts ----

    private static boolean declaredTypeFits(String declared, Kind kind) {
        if (declared == null) return true;
        String type = declared.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
        if (type.isEmpty() || type.equals("application/octet-stream")) return true;
        return switch (kind) {
            case PNG -> type.equals("image/png") || type.equals("image/x-png");
            case JPEG -> type.equals("image/jpeg") || type.equals("image/jpg") || type.equals("image/pjpeg");
            case PDF -> type.equals("application/pdf") || type.equals("application/x-pdf");
        };
    }

    private static boolean extensionFits(String fileName, Kind kind) {
        if (fileName == null || fileName.isEmpty()) return true;
        int dot = fileName.lastIndexOf('.');
        if (dot < 0) return true;
        String extension = fileName.substring(dot + 1).toLowerCase(Locale.ROOT);
        return switch (kind) {
            case PNG -> extension.equals("png");
            case JPEG -> extension.equals("jpg") || extension.equals("jpeg") || extension.equals("jpe") || extension.equals("jfif");
            case PDF -> extension.equals("pdf");
        };
    }

    // ---- Structure: nothing hidden around the image or the document ----

    /** IHDR first, IEND last with nothing after it, no animation, no markup in the chunks other than the pixels. */
    private static void checkPng(byte[] data) {
        int at = PNG_SIGNATURE.length;
        boolean first = true;
        while (at <= data.length - 12) {
            long length = ((data[at] & 0xFFL) << 24) | ((data[at + 1] & 0xFFL) << 16) | ((data[at + 2] & 0xFFL) << 8) | (data[at + 3] & 0xFFL);
            if (length > data.length - at - 12L) throw unsupported();
            for (int k = 4; k < 8; k++) {
                int c = data[at + k] & 0xFF;
                if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'))) throw unsupported();
            }
            String type = new String(data, at + 4, 4, StandardCharsets.US_ASCII);
            if (first != type.equals("IHDR")) throw unsupported();
            first = false;
            if (type.equals("acTL") || type.equals("fcTL") || type.equals("fdAT")) throw unsupported();
            if (!type.equals("IDAT") && markup(data, at + 8, at + 8 + (int) length, true)) throw unsupported();
            at += 12 + (int) length;
            if (type.equals("IEND")) {
                if (at != data.length) throw unsupported();
                return;
            }
        }
        throw unsupported();
    }

    /**
     * Walks the segments up to the end marker (EOI): no markup in the application segments or comments, nothing after
     * EOI but zero padding, no second image.
     */
    private static void checkJpeg(byte[] data) {
        int at = 2;
        boolean entropy = false;
        while (true) {
            if (at >= data.length - 1) throw unsupported();
            if (entropy) {
                if ((data[at] & 0xFF) != 0xFF) { at++; continue; }
                int next = data[at + 1] & 0xFF;
                if (next == 0xFF) { at++; continue; }
                if (next == 0x00 || (next >= 0xD0 && next <= 0xD7)) { at += 2; continue; }
                entropy = false;
            }
            if ((data[at] & 0xFF) != 0xFF) throw unsupported();
            int marker = data[at + 1] & 0xFF;
            if (marker == 0xFF) { at++; continue; }
            if (marker == 0xD9) {
                for (int k = at + 2; k < data.length; k++) if (data[k] != 0) throw unsupported();
                return;
            }
            if (marker == 0xD8 || marker == 0x01 || marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) throw unsupported();
            if (at + 3 >= data.length) throw unsupported();
            int length = ((data[at + 2] & 0xFF) << 8) | (data[at + 3] & 0xFF);
            if (length < 2 || at + 2L + length > data.length) throw unsupported();
            if (((marker >= 0xE0 && marker <= 0xEF) || marker == 0xFE) && markup(data, at + 4, at + 2 + length, true)) {
                throw unsupported();
            }
            at += 2 + length;
            if (marker == 0xDA) entropy = true;
        }
    }

    /** %%EOF within the last 1 024 bytes, no markup of a web page anywhere, and no active name ({@link #ACTIVE_PDF_NAMES}). */
    private static void checkPdf(byte[] data) {
        if (indexOf(data, PDF_END, Math.max(0, data.length - 1024), data.length) < 0) throw unsupported();
        if (markup(data, 0, data.length, false) || markup(data, 0, Math.min(data.length, 1024), true)) throw unsupported();
        if (activePdfName(data)) throw unsupported();
    }

    /**
     * Hardening, not a guarantee: the names are read in the bytes as they are, so a name inside a compressed object stream
     * (or any other compressed stream) cannot be seen, and nothing here decompresses. A PDF is still only ever served as a
     * download, with nosniff and a sandbox.
     */
    private static boolean activePdfName(byte[] data) {
        List<int[]> streams = streamData(data);
        int stream = 0;
        for (int at = 0; at < data.length; ) {
            if (data[at] != '/') { at++; continue; }
            int end = at + 1;
            while (end < data.length && regular(data[end])) end++;
            String name = pdfName(data, at + 1, end);
            if (name != null && ACTIVE_PDF_NAMES.contains(name)) {
                while (stream < streams.size() && streams.get(stream)[1] <= at) stream++;
                boolean inStreamData = stream < streams.size() && streams.get(stream)[0] <= at;
                if (!(inStreamData && SHORT_PDF_NAMES.contains(name))) return true;
            }
            at = end;
        }
        return false;
    }

    /**
     * The name whose characters are {@code data[from..to)}, its {@code #xx} escapes decoded; null when it is longer than
     * every name looked for. It ends at the first white-space or delimiter, so /JS never matches /JSomething.
     */
    private static String pdfName(byte[] data, int from, int to) {
        if (to - from > 3 * LONGEST_PDF_NAME) return null;
        StringBuilder name = new StringBuilder(LONGEST_PDF_NAME);
        for (int at = from; at < to; at++) {
            int c = data[at] & 0xFF;
            if (c == '#' && at + 2 < to && hex(data[at + 1]) >= 0 && hex(data[at + 2]) >= 0) {
                c = hex(data[at + 1]) * 16 + hex(data[at + 2]);
                at += 2;
            }
            if (name.length() == LONGEST_PDF_NAME) return null;
            name.append((char) c);
        }
        return name.toString();
    }

    /**
     * The data of each stream, as [first byte, end): after the keyword {@code stream} that closes a dictionary ({@code >>},
     * then white-space) and its end of line, up to the next {@code endstream}.
     */
    private static List<int[]> streamData(byte[] data) {
        List<int[]> streams = new ArrayList<>();
        for (int at = indexOf(data, STREAM, 0, data.length); at >= 0; at = indexOf(data, STREAM, at + 1, data.length)) {
            int before = at - 1;
            while (before >= 0 && whiteSpace(data[before])) before--;
            if (before < 1 || data[before] != '>' || data[before - 1] != '>') continue;
            int keywordEnd = at + STREAM.length, start = keywordEnd;
            if (start < data.length && data[start] == '\r') start++;
            if (start < data.length && data[start] == '\n') start++;
            if (start == keywordEnd) continue;
            int end = indexOf(data, END_STREAM, start, data.length);
            if (end < 0) end = data.length;
            streams.add(new int[] { start, end });
            at = end;
        }
        return streams;
    }

    /** PDF white-space: NUL, tab, line feed, form feed, carriage return and space. */
    private static boolean whiteSpace(byte b) { return b == 0 || b == '\t' || b == '\n' || b == '\f' || b == '\r' || b == ' '; }
    /** Neither white-space nor one of the delimiters ( ) &lt; &gt; [ ] { } / %. */
    private static boolean regular(byte b) {
        return !whiteSpace(b) && b != '(' && b != ')' && b != '<' && b != '>' && b != '[' && b != ']' && b != '{' && b != '}'
                && b != '/' && b != '%';
    }
    private static int hex(byte b) {
        if (b >= '0' && b <= '9') return b - '0';
        if (b >= 'a' && b <= 'f') return b - 'a' + 10;
        if (b >= 'A' && b <= 'F') return b - 'A' + 10;
        return -1;
    }

    // ---- Decoding and writing again ----

    private static Sanitized convert(byte[] input, Kind kind) {
        BufferedImage decoded;
        int width, height;
        try (ImageInputStream stream = new MemoryCacheImageInputStream(new ByteArrayInputStream(input))) {
            var readers = ImageIO.getImageReadersByFormatName(kind == Kind.PNG ? "png" : "jpeg");
            if (!readers.hasNext()) throw unsupported();
            ImageReader reader = readers.next();
            try {
                // Not forward-only: counting the frames below searches the in-memory stream. Metadata is never parsed.
                reader.setInput(stream, false, true);
                if (reader.getNumImages(true) != 1) throw unsupported();
                // Header dimensions are checked before any pixel is allocated.
                width = reader.getWidth(0);
                height = reader.getHeight(0);
                if (width < 1 || height < 1) throw unsupported();
                if (width > MAX_SIDE || height > MAX_SIDE || (long) width * height > MAX_PIXELS) throw tooBig();
                if ((long) width * height * bytesPerPixel(reader.getRawImageType(0)) > MAX_DECODED_BYTES) throw tooBig();
                decoded = reader.read(0);
            } finally { reader.dispose(); }
        } catch (IOException | RuntimeException hidden) {
            if (hidden instanceof MediaException known) throw known;
            throw unsupported();
        }
        if (decoded == null || decoded.getWidth() != width || decoded.getHeight() != height) throw unsupported();
        byte[] written = kind == Kind.PNG ? writePng(decoded) : writeJpeg(decoded);
        return new Sanitized(kind, written, width, height);
    }

    private static long bytesPerPixel(ImageTypeSpecifier raw) {
        if (raw == null) return 4;
        int bits = 0;
        for (int size : raw.getSampleModel().getSampleSize()) bits += size;
        return Math.max(1, (bits + 7) / 8);
    }

    /** PNG again, transparency kept; no metadata object is given, so no text, time, position or colour profile chunk. */
    private static byte[] writePng(BufferedImage image) {
        ImageWriter writer = ImageIO.getImageWritersByFormatName("png").next();
        try {
            BufferedImage source = image;
            if (!writer.getOriginatingProvider().canEncodeImage(ImageTypeSpecifier.createFromRenderedImage(image))) {
                source = redraw(image, image.getColorModel().hasAlpha() ? BufferedImage.TYPE_INT_ARGB : BufferedImage.TYPE_INT_RGB);
            }
            return write(writer, source, null);
        } finally { writer.dispose(); }
    }

    /** JPEG again at quality 0.9; no metadata object is given, so only the plain JFIF header is written. */
    private static byte[] writeJpeg(BufferedImage image) {
        BufferedImage source = image.getType() == BufferedImage.TYPE_3BYTE_BGR || image.getType() == BufferedImage.TYPE_BYTE_GRAY
                || image.getType() == BufferedImage.TYPE_INT_RGB ? image : redraw(image, BufferedImage.TYPE_INT_RGB);
        ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
        try {
            ImageWriteParam param = writer.getDefaultWriteParam();
            param.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
            param.setCompressionQuality(0.9f);
            return write(writer, source, param);
        } finally { writer.dispose(); }
    }

    private static byte[] write(ImageWriter writer, BufferedImage image, ImageWriteParam param) {
        var output = new BoundedImageOutput(MAX_BYTES);
        try {
            writer.setOutput(output);
            writer.write(null, new IIOImage(image, null, null), param);
        } catch (IOException | RuntimeException failure) {
            if (output.exceeded) throw new MediaException(MediaException.Code.MEDIA_TOO_LARGE);
            throw new MediaException(MediaException.Code.SERVICE_UNAVAILABLE);
        }
        if (output.exceeded) throw new MediaException(MediaException.Code.MEDIA_TOO_LARGE);
        return output.bytes();
    }

    private static BufferedImage redraw(BufferedImage image, int type) {
        BufferedImage copy = new BufferedImage(image.getWidth(), image.getHeight(), type);
        Graphics2D graphics = copy.createGraphics();
        try { graphics.drawImage(image, 0, 0, null); } finally { graphics.dispose(); }
        return copy;
    }

    /**
     * The written file, in memory and never on disk, refused as soon as it would pass the size limit instead of growing
     * first. Seekable, as the PNG writer goes back to fill the length of each chunk.
     */
    private static final class BoundedImageOutput extends ImageOutputStreamImpl {
        private final int limit;
        private byte[] buffer = new byte[1 << 16];
        private int length;
        private boolean exceeded;
        BoundedImageOutput(int limit) { this.limit = limit; }

        @Override public void write(int b) throws IOException { write(new byte[] { (byte) b }, 0, 1); }
        @Override public void write(byte[] b, int off, int len) throws IOException {
            checkClosed();
            flushBits();
            long end = streamPos + len;
            if (exceeded || end > limit) { exceeded = true; throw new IOException("LIMIT"); }
            if (end > buffer.length) buffer = Arrays.copyOf(buffer, (int) Math.min(limit, Math.max(end, 2L * buffer.length)));
            System.arraycopy(b, off, buffer, (int) streamPos, len);
            streamPos = end;
            length = Math.max(length, (int) end);
        }
        @Override public int read() throws IOException {
            checkClosed();
            bitOffset = 0;
            return streamPos < length ? buffer[(int) streamPos++] & 0xFF : -1;
        }
        @Override public int read(byte[] b, int off, int len) throws IOException {
            checkClosed();
            bitOffset = 0;
            if (len == 0) return 0;
            if (streamPos >= length) return -1;
            int count = (int) Math.min(len, length - streamPos);
            System.arraycopy(buffer, (int) streamPos, b, off, count);
            streamPos += count;
            return count;
        }
        @Override public long length() { return length; }
        byte[] bytes() { return Arrays.copyOf(buffer, length); }
    }

    // ---- Bytes ----

    static boolean markup(byte[] data, int from, int to, boolean shortTags) {
        for (int at = from; at < to; at++) {
            if (data[at] != '<') continue;
            for (Tag tag : TAGS) {
                if ((shortTags || tag.everywhere) && matches(data, at, to, tag)) return true;
            }
        }
        return false;
    }

    private static boolean matches(byte[] data, int at, int to, Tag tag) {
        byte[] text = tag.text;
        if (at + text.length > to) return false;
        for (int k = 0; k < text.length; k++) {
            int c = data[at + k] & 0xFF;
            if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
            if (c != text[k]) return false;
        }
        if (!tag.delimited) return true;
        int next = at + text.length;
        if (next >= to) return true;
        int c = data[next] & 0xFF;
        return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '>' || c == '/';
    }

    private static int indexOf(byte[] data, byte[] needle, int from, int to) {
        for (int at = from; at <= to - needle.length; at++) {
            if (Arrays.equals(data, at, at + needle.length, needle, 0, needle.length)) return at;
        }
        return -1;
    }

    private static boolean startsWith(byte[] data, byte[] prefix) {
        return data.length >= prefix.length && Arrays.equals(data, 0, prefix.length, prefix, 0, prefix.length);
    }

    private static Tag tag(String text, boolean delimited, boolean everywhere) {
        return new Tag(text.getBytes(StandardCharsets.US_ASCII), delimited, everywhere);
    }
    private static MediaException unsupported() { return new MediaException(MediaException.Code.UNSUPPORTED_MEDIA); }
    private static MediaException tooBig() { return new MediaException(MediaException.Code.IMAGE_TOO_BIG); }
}
