package com.waka.identity.files;

import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.Arrays;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageReader;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.ImageInputStream;
import javax.imageio.stream.ImageOutputStream;

/**
 * Accepts JPEG or PNG recognized by their signature bytes, bounds dimensions before full decoding,
 * then re-encodes a plain JPEG: metadata such as GPS position is never kept.
 *
 * <p>Founder, 13 December 2026 (« meme si ca compresse avant de garder tant que la qualité est maintenue »): a picture
 * larger than {@link #KEPT_SIDE} pixels on its longest side is reduced to it, by successive halvings then a bicubic
 * step, and written at quality {@link #KEPT_QUALITY}. The small print of a licence or a registration card stays legible
 * and a file is two to three times lighter, so the server keeps many more driver files.
 */
public final class PhotoSanitizer {
    public record Sanitized(byte[] jpeg, int width, int height) {
        @Override public String toString() { return "Sanitized[REDACTED]"; }
    }
    public static final int MAX_BYTES = 10 * 1024 * 1024;
    static final int MIN_WIDTH = 320, MIN_HEIGHT = 240, MAX_SIDE = 8000;
    /** The app sends at most 3000 x 3000; 16 million pixels keeps one conversion near 130 MB of memory. */
    static final long MAX_PIXELS = 16_000_000L;
    /** The longest side kept, and the JPEG quality written (founder's choice of 13 December 2026). */
    static final int KEPT_SIDE = 2000;
    static final float KEPT_QUALITY = 0.85f;
    /** At most two conversions at once, whoever sends them: a burst of uploads cannot exhaust the server memory. */
    private static final Semaphore CONVERSIONS = new Semaphore(2, true);
    private static final byte[] JPEG = { (byte) 0xFF, (byte) 0xD8, (byte) 0xFF };
    private static final byte[] PNG = { (byte) 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
    private PhotoSanitizer() { }

    public static Sanitized sanitize(byte[] input, String declaredType) { return sanitize(input, declaredType, MIN_WIDTH, MIN_HEIGHT); }

    /** A picture that is not a document to read may be smaller (K114). */
    static Sanitized sanitize(byte[] input, String declaredType, int minWidth, int minHeight) {
        boolean acquired;
        try { acquired = CONVERSIONS.tryAcquire(10, TimeUnit.SECONDS); }
        catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); acquired = false; }
        if (!acquired) throw new FileException(FileException.Code.SERVICE_UNAVAILABLE);
        try { return convert(input, declaredType, minWidth, minHeight); } finally { CONVERSIONS.release(); }
    }

    private static Sanitized convert(byte[] input, String declaredType, int minWidth, int minHeight) {
        if (input == null || input.length == 0 || input.length > MAX_BYTES) throw invalid();
        String format;
        if ("image/jpeg".equals(declaredType) && startsWith(input, JPEG)) format = "jpeg";
        else if ("image/png".equals(declaredType) && startsWith(input, PNG)) format = "png";
        else throw invalid();
        BufferedImage decoded;
        try (ImageInputStream stream = ImageIO.createImageInputStream(new ByteArrayInputStream(input))) {
            var readers = ImageIO.getImageReadersByFormatName(format);
            if (stream == null || !readers.hasNext()) throw invalid();
            ImageReader reader = readers.next();
            try {
                // Not forward-only: counting the frames below needs to search the in-memory stream.
                reader.setInput(stream, false, true);
                if (reader.getNumImages(true) != 1) throw invalid();
                // Header dimensions are checked before any pixel is allocated.
                int width = reader.getWidth(0), height = reader.getHeight(0);
                if (width < minWidth || height < minHeight || width > MAX_SIDE || height > MAX_SIDE
                        || (long) width * height > MAX_PIXELS) throw invalid();
                decoded = reader.read(0);
            } finally { reader.dispose(); }
        } catch (IOException | RuntimeException hidden) {
            if (hidden instanceof FileException known) throw known;
            throw invalid();
        }
        if (decoded == null) throw invalid();
        int width = decoded.getWidth(), height = decoded.getHeight();
        BufferedImage rgb = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        Graphics2D graphics = rgb.createGraphics();
        try {
            graphics.setColor(Color.WHITE);
            graphics.fillRect(0, 0, width, height);
            graphics.drawImage(decoded, 0, 0, null);
        } finally { graphics.dispose(); }
        decoded = null;
        BufferedImage kept = reduced(rgb);
        return new Sanitized(encode(kept), kept.getWidth(), kept.getHeight());
    }

    /**
     * The picture with its longest side at most {@link #KEPT_SIDE}, proportions kept. Halving while the picture is more
     * than twice too large, then one bicubic step: a single large bicubic reduction would skip pixels and blur letters.
     */
    static BufferedImage reduced(BufferedImage image) {
        int longest = Math.max(image.getWidth(), image.getHeight());
        if (longest <= KEPT_SIDE) return image;
        double scale = (double) KEPT_SIDE / longest;
        int targetWidth = Math.max(1, (int) Math.round(image.getWidth() * scale));
        int targetHeight = Math.max(1, (int) Math.round(image.getHeight() * scale));
        BufferedImage current = image;
        while (current.getWidth() / 2 >= targetWidth && current.getHeight() / 2 >= targetHeight) {
            current = drawn(current, current.getWidth() / 2, current.getHeight() / 2);
        }
        return current.getWidth() == targetWidth && current.getHeight() == targetHeight ? current
                : drawn(current, targetWidth, targetHeight);
    }

    private static BufferedImage drawn(BufferedImage source, int width, int height) {
        BufferedImage target = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        Graphics2D graphics = target.createGraphics();
        try {
            graphics.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
            graphics.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);
            graphics.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
            graphics.drawImage(source, 0, 0, width, height, null);
        } finally { graphics.dispose(); }
        return target;
    }

    private static byte[] encode(BufferedImage image) {
        ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
        var bytes = new ByteArrayOutputStream();
        try (ImageOutputStream output = ImageIO.createImageOutputStream(bytes)) {
            writer.setOutput(output);
            ImageWriteParam param = writer.getDefaultWriteParam();
            param.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
            param.setCompressionQuality(KEPT_QUALITY);
            // No metadata object is passed: only the pixels are written.
            writer.write(null, new IIOImage(image, null, null), param);
        } catch (IOException hidden) {
            throw new FileException(FileException.Code.SERVICE_UNAVAILABLE);
        } finally { writer.dispose(); }
        return bytes.toByteArray();
    }

    private static boolean startsWith(byte[] data, byte[] prefix) {
        return data.length >= prefix.length && Arrays.equals(Arrays.copyOf(data, prefix.length), prefix);
    }
    private static FileException invalid() { return new FileException(FileException.Code.INVALID_FILE); }
}
