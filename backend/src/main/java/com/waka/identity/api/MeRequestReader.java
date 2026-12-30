package com.waka.identity.api;

import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Enumeration;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

/** Only a bearer token and its bound client context can select the account. */
final class MeRequestReader {
    private MeRequestReader() { }

    /** Whether the request asks for {@code only} (« heures=1 »): exactly that query, or none at all; no body either way. */
    static boolean asked(HttpServletRequest request, String only) throws IOException {
        String query = request.getQueryString();
        if (query != null && !query.equals(only)) throw LoginRequestReader.invalid();
        emptyGet(new jakarta.servlet.http.HttpServletRequestWrapper(request) {
            @Override public String getQueryString() { return null; }
        });
        return query != null;
    }
    /** Which of {@code allowed} the request asks for, each once and in any order; anything else is refused. */
    static java.util.Set<String> asked(HttpServletRequest request, java.util.Set<String> allowed) throws IOException {
        String query = request.getQueryString();
        var wanted = new java.util.HashSet<String>();
        if (query != null) for (String one : query.split("&", -1)) if (!allowed.contains(one) || !wanted.add(one)) throw LoginRequestReader.invalid();
        asked(request, query);
        return wanted;
    }
    static void emptyGet(HttpServletRequest request) throws IOException {
        Enumeration<String> encodings = request.getHeaders("Content-Encoding");
        if (encodings != null && encodings.hasMoreElements()) {
            String encoding = encodings.nextElement();
            if (encodings.hasMoreElements()) throw LoginRequestReader.invalid();
            if (!"identity".equalsIgnoreCase(encoding)) {
                throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
            }
        }
        LoginRequestReader.emptyBody(request);
    }

    static char[] bearer(HttpServletRequest request) {
        String value = one(request, "Authorization");
        if (!value.matches("Bearer [A-Za-z0-9_-]{43}")) throw unauthorized();
        return value.substring(7).toCharArray();
    }

    static String client(HttpServletRequest request) {
        String value = one(request, "X-Waka-Client-Instance");
        if (!value.matches("[A-Za-z0-9_-]{16,128}")) throw unauthorized();
        return value;
    }

    /** Founder, 20 December 2026: the map of the screen, exactly google or ouimoon, once; without it, our map (an older app). */
    static com.waka.geo.MapProvider mapScreen(HttpServletRequest request) {
        Enumeration<String> values = request.getHeaders("X-Ouimoon-Carte");
        if (values == null || !values.hasMoreElements()) return com.waka.geo.MapProvider.OUIMOON;
        String value = values.nextElement();
        if (values.hasMoreElements()) throw LoginRequestReader.invalid();
        try {
            return com.waka.geo.MapProvider.fromHeader(value);
        } catch (IllegalArgumentException unknown) {
            throw LoginRequestReader.invalid();
        }
    }

    private static String one(HttpServletRequest request, String name) {
        Enumeration<String> values = request.getHeaders(name);
        if (values == null || !values.hasMoreElements()) throw unauthorized();
        String value = values.nextElement();
        if (values.hasMoreElements()) throw LoginRequestReader.invalid();
        return value;
    }

    private static ResponseStatusException unauthorized() {
        return new ResponseStatusException(HttpStatus.UNAUTHORIZED);
    }
}
