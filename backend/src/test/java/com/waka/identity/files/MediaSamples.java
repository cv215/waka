package com.waka.identity.files;

import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.zip.CRC32;
import java.util.zip.Deflater;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.MemoryCacheImageOutputStream;

/** E6: synthetic files for the media library checks, built byte by byte; no real photo, place or person. */
public final class MediaSamples {
    private MediaSamples() { }

    /** A PNG with transparency: a clear corner, a half-transparent band and an opaque band; {@code variant} changes one pixel. */
    public static byte[] png(int width, int height, int variant) {
        BufferedImage image = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB);
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                int alpha = x < width / 3 ? 0 : x < 2 * width / 3 ? 128 : 255;
                image.setRGB(x, y, (alpha << 24) | (20 << 16) | (120 << 8) | 200);
            }
        }
        image.setRGB(width - 1, height - 1, 0xFF000000 | (variant & 0xFFFFFF));
        return write(image, "png");
    }

    public static byte[] jpeg(int width, int height) {
        BufferedImage image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        var g = image.createGraphics();
        g.setColor(new Color(240, 200, 40)); g.fillRect(0, 0, width, height);
        g.setColor(new Color(20, 120, 200)); g.fillRect(0, 0, width / 2, height / 2);
        g.dispose();
        return write(image, "jpeg");
    }

    public static byte[] gif(int width, int height) {
        return write(new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB), "gif");
    }

    /** Noise written at a low JPEG quality: small to send, too large once written again at quality 0.9. */
    public static byte[] noisyJpeg(int width, int height, float quality) {
        BufferedImage image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        Random random = new Random(7);
        for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) image.setRGB(x, y, random.nextInt(0x1000000));
        ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
        var out = new ByteArrayOutputStream();
        try (var stream = new MemoryCacheImageOutputStream(out)) {
            writer.setOutput(stream);
            ImageWriteParam param = writer.getDefaultWriteParam();
            param.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
            param.setCompressionQuality(quality);
            writer.write(null, new IIOImage(image, null, null), param);
        } catch (IOException e) { throw new UncheckedIOException(e); }
        finally { writer.dispose(); }
        return out.toByteArray();
    }

    /** A small valid PDF, kept as it is by the library. */
    public static byte[] pdf() {
        return ascii("%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\nendobj\n"
                + "trailer\n<< /Root 1 0 R >>\n%%EOF\n");
    }

    /** The small valid PDF, with {@code entries} written into the dictionary of its catalog. */
    public static byte[] pdfWithCatalog(String entries) {
        return ascii("%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R " + entries + " >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\n"
                + "endobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n");
    }

    /** The small valid PDF with a third object, a compressed stream holding {@code data} as it is. */
    public static byte[] pdfWithStream(byte[] data) {
        return concat(ascii("%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\nendobj\n"
                + "3 0 obj\n<< /Length " + data.length + " /Filter /FlateDecode >>\nstream\r\n"), data,
                ascii("\r\nendstream\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n"));
    }

    /** {@code size} bytes that look like compressed data, always the same for the same {@code seed}. */
    public static byte[] noise(int size, long seed) {
        byte[] data = new byte[size];
        new Random(seed).nextBytes(data);
        return data;
    }

    /** A PDF of exactly {@code size} bytes. */
    public static byte[] pdfOfSize(int size) {
        byte[] head = ascii("%PDF-1.7\n%"), tail = ascii("\n%%EOF\n");
        byte[] data = new byte[size];
        System.arraycopy(head, 0, data, 0, head.length);
        java.util.Arrays.fill(data, head.length, size - tail.length, (byte) 'A');
        System.arraycopy(tail, 0, data, size - tail.length, tail.length);
        return data;
    }

    public static byte[] svg() {
        return ascii("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><script>alert(1)</script></svg>");
    }

    public static byte[] html() {
        return ascii("<!doctype html><html><body><script>alert(document.cookie)</script></body></html>");
    }

    public static byte[] webp() {
        return concat(ascii("RIFF"), new byte[] { 36, 0, 0, 0 }, ascii("WEBPVP8 "));
    }

    /** A page that is both a PDF for a reader and a web page for a browser. */
    public static byte[] pdfWithPage() {
        return ascii("%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n<html><body><script>alert(1)</script></body></html>\n%%EOF\n");
    }

    /** A real PNG followed by a web page after its last chunk. */
    public static byte[] pngWithPageAfterEnd() {
        return concat(png(32, 24, 1), html());
    }

    /** A real PNG with a text chunk right after IHDR. */
    public static byte[] pngWithText(String keyword, String text) {
        byte[] png = png(48, 32, 2);
        int afterHeader = 8 + 12 + 13;
        return concat(java.util.Arrays.copyOf(png, afterHeader),
                chunk("tEXt", concat(ascii(keyword), new byte[] { 0 }, text.getBytes(StandardCharsets.ISO_8859_1))),
                java.util.Arrays.copyOfRange(png, afterHeader, png.length));
    }

    /** A real PNG marked as animated (acTL right after IHDR). */
    public static byte[] animatedPng() {
        byte[] png = png(48, 32, 3);
        int afterHeader = 8 + 12 + 13;
        return concat(java.util.Arrays.copyOf(png, afterHeader), chunk("acTL", new byte[] { 0, 0, 0, 2, 0, 0, 0, 0 }),
                java.util.Arrays.copyOfRange(png, afterHeader, png.length));
    }

    /** Only a header and a few compressed bytes: the size it announces is read without decoding anything. */
    public static byte[] pngHeader(int width, int height, int bitDepth, int colorType) {
        ByteBuffer header = ByteBuffer.allocate(13);
        header.putInt(width).putInt(height).put((byte) bitDepth).put((byte) colorType).put((byte) 0).put((byte) 0).put((byte) 0);
        Deflater deflater = new Deflater();
        deflater.setInput(new byte[64]);
        deflater.finish();
        byte[] compressed = new byte[128];
        int length = deflater.deflate(compressed);
        deflater.end();
        return concat(new byte[] { (byte) 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' }, chunk("IHDR", header.array()),
                chunk("IDAT", java.util.Arrays.copyOf(compressed, length)), chunk("IEND", new byte[0]));
    }

    /**
     * Like a phone photo: an APP1 "Exif" segment, after the JFIF header, with a camera make and a GPS directory
     * (latitude 4° 3' N, longitude 9° 42' E, synthetic).
     */
    public static byte[] jpegWithExifGps(int width, int height) {
        byte[] jpeg = jpeg(width, height);
        int app0End = 4 + (((jpeg[4] & 0xFF) << 8) | (jpeg[5] & 0xFF));
        ByteBuffer tiff = ByteBuffer.allocate(146);
        tiff.put(new byte[] { 'M', 'M', 0, 42 }).putInt(8);
        // IFD0 at 8: Make (ASCII, at 38) and the GPS directory pointer (at 44).
        tiff.putShort((short) 2);
        tiff.putShort((short) 0x010F).putShort((short) 2).putInt(6).putInt(38);
        tiff.putShort((short) 0x8825).putShort((short) 4).putInt(1).putInt(44);
        tiff.putInt(0);
        tiff.put(ascii("Tecno")).put((byte) 0);
        // GPS directory at 44: LatitudeRef, Latitude (rationals at 98), LongitudeRef, Longitude (rationals at 122).
        tiff.putShort((short) 4);
        tiff.putShort((short) 1).putShort((short) 2).putInt(2).put(new byte[] { 'N', 0, 0, 0 });
        tiff.putShort((short) 2).putShort((short) 5).putInt(3).putInt(98);
        tiff.putShort((short) 3).putShort((short) 2).putInt(2).put(new byte[] { 'E', 0, 0, 0 });
        tiff.putShort((short) 4).putShort((short) 5).putInt(3).putInt(122);
        tiff.putInt(0);
        if (tiff.position() != 98) throw new IllegalStateException("EXIF_LAYOUT");
        tiff.putInt(4).putInt(1).putInt(3).putInt(1).putInt(0).putInt(1);
        tiff.putInt(9).putInt(1).putInt(42).putInt(1).putInt(0).putInt(1);
        byte[] payload = concat(ascii("Exif"), new byte[] { 0, 0 }, tiff.array());
        int length = payload.length + 2;
        return concat(java.util.Arrays.copyOf(jpeg, app0End), new byte[] { (byte) 0xFF, (byte) 0xE1, (byte) (length >> 8), (byte) length },
                payload, java.util.Arrays.copyOfRange(jpeg, app0End, jpeg.length));
    }

    /** A real JPEG with a comment segment holding a script. */
    public static byte[] jpegWithScriptComment() {
        byte[] jpeg = jpeg(32, 24);
        byte[] comment = ascii("<script>alert(1)</script>");
        int length = comment.length + 2;
        return concat(java.util.Arrays.copyOf(jpeg, 2), new byte[] { (byte) 0xFF, (byte) 0xFE, (byte) (length >> 8), (byte) length },
                comment, java.util.Arrays.copyOfRange(jpeg, 2, jpeg.length));
    }

    /** The markers of a JPEG before its first scan, for instance 0xE0 for JFIF, 0xE1 for Exif. */
    public static List<Integer> jpegHeaderMarkers(byte[] jpeg) {
        List<Integer> markers = new ArrayList<>();
        int at = 2;
        while (at + 3 < jpeg.length) {
            int marker = jpeg[at + 1] & 0xFF;
            markers.add(marker);
            if (marker == 0xDA) break;
            at += 2 + (((jpeg[at + 2] & 0xFF) << 8) | (jpeg[at + 3] & 0xFF));
        }
        return markers;
    }

    /** The chunk types of a PNG, in order. */
    public static List<String> pngChunks(byte[] png) {
        List<String> types = new ArrayList<>();
        int at = 8;
        while (at + 8 <= png.length) {
            int length = ByteBuffer.wrap(png, at, 4).getInt();
            types.add(new String(png, at + 4, 4, StandardCharsets.US_ASCII));
            at += 12 + length;
        }
        return types;
    }

    public static byte[] chunk(String type, byte[] data) {
        byte[] name = ascii(type);
        CRC32 crc = new CRC32();
        crc.update(name);
        crc.update(data);
        return concat(ByteBuffer.allocate(4).putInt(data.length).array(), name, data, ByteBuffer.allocate(4).putInt((int) crc.getValue()).array());
    }

    public static byte[] concat(byte[]... parts) {
        var out = new ByteArrayOutputStream();
        for (byte[] part : parts) out.writeBytes(part);
        return out.toByteArray();
    }

    public static boolean contains(byte[] data, String text) {
        return new String(data, StandardCharsets.ISO_8859_1).contains(text);
    }

    /** The permit of the media conversions: a check holds it to line parallel uploads up before their inserts. */
    public static java.util.concurrent.Semaphore conversions() { return MediaSanitizer.conversions(); }

    private static byte[] write(BufferedImage image, String format) {
        var out = new ByteArrayOutputStream();
        try {
            if (!ImageIO.write(image, format, out)) throw new IllegalStateException("NO_WRITER");
        } catch (IOException e) { throw new UncheckedIOException(e); }
        return out.toByteArray();
    }

    public static byte[] ascii(String text) { return text.getBytes(StandardCharsets.ISO_8859_1); }
}
