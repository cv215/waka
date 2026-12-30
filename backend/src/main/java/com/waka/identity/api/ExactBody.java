package com.waka.identity.api;

import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/** One flat JSON object with exactly the fields asked for, each once and of its type; 400 for anything else, 413 beyond the size. */
final class ExactBody {
    enum Type { TEXT, TEXT_OR_NULL, NUMBER, BOOLEAN }
    private static final JsonFactory JSON = new JsonFactory();
    private final Map<String, Object> values;
    private ExactBody(Map<String, Object> values) { this.values = values; }

    static ExactBody read(HttpServletRequest request, int limit, Map<String, Type> fields) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(limit + 1);
        if (bytes.length > limit) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
        Map<String, Object> values = new HashMap<>();
        try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
            if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
            while (parser.nextToken() != JsonToken.END_OBJECT) {
                if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                String name = parser.getString();
                Type type = fields.get(name);
                JsonToken value = parser.nextToken();
                if (type == null || values.containsKey(name)) throw LoginRequestReader.invalid();
                values.put(name, switch (type) {
                    case BOOLEAN -> {
                        if (value != JsonToken.VALUE_TRUE && value != JsonToken.VALUE_FALSE) throw LoginRequestReader.invalid();
                        yield value == JsonToken.VALUE_TRUE;
                    }
                    case NUMBER -> {
                        // Whole numbers of nine digits at most, as written: neither 1.5, nor 1e3, nor « 12 ».
                        if (value != JsonToken.VALUE_NUMBER_INT || !parser.getString().matches("-?[0-9]{1,9}")) throw LoginRequestReader.invalid();
                        yield Integer.parseInt(parser.getString());
                    }
                    case TEXT, TEXT_OR_NULL -> {
                        if (value == JsonToken.VALUE_NULL && type == Type.TEXT_OR_NULL) yield null;
                        if (value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                        yield parser.getString();
                    }
                });
            }
            if (values.size() != fields.size() || parser.nextToken() != null) throw LoginRequestReader.invalid();
            return new ExactBody(values);
        } catch (JacksonException | IllegalArgumentException hidden) {
            throw LoginRequestReader.invalid();
        }
    }

    String text(String name) { return (String) values.get(name); }
    int number(String name) { return (Integer) values.get(name); }
    boolean flag(String name) { return (Boolean) values.get(name); }
    @Override public String toString() { return "ExactBody[REDACTED]"; }
}
