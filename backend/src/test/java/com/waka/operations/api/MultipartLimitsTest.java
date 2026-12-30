package com.waka.operations.api;

import java.io.InputStream;
import java.util.Properties;
import org.junit.jupiter.api.Test;
import org.springframework.util.unit.DataSize;
import static org.junit.jupiter.api.Assertions.*;

/**
 * 6 December 2026: the media library sends files of up to 10 MiB, where Spring refuses anything above 1 MB by default.
 * The limits sit in the properties shared by every profile (production and test included).
 */
class MultipartLimitsTest {
    @Test void aFileOfTenMebibytesFitsAndTheWholeRequestALittleMore() throws Exception {
        var properties = new Properties();
        try (InputStream in = MultipartLimitsTest.class.getResourceAsStream("/application.properties")) {
            assertNotNull(in);
            properties.load(in);
        }
        DataSize file = DataSize.parse(properties.getProperty("spring.servlet.multipart.max-file-size"));
        DataSize request = DataSize.parse(properties.getProperty("spring.servlet.multipart.max-request-size"));
        assertEquals(10_485_760L, file.toBytes(), "10 MiB per file, exactly");
        assertTrue(request.toBytes() > file.toBytes() && request.toBytes() <= 12_000_000L,
                "a little more for the whole request, within what the HTTPS front end accepts (12 MB)");
        for (String profile : new String[] { "/application-prod.properties", "/application-test.properties" }) {
            var overrides = new Properties();
            try (InputStream in = MultipartLimitsTest.class.getResourceAsStream(profile)) { overrides.load(in); }
            assertNull(overrides.getProperty("spring.servlet.multipart.max-file-size"), profile + " keeps the shared limit");
        }
    }
}
