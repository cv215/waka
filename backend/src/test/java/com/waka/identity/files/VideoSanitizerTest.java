package com.waka.identity.files;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import org.junit.jupiter.api.Test;

import static com.waka.identity.files.VideoSamples.*;
import static org.junit.jupiter.api.Assertions.*;

/** Security point 12 (files sent): the identity video's container check, on synthetic files only. */
class VideoSanitizerTest {

    @Test void aPhoneRecordingIsAcceptedAndLosesThePlaceWhereItWasFilmed() {
        byte[] received = mp4(8_000, 1280, 720);
        assertTrue(contains(received, PLACE.getBytes(StandardCharsets.US_ASCII)));
        var checked = VideoSanitizer.check(received, "video/mp4");
        assertEquals("mp4", checked.container());
        assertEquals(8_000, checked.durationMs());
        assertEquals(1280, checked.width());
        assertEquals(720, checked.height());
        assertEquals(received.length, checked.bytes().length, "same length: every offset of the file stays right");
        assertFalse(contains(checked.bytes(), PLACE.getBytes(StandardCharsets.US_ASCII)), "the place of recording is zeroed");
        assertFalse(contains(checked.bytes(), "udta".getBytes(StandardCharsets.US_ASCII)), "the metadata box became free space");
        assertTrue(contains(received, PLACE.getBytes(StandardCharsets.US_ASCII)), "the received array is left unchanged");
        assertEquals("video/quicktime", VideoSanitizer.TYPES.stream().filter("video/quicktime"::equals).findFirst().orElseThrow());
        assertEquals(8_000, VideoSanitizer.check(concat(ftyp("qt  "), Arrays.copyOfRange(received, ftyp("isom").length, received.length)),
                "video/quicktime").durationMs(), "an iPhone's QuickTime file too");
    }

    @Test void aBrowsersFragmentedRecordingIsMeasuredFromItsFragments() {
        var checked = VideoSanitizer.check(fragmented(12), "video/mp4");
        assertEquals(12_000, checked.durationMs());
        assertEquals(640, checked.width());
        assertThrows(FileException.class, () -> VideoSanitizer.check(fragmented(1), "video/mp4"), "one second is too short");
        assertThrows(FileException.class, () -> VideoSanitizer.check(fragmented(40), "video/mp4"), "forty seconds is too long");
    }

    @Test void aBrowsersWebmIsAcceptedAndLosesItsTags() {
        byte[] received = webm(10);
        assertTrue(contains(received, PLACE.getBytes(StandardCharsets.US_ASCII)));
        var checked = VideoSanitizer.check(received, "video/webm");
        assertEquals("webm", checked.container());
        assertEquals(10_000, checked.durationMs());
        assertEquals(640, checked.width());
        assertEquals(480, checked.height());
        assertEquals(received.length, checked.bytes().length);
        assertFalse(contains(checked.bytes(), PLACE.getBytes(StandardCharsets.US_ASCII)), "the tags became a zeroed Void element");
        assertFalse(contains(checked.bytes(), "LOCATION".getBytes(StandardCharsets.US_ASCII)));
        // The cleaned file is still a valid WebM of the same duration.
        assertEquals(10_000, VideoSanitizer.check(checked.bytes(), "video/webm").durationMs());
    }

    @Test void theDurationAndThePictureAreBounded() {
        assertInvalid(mp4(1_500, 1280, 720), "video/mp4", "shorter than 2 s");
        assertInvalid(mp4(32_000, 1280, 720), "video/mp4", "longer than 31 s");
        assertInvalid(mp4(8_000, 320, 200), "video/mp4", "picture under 240 pixels");
        assertInvalid(mp4(8_000, 9_000, 720), "video/mp4", "picture over 8 000 pixels");
        assertInvalid(webm(1), "video/webm", "one second");
        assertInvalid(webm(40), "video/webm", "forty seconds");
    }

    @Test void theContentTypeMustMatchTheBytes() {
        assertInvalid(mp4(), "video/webm", "an MP4 sent as WebM");
        assertInvalid(webm(10), "video/mp4", "a WebM sent as MP4");
        assertInvalid(mp4(), "image/jpeg", "not a video type");
        assertInvalid(mp4(), null, "no type");
        byte[] jpeg = new byte[64];
        jpeg[0] = (byte) 0xFF; jpeg[1] = (byte) 0xD8; jpeg[2] = (byte) 0xFF;
        assertInvalid(jpeg, "video/mp4", "a picture");
        assertInvalid("<html><script>alert(1)</script></html>                      ".getBytes(StandardCharsets.US_ASCII), "video/mp4", "a page");
        assertInvalid(concat(box("ftyp", ascii("abcd"), u32(0), ascii("wxyz")), box("moov", trak(1, "vide", 640, 480)), mdat(10)),
                "video/mp4", "an unknown brand");
    }

    @Test void aBrokenOrPaddedStructureIsRefused() {
        byte[] good = mp4();
        assertInvalid(Arrays.copyOf(good, good.length - 3), "video/mp4", "cut short");
        assertInvalid(concat(good, "trailing".getBytes(StandardCharsets.US_ASCII)), "video/mp4", "bytes after the last box");
        byte[] lying = good.clone();
        lying[3] = (byte) 0xF0;
        assertInvalid(lying, "video/mp4", "a box larger than its file");
        assertInvalid(concat(mdat(10), good), "video/mp4", "media data before the file type");
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720)), mdat(10), box("moov", mvhd(1000, 8000))),
                "video/mp4", "two movie headers");
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720), box("cmov", zeros(16))), mdat(10)),
                "video/mp4", "a compressed movie header hides its structure");
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720))), "video/mp4", "no media data");
        assertInvalid(concat(ftyp("isom"), box("uuid", zeros(32)), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720)), mdat(10)),
                "video/mp4", "an unknown top-level box");
        byte[] webm = webm(10);
        assertInvalid(Arrays.copyOf(webm, webm.length - 5), "video/webm", "a WebM cut inside a block");
        assertInvalid(concat(webm, new byte[] { 0x42, (byte) 0x86 }), "video/webm", "a WebM followed by stray bytes");
    }

    @Test void onlyVideoAndSoundTracksAndNoAttachedFile() {
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "soun", 0, 0)), mdat(10)), "video/mp4", "sound only");
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720), trak(2, "text", 0, 0)), mdat(10)),
                "video/mp4", "a text track");
        assertInvalid(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "meta", 0, 0), trak(2, "vide", 1280, 720)), mdat(10)),
                "video/mp4", "a metadata track");
        assertEquals(8_000, VideoSanitizer.check(concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720),
                trak(2, "soun", 0, 0)), mdat(10)), "video/mp4").durationMs(), "video with its sound is fine");
        assertInvalid(webmWithAttachment(), "video/webm", "an attached file");
        assertInvalid(webmTrack(17, "S_TEXT/UTF8"), "video/webm", "a subtitle track");
        assertInvalid(webmTrack(1, "V_THEORA"), "video/webm", "an unexpected codec");
        assertInvalid(webmTrack(2, "A_OPUS"), "video/webm", "sound only");
    }

    @Test void tooManyPartsOrTooLargeIsRefused() {
        byte[] many = new byte[0];
        byte[] free = box("free");
        var out = new java.io.ByteArrayOutputStream();
        out.writeBytes(ftyp("isom"));
        for (int i = 0; i < VideoSanitizer.MAX_PARTS + 1; i++) out.writeBytes(free);
        out.writeBytes(box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720)));
        out.writeBytes(mdat(10));
        many = out.toByteArray();
        assertInvalid(many, "video/mp4", "more than 20 000 boxes");
        byte[] huge = concat(ftyp("isom"), box("moov", mvhd(1000, 8000), trak(1, "vide", 1280, 720)), mdat(VideoSanitizer.MAX_BYTES));
        assertInvalid(huge, "video/mp4", "more than 10 MiB");
        assertInvalid(new byte[0], "video/mp4", "empty");
        assertInvalid(null, "video/mp4", "nothing");
    }

    /** Security review of 7 December: runs with no per-sample field took no room, so a 300 KB file made the server count
     *  20 billion samples. The samples of all the runs are now bounded before any loop. */
    @Test void fragmentRunsCannotMakeTheServerCountForLong() {
        var out = new java.io.ByteArrayOutputStream();
        out.writeBytes(ftyp("iso5"));
        out.writeBytes(box("moov", mvhd(1000, 8000), trak(1, "vide", 640, 480), box("mvex", box("trex", zeros(4), u32(1), zeros(16)))));
        out.writeBytes(mdat(64));
        var runs = new java.io.ByteArrayOutputStream();
        runs.writeBytes(box("tfhd", u32(0x08), u32(1), u32(3_000)));
        for (int i = 0; i < 19_000; i++) runs.writeBytes(box("trun", u32(0), u32(1_000_000)));
        out.writeBytes(box("moof", box("mfhd", zeros(4), u32(1)), box("traf", runs.toByteArray())));
        byte[] attack = out.toByteArray();
        assertTimeoutPreemptively(java.time.Duration.ofSeconds(1), () -> assertInvalid(attack, "video/mp4", "a billion samples"));

        byte[] one = concat(ftyp("iso5"), box("moov", mvhd(1000, 8000), trak(1, "vide", 640, 480)), mdat(64),
                box("moof", box("mfhd", zeros(4), u32(1)), box("traf", box("tfhd", u32(0x08), u32(1), u32(3_000)),
                        box("trun", u32(0), u32(VideoSanitizer.MAX_SAMPLES + 1)))));
        assertInvalid(one, "video/mp4", "one run over the bound");
        assertEquals(31_000, VideoSanitizer.check(VideoSamples.fragmented(31), "video/mp4").durationMs(),
                "a real 31 s recording stays far below the bound");
    }

    @Test void aHugeDeclaredDurationIsRefusedWithoutOverflow() {
        byte[] video = concat(ftyp("isom"), box("moov", box("mvhd", u32(0x01000000), u64(0), u64(0), u32(1), u64(Long.MAX_VALUE / 2),
                zeros(80)), trak(1, "vide", 1280, 720)), mdat(10));
        assertInvalid(video, "video/mp4", "a duration whose milliseconds would overflow");
    }

    private static void assertInvalid(byte[] bytes, String type, String why) {
        var error = assertThrows(FileException.class, () -> VideoSanitizer.check(bytes, type), why);
        assertEquals(FileException.Code.INVALID_FILE, error.code(), why);
    }
}
