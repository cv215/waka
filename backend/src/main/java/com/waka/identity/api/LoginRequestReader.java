package com.waka.identity.api;

import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.io.ByteArrayInputStream;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/** Bounded, strict login input. Never bind arbitrary DTO fields or accept secrets in URLs. */
final class LoginRequestReader {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_BODY = 1024;
    private LoginRequestReader() { }

    static Map<String, String> body(HttpServletRequest request, Set<String> expected) throws IOException {
        return body(request, expected, MAX_BODY, 128);
    }

    /** The same strict reading, where a few of the fields may be left out. */
    static Map<String, String> body(HttpServletRequest request, Set<String> expected, Set<String> optional) throws IOException {
        return body(request, expected, optional, MAX_BODY, 128);
    }

    /** A Google ID token is much longer than the other fields: its own bounds, the same strict reading. */
    static Map<String, String> googleBody(HttpServletRequest request, Set<String> expected) throws IOException {
        return body(request, expected, 8192, 4096);
    }

    /** A text of up to 500 characters (a withdrawal's reason, founder 13 December 2026), the same strict reading. */
    static Map<String, String> textBody(HttpServletRequest request, Set<String> expected) throws IOException {
        return body(request, expected, 4096, 1000);
    }

    /** Founder, 13 December 2026: an e-mail of the assistance mailbox, 10 000 characters of up to 4 bytes each. */
    static Map<String, String> mailBody(HttpServletRequest request, Set<String> expected) throws IOException {
        return body(request, expected, 65536, 20000);
    }

    /** K41: an address may have 254 characters and a password 128 characters of up to 4 bytes each. */
    static Map<String, String> emailBody(HttpServletRequest request, Set<String> expected) throws IOException {
        return body(request, expected, 2048, 520);
    }

    /** K81: a new address, and the proof that goes with it: the password or a Google ID token, whichever the account has. */
    static Map<String, String> proofBody(HttpServletRequest request) throws IOException {
        return body(request, Set.of("email"), Set.of("password", "idToken"), 8192, 4096);
    }

    /** K81: a Google account to link, and the password of the signed-in account when it has one. */
    static Map<String, String> linkBody(HttpServletRequest request) throws IOException {
        return body(request, Set.of("idToken"), Set.of("password"), 8192, 4096);
    }

    /** « Personnes » (founder, 21 December 2026): what is searched may be a whole address, 254 characters. */
    static Map<String, String> searchBody(HttpServletRequest request, Set<String> expected, Set<String> optional) throws IOException {
        return body(request, expected, optional, 2048, 254);
    }

    private static Map<String, String> body(HttpServletRequest request, Set<String> expected, int maxBody, int maxValue) throws IOException {
        return body(request, expected, Set.of(), maxBody, maxValue);
    }

    private static Map<String, String> body(HttpServletRequest request, Set<String> expected, Set<String> optional, int maxBody, int maxValue)
            throws IOException {
        requireNoQuery(request);
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw invalid();
        String charset = request.getCharacterEncoding();
        if (charset != null && !"UTF-8".equalsIgnoreCase(charset)) throw invalid();
        byte[] bytes = request.getInputStream().readNBytes(maxBody + 1);
        try {
            if (bytes.length > maxBody) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            Map<String, String> fields = new HashMap<>();
            var decoder = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT);
            try (var reader = new InputStreamReader(new ByteArrayInputStream(bytes), decoder);
                    JsonParser parser = JSON.createParser(reader)) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw invalid();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw invalid();
                    String name = parser.getString();
                    if (!(expected.contains(name) || optional.contains(name)) || fields.containsKey(name)
                            || parser.nextToken() != JsonToken.VALUE_STRING) throw invalid();
                    String value = parser.getString();
                    if (value.length() > maxValue) throw invalid();
                    fields.put(name, value);
                }
                if (!fields.keySet().containsAll(expected) || parser.nextToken() != null) throw invalid();
                return fields;
            } catch (JacksonException | IllegalArgumentException | IOException ignored) { throw invalid(); }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    static void emptyBody(HttpServletRequest request) throws IOException {
        requireNoQuery(request);
        if (request.getInputStream().read() != -1) throw invalid();
    }

    static UUID uuid(String value) {
        if (value == null || !value.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")) {
            throw invalid();
        }
        try { return UUID.fromString(value); }
        catch (IllegalArgumentException ignored) { throw invalid(); }
    }

    static UUID key(HttpServletRequest request) { return uuid(singleHeader(request, "Idempotency-Key")); }

    static String client(String value) {
        if (value == null || !value.matches("[A-Za-z0-9_-]{16,128}")) throw invalid();
        return value;
    }

    static String singleHeader(HttpServletRequest request, String name) {
        var headers = request.getHeaders(name);
        if (headers == null || !headers.hasMoreElements()) throw invalid();
        String value = headers.nextElement();
        if (headers.hasMoreElements()) throw invalid();
        return value;
    }

    static char[] bearer(HttpServletRequest request) {
        String header = singleHeader(request, "Authorization");
        if (!header.matches("Bearer [A-Za-z0-9_-]{43}")) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        }
        return header.substring(7).toCharArray();
    }

    private static void requireNoQuery(HttpServletRequest request) {
        if (request.getQueryString() != null) throw invalid();
    }

    static ResponseStatusException invalid() { return new ResponseStatusException(HttpStatus.BAD_REQUEST); }
}
