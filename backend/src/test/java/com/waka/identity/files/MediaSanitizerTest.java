package com.waka.identity.files;

import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.util.List;
import java.util.Set;
import java.util.function.Supplier;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.Test;
import static com.waka.identity.files.MediaSamples.*;
import static org.junit.jupiter.api.Assertions.*;

/** E6: what the media library accepts, by the first bytes and the structure of the file, never by what the sender says. */
class MediaSanitizerTest {

    @Test void aPngIsWrittenAgainWithItsTransparencyAndWithoutItsTextChunks() throws Exception {
        byte[] sent = pngWithText("Comment", "Kribi, plage du Lobe");
        assertTrue(pngChunks(sent).contains("tEXt"));
        var clean = MediaSanitizer.sanitize(sent, "application/octet-stream", "fichier.png");
        assertEquals(MediaSanitizer.Kind.PNG, clean.kind());
        assertEquals(48, clean.width()); assertEquals(32, clean.height());
        List<String> chunks = pngChunks(clean.bytes());
        assertEquals("IHDR", chunks.getFirst()); assertEquals("IEND", chunks.getLast());
        for (String type : List.of("tEXt", "zTXt", "iTXt", "eXIf", "tIME", "iCCP", "pHYs")) assertFalse(chunks.contains(type), type);
        assertFalse(contains(clean.bytes(), "Kribi"));
        BufferedImage image = ImageIO.read(new ByteArrayInputStream(clean.bytes()));
        assertTrue(image.getColorModel().hasAlpha(), "transparency kept");
        assertEquals(0, image.getRGB(0, 0) >>> 24);
        assertEquals(128, image.getRGB(24, 0) >>> 24);
        assertEquals(255, image.getRGB(40, 0) >>> 24);
        assertEquals("SanitizedMedia[REDACTED]", clean.toString());
    }

    @Test void aJpegLosesItsExifGpsPositionAndCamera() throws Exception {
        byte[] sent = jpegWithExifGps(320, 200);
        assertTrue(jpegHeaderMarkers(sent).contains(0xE1));
        assertTrue(contains(sent, "Exif") && contains(sent, "Tecno"));
        var clean = MediaSanitizer.sanitize(sent, "image/jpeg", "photo.JPG");
        assertEquals(MediaSanitizer.Kind.JPEG, clean.kind());
        List<Integer> markers = jpegHeaderMarkers(clean.bytes());
        for (int marker = 0xE1; marker <= 0xEF; marker++) assertFalse(markers.contains(marker), "no APP" + (marker - 0xE0));
        assertFalse(markers.contains(0xFE), "no comment");
        assertFalse(contains(clean.bytes(), "Exif"));
        assertFalse(contains(clean.bytes(), "Tecno"));
        BufferedImage image = ImageIO.read(new ByteArrayInputStream(clean.bytes()));
        assertEquals(320, image.getWidth()); assertEquals(200, image.getHeight());
        assertEquals(320, clean.width()); assertEquals(200, clean.height());
    }

    @Test void aPdfIsKeptAsItIsWithoutDimensions() {
        byte[] pdf = pdf();
        for (String declared : new String[] { null, "", "application/octet-stream", "application/pdf", "Application/PDF; charset=binary" }) {
            var kept = MediaSanitizer.sanitize(pdf, declared, "Plan media.pdf");
            assertEquals(MediaSanitizer.Kind.PDF, kept.kind());
            assertArrayEquals(pdf, kept.bytes());
            assertNotSame(pdf, kept.bytes());
            assertNull(kept.width()); assertNull(kept.height());
        }
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdf, null, null).kind());
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdf, null, "sans extension").kind());
    }

    @Test void disguisedAndForeignFilesAreRefused() {
        unsupported(() -> MediaSanitizer.sanitize(svg(), "image/svg+xml", "affiche.svg"), "SVG");
        unsupported(() -> MediaSanitizer.sanitize(svg(), "image/png", "affiche.png"), "SVG named and declared as PNG");
        unsupported(() -> MediaSanitizer.sanitize(html(), "image/png", "affiche.png"), "HTML renamed .png");
        unsupported(() -> MediaSanitizer.sanitize(html(), "application/octet-stream", "fichier.png"), "HTML sent as bytes");
        unsupported(() -> MediaSanitizer.sanitize(gif(16, 16), "image/gif", "anime.gif"), "GIF");
        unsupported(() -> MediaSanitizer.sanitize(gif(16, 16), "application/octet-stream", "fichier.png"), "GIF renamed .png");
        unsupported(() -> MediaSanitizer.sanitize(webp(), null, null), "WebP");
        unsupported(() -> MediaSanitizer.sanitize(new byte[0], null, null), "empty");
        unsupported(() -> MediaSanitizer.sanitize(pdf(), "image/png", "fichier.pdf"), "PDF declared as an image");
        unsupported(() -> MediaSanitizer.sanitize(pdf(), "application/octet-stream", "affiche.png"), "PDF named as an image");
        unsupported(() -> MediaSanitizer.sanitize(png(16, 16, 0), "image/jpeg", null), "PNG declared as JPEG");
        unsupported(() -> MediaSanitizer.sanitize(jpeg(16, 16), "application/octet-stream", "fichier.pdf"), "JPEG named as PDF");
        unsupported(() -> MediaSanitizer.sanitize(png(16, 16, 0), "text/html", null), "declared as a web page");
        unsupported(() -> MediaSanitizer.sanitize(png(16, 16, 0), null, "fichier.html"), "named as a web page");
    }

    @Test void filesHidingOtherContentAreRefused() {
        unsupported(() -> MediaSanitizer.sanitize(pngWithPageAfterEnd(), null, "fichier.png"), "web page after the PNG end");
        unsupported(() -> MediaSanitizer.sanitize(pngWithText("Comment", "<script>alert(1)</script>"), null, null), "script in a PNG text chunk");
        unsupported(() -> MediaSanitizer.sanitize(pngWithText("Comment", "<svg onload=alert(1)>"), null, null), "SVG in a PNG text chunk");
        unsupported(() -> MediaSanitizer.sanitize(animatedPng(), null, null), "animated PNG");
        unsupported(() -> MediaSanitizer.sanitize(jpegWithScriptComment(), null, null), "script in a JPEG comment");
        unsupported(() -> MediaSanitizer.sanitize(concat(jpeg(16, 16), html()), null, null), "web page after the JPEG end");
        unsupported(() -> MediaSanitizer.sanitize(concat(jpeg(16, 16), jpeg(16, 16)), null, null), "two JPEG images");
        unsupported(() -> MediaSanitizer.sanitize(pdfWithPage(), null, "fichier.pdf"), "PDF that is also a web page");
        byte[] noEnd = java.util.Arrays.copyOf(pdf(), pdf().length - 7);
        unsupported(() -> MediaSanitizer.sanitize(noEnd, null, null), "PDF without its end marker");
        byte[] cut = java.util.Arrays.copyOf(png(32, 24, 0), 60);
        unsupported(() -> MediaSanitizer.sanitize(cut, null, null), "PNG cut short");
        // Zero padding after the JPEG end is tolerated: some cameras add it.
        assertEquals(MediaSanitizer.Kind.JPEG, MediaSanitizer.sanitize(concat(jpeg(16, 16), new byte[8]), null, null).kind());
    }

    @Test void theAnnouncedSizeIsCheckedBeforeAnyPixelIsDecoded() {
        assertCode(MediaException.Code.IMAGE_TOO_BIG, () -> MediaSanitizer.sanitize(png(8001, 1, 0), null, null), "8 001 pixels wide");
        assertCode(MediaException.Code.IMAGE_TOO_BIG, () -> MediaSanitizer.sanitize(pngHeader(3500, 5001, 8, 0), null, null),
                "17 503 500 pixels of one byte, announced only");
        assertCode(MediaException.Code.IMAGE_TOO_BIG, () -> MediaSanitizer.sanitize(pngHeader(2959, 2958, 16, 6), null, null),
                "16 bits per channel: 70 021 776 bytes once decoded");
        assertCode(MediaException.Code.IMAGE_TOO_BIG, () -> MediaSanitizer.sanitize(pngHeader(4000, 3200, 16, 6), null, null),
                "16 bits per channel: 102 MB once decoded");
        assertCode(MediaException.Code.IMAGE_TOO_BIG, () -> MediaSanitizer.sanitize(pngHeader(1, 8001, 8, 0), null, null), "8 001 pixels high");
        assertEquals(8000, MediaSanitizer.sanitize(png(8000, 1, 0), null, null).width(), "8 000 pixels is still accepted");
        // At the limits the announced size passes; these headers carry no pixels, so the decoding refuses them afterwards.
        unsupported(() -> MediaSanitizer.sanitize(pngHeader(3500, 5000, 8, 0), null, null), "17 500 000 pixels: an A3 page at 300 dpi fits");
        unsupported(() -> MediaSanitizer.sanitize(pngHeader(2958, 2958, 16, 6), null, null), "69 998 112 bytes once decoded");
        assertEquals(17_500_000L, MediaSanitizer.MAX_PIXELS);
        assertEquals(1, MediaSanitizer.conversions().availablePermits());
    }

    @Test void runningOutOfMemoryDuringTheConversionIsServiceUnavailableAndFreesThePermit() {
        byte[] png = png(32, 24, 0);
        MediaException.Code code = null;
        try {
            MediaSanitizer.sanitize(png, null, null, 50, (bytes, kind) -> { throw new OutOfMemoryError("no memory left for the pixels"); });
        } catch (MediaException refused) {
            code = refused.code();
        } catch (OutOfMemoryError escaped) {
            fail("the memory failure left the conversion instead of answering 503");
        }
        assertEquals(MediaException.Code.SERVICE_UNAVAILABLE, code);
        assertEquals(1, MediaSanitizer.conversions().availablePermits(), "the permit is given back");
        assertEquals(MediaSanitizer.Kind.PNG, MediaSanitizer.sanitize(png, null, null, 50).kind(), "the next image is converted");
        // Only the conversion is guarded: a PDF is never converted, and the checks before it still answer as before.
        unsupported(() -> MediaSanitizer.sanitize(svg(), null, null, 50, (bytes, kind) -> { throw new OutOfMemoryError(); }), "SVG");
    }

    @Test void aPdfNamingAnActionAScriptAFileAFormOrEncryptionIsRefused() {
        for (String name : List.of("JavaScript", "JS", "Launch", "EmbeddedFile", "EmbeddedFiles", "RichMedia", "XFA", "AA", "Encrypt",
                "SubmitForm", "ImportData", "GoToE", "GoToR")) {
            unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/OpenAction << /S /" + name + " >>"), null, "plan.pdf"), name + " as a value");
            unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/" + name + " 5 0 R"), null, "plan.pdf"), name + " as a key");
        }
        // Written with #xx escapes, the name is the same name.
        for (String escaped : List.of("/J#61vaScript", "/#4A#53", "/#4a#53", "/Launc#68", "/E#6dbeddedFile", "/#41A", "/Encryp#74", "/GoTo#52")) {
            unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/Names << " + escaped + " 5 0 R >>"), null, null), escaped);
        }
        // A name ends at white-space or at a delimiter, whatever follows.
        for (String after : List.of(" ", "/", "[", "<", "(", "\n", "\r", "\t", "\f", "]", ">", ")", "{", "}", "%")) {
            unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/Extra << /S /Rendition /JS" + after + "(app) >>"), null, null),
                    "/JS then " + (int) after.charAt(0));
            assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithCatalog("/Extra << /S /Rendition /JSX" + after + "(app) >>"),
                    null, null).kind(), "/JSX then " + (int) after.charAt(0));
        }
        unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/S/JavaScript/JS(app)"), null, null), "names written together");
        // Other names, longer, or ending otherwise, are not the same name.
        for (String other : List.of("/JSomething 1", "/JSX 1", "/AAPL 1", "/JavaScripts 1", "/Encrypted 1", "/J#53x 1", "/JS#20 1",
                "/XFAForm 1", "/Launcher 1", "/GoTo 3 0 R", "/URI (https://ouimoon.com)")) {
            assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithCatalog(other), null, null).kind(), other);
        }
        // What most exported documents carry stays accepted.
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithCatalog("/OpenAction [3 0 R /Fit] /PageMode /UseOutlines"),
                null, null).kind(), "OpenAction");
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithCatalog("/Extra << /Type /ObjStm /N 1 /First 4 >>"),
                null, null).kind(), "ObjStm");
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithStream(ascii("1 0 2 9 << /Type /Font >> << /Type /Page >>")),
                null, null).kind(), "a stream of objects");
    }

    @Test void inCompressedDataOnlyTheLongerNamesCount() {
        // Compressed bytes may hold /JS or /AA by chance: inside the data of a stream they are not names.
        byte[] data = concat(noise(4096, 11), ascii("/JS ("), noise(4096, 12), ascii("/AA<<"), noise(4096, 13), ascii("/JS\n"));
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithStream(data), null, null).kind());
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdfWithStream(noise(1 << 20, 14)), null, null).kind(), "1 MiB of noise");
        // Every longer name is refused inside a stream too, and a short one outside it.
        for (String name : List.of("/JavaScript ", "/Launch ", "/EmbeddedFile ", "/XFA ", "/GoToR ", "/J#61vaScript ")) {
            unsupported(() -> MediaSanitizer.sanitize(pdfWithStream(concat(noise(512, 15), ascii(name), noise(512, 16))), null, null), name);
        }
        byte[] outside = pdfWithStream(noise(512, 17));
        byte[] withKey = concat(java.util.Arrays.copyOf(outside, outside.length - 7), ascii("/JS (app)\n%%EOF\n"));
        unsupported(() -> MediaSanitizer.sanitize(withKey, null, null), "/JS after the stream");
        // The keyword "stream" counts only after a dictionary: a string cannot hide names behind it.
        unsupported(() -> MediaSanitizer.sanitize(pdfWithCatalog("/Title (stream\n) /AA << /O 5 0 R >> % endstream"), null, null), "fake stream");
    }

    @Test void sizeIsLimitedOnTheBytesReceivedAndOnTheFileWrittenAgain() {
        assertCode(MediaException.Code.MEDIA_TOO_LARGE, () -> MediaSanitizer.sanitize(pdfOfSize(MediaSanitizer.MAX_BYTES + 1), null, null), "10 MiB + 1");
        assertEquals(MediaSanitizer.MAX_BYTES, MediaSanitizer.sanitize(pdfOfSize(MediaSanitizer.MAX_BYTES), null, null).bytes().length);
        byte[] noisy = noisyJpeg(4000, 4000, 0.6f);
        assertTrue(noisy.length <= MediaSanitizer.MAX_BYTES, "small enough to be sent: " + noisy.length + " bytes");
        assertCode(MediaException.Code.MEDIA_TOO_LARGE, () -> MediaSanitizer.sanitize(noisy, null, null),
                "16 MP of noise sent in " + noisy.length + " bytes, about 14 MB once written again at quality 0.9");
    }

    @Test void oneConversionAtATimeThenServiceUnavailable() throws Exception {
        byte[] png = png(32, 24, 0);
        assertTrue(MediaSanitizer.conversions().tryAcquire());
        try {
            assertCode(MediaException.Code.SERVICE_UNAVAILABLE, () -> MediaSanitizer.sanitize(png, null, null, 50), "an image waits for the conversion under way");
            assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.sanitize(pdf(), null, null, 50).kind(), "a PDF is not converted");
            unsupported(() -> MediaSanitizer.sanitize(svg(), null, null, 50), "a refusal never waits");
        } finally { MediaSanitizer.conversions().release(); }
        assertEquals(MediaSanitizer.Kind.PNG, MediaSanitizer.sanitize(png, null, null, 50).kind());
        assertEquals(1, MediaSanitizer.conversions().availablePermits());
    }

    @Test void theKindComesFromTheFirstBytesOnly() {
        assertEquals(MediaSanitizer.Kind.PNG, MediaSanitizer.detect(png(4, 4, 0)));
        assertEquals(MediaSanitizer.Kind.JPEG, MediaSanitizer.detect(jpeg(4, 4)));
        assertEquals(MediaSanitizer.Kind.PDF, MediaSanitizer.detect(pdf()));
        for (byte[] other : List.of(svg(), html(), gif(4, 4), webp(), new byte[] { (byte) 0x89, 'P', 'N' })) assertNull(MediaSanitizer.detect(other));
        assertEquals(Set.of("image/png", "image/jpeg", "application/pdf"),
                Set.of(MediaSanitizer.Kind.PNG.contentType(), MediaSanitizer.Kind.JPEG.contentType(), MediaSanitizer.Kind.PDF.contentType()));
    }

    private static void unsupported(Supplier<?> operation, String why) { assertCode(MediaException.Code.UNSUPPORTED_MEDIA, operation, why); }
    private static void assertCode(MediaException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(MediaException.class, operation::get, why).code(), why);
    }
}
