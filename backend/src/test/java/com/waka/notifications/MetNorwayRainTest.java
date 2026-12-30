package com.waka.notifications;

import com.waka.identity.admin.CameroonCities;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * « Moments de la ville », the rain (founder, 13 December 2026): MET Norway's terms kept (three hours between two
 * requests for a town, Expires respected, four decimals), only real forecasts, and any failure means no rain message.
 * The service is played by a stand-in: nothing leaves the machine.
 */
class MetNorwayRainTest {
    private static final Instant NOW = Instant.parse("2026-12-14T13:00:00Z");

    @Test void aTownIsAskedWithFourDecimalsAndNothingAboutAPerson() {
        URI address = MetNorwayRain.address(CameroonCities.city("DOUALA"));
        assertEquals("https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=4.0510&lon=9.7680", address.toString());
        assertEquals(List.of("lat", "lon"), List.of(address.getQuery().split("&")).stream().map(p -> p.split("=")[0]).toList());
    }

    @Test void hourlyRainOrSixHourlyRainWithinThreeHoursCountsAndLightOrLaterRainDoesNot() {
        byte[] body = forecast(NOW, new double[] { 0.0, 0.2, 0.6 }, 1.0);
        var spans = MetNorwayRain.parse(body);
        assertEquals(4, spans.size(), "three hours, then one six-hour span");
        assertTrue(MetNorwayRain.rainy(spans, NOW), "0.6 mm in the third hour");
        assertFalse(MetNorwayRain.rainy(MetNorwayRain.parse(forecast(NOW, new double[] { 0.1, 0.2, 0.4 }, 1.9)), NOW), "light rain only");
        assertFalse(MetNorwayRain.rainy(MetNorwayRain.parse(forecast(NOW.plus(Duration.ofHours(3)), new double[] { 3.0 }, 0)), NOW),
                "rain beginning in three hours is not « soon »");
        assertTrue(MetNorwayRain.rainy(MetNorwayRain.parse(forecast(NOW, new double[0], 2.0)), NOW), "2 mm over six hours");
        assertEquals(List.of(), MetNorwayRain.parse("{\"properties\":{}}".getBytes(StandardCharsets.UTF_8)));
        String broken = "{\"properties\":{\"timeseries\":[{\"time\":\"hier\",\"data\":{\"next_1_hours\":{\"details\":{\"precipitation_amount\":9}}}},"
                + "{\"time\":\"2026-12-14T13:00:00Z\",\"data\":{\"next_1_hours\":{\"details\":{\"precipitation_amount\":-4}}}},"
                + "{\"time\":\"2026-12-14T14:00:00Z\",\"data\":{\"next_1_hours\":{\"details\":{\"precipitation_amount\":\"beaucoup\"}}}}]}}";
        assertEquals(List.of(), MetNorwayRain.parse(broken.getBytes(StandardCharsets.UTF_8)), "unreadable parts are left out");
    }

    @Test void threeHoursAtLeastBetweenTwoRequestsExpiresRespectedAndTwelveHoursAtMost() {
        assertEquals(NOW.plus(Duration.ofHours(3)), MetNorwayRain.nextTry(null, NOW));
        assertEquals(NOW.plus(Duration.ofHours(3)), MetNorwayRain.nextTry("Mon, 14 Dec 2026 13:30:00 GMT", NOW), "an earlier Expires keeps the three hours");
        assertEquals(Instant.parse("2026-12-14T17:30:00Z"), MetNorwayRain.nextTry("Mon, 14 Dec 2026 17:30:00 GMT", NOW));
        assertEquals(NOW.plus(Duration.ofHours(12)), MetNorwayRain.nextTry("Tue, 15 Dec 2026 17:30:00 GMT", NOW));
        assertEquals(NOW.plus(Duration.ofHours(3)), MetNorwayRain.nextTry("demain", NOW));
    }

    @Test void theServiceIsAskedOncePerTownUntilTheAnswerExpiresAndWithIfModifiedSince() {
        List<String> asked = new ArrayList<>();
        List<String> since = new ArrayList<>();
        var rain = new MetNorwayRain((address, ifModifiedSince) -> {
            asked.add(address.toString());
            since.add(String.valueOf(ifModifiedSince));
            if (ifModifiedSince != null) return new MetNorwayRain.Answer(304, new byte[0], null, null);
            return new MetNorwayRain.Answer(200, forecast(NOW, new double[] { 1.2 }, 0), "Mon, 14 Dec 2026 12:55:00 GMT", null);
        });
        assertTrue(rain.rainSoon("DOUALA", NOW));
        assertTrue(rain.rainSoon("DOUALA", NOW.plus(Duration.ofMinutes(50))));
        assertEquals(1, asked.size(), "not again within three hours");
        assertFalse(rain.rainSoon("AUTRE", NOW), "only the towns of Ouimoon's list");
        assertFalse(rain.rainSoon("Rue de la Joie", NOW));
        assertEquals(1, asked.size());
        rain.rainSoon("DOUALA", NOW.plus(Duration.ofHours(3)));
        assertEquals(2, asked.size());
        assertEquals(List.of("null", "Mon, 14 Dec 2026 12:55:00 GMT"), since, "the second request says what it already has");
    }

    @Test void anyFailureMeansNoRainAndTooManyRequestsWaitsSixHours() {
        List<Instant> calls = new ArrayList<>();
        var answers = new ArrayList<MetNorwayRain.Answer>(List.of(new MetNorwayRain.Answer(429, new byte[0], null, null),
                new MetNorwayRain.Answer(500, new byte[0], null, null)));
        var rain = new MetNorwayRain((address, ifModifiedSince) -> {
            calls.add(Instant.now());
            if (answers.isEmpty()) throw new IOException("RESEAU");
            return answers.removeFirst();
        });
        assertFalse(rain.rainSoon("YAOUNDE", NOW), "429: no rain");
        assertFalse(rain.rainSoon("YAOUNDE", NOW.plus(Duration.ofHours(5))));
        assertEquals(1, calls.size(), "six hours of silence after « too many requests »");
        assertFalse(rain.rainSoon("YAOUNDE", NOW.plus(Duration.ofHours(6))), "500: no rain");
        assertEquals(2, calls.size());
        assertFalse(rain.rainSoon("YAOUNDE", NOW.plus(Duration.ofHours(6)).plus(Duration.ofMinutes(59))), "an hour after a failure");
        assertEquals(2, calls.size());
        assertFalse(rain.rainSoon("YAOUNDE", NOW.plus(Duration.ofHours(7))), "network down: no rain");
        assertEquals(3, calls.size());
        var big = new MetNorwayRain((address, ifModifiedSince) -> new MetNorwayRain.Answer(200, new byte[MetNorwayRain.MAX_BODY + 1], null, null));
        assertFalse(big.rainSoon("DOUALA", NOW), "an answer too large is refused");
        var garbage = new MetNorwayRain((address, ifModifiedSince) -> new MetNorwayRain.Answer(200, "<html>".getBytes(StandardCharsets.UTF_8), null, null));
        assertFalse(garbage.rainSoon("DOUALA", NOW));
    }

    @Test void theRealServiceIsNamedWithTheAppAndItsWebsiteOnly() {
        assertEquals("MetNorwayRain[REDACTED]", new MetNorwayRain("Ouimoon/1.0 https://ouimoon.com").toString());
    }

    /** A compact answer: hourly amounts from {@code start}, then one six-hour span. */
    private static byte[] forecast(Instant start, double[] hourly, double sixHours) {
        StringBuilder json = new StringBuilder("{\"type\":\"Feature\",\"properties\":{\"timeseries\":[");
        for (int i = 0; i < hourly.length; i++) {
            json.append(i == 0 ? "" : ",").append("{\"time\":\"").append(start.plus(Duration.ofHours(i)))
                    .append("\",\"data\":{\"instant\":{\"details\":{\"air_temperature\":27.1}},\"next_1_hours\":{\"details\":{\"precipitation_amount\":")
                    .append(hourly[i]).append("}}}}");
        }
        if (sixHours > 0 || hourly.length == 0) {
            json.append(hourly.length == 0 ? "" : ",").append("{\"time\":\"").append(start.plus(Duration.ofHours(hourly.length)))
                    .append("\",\"data\":{\"next_6_hours\":{\"details\":{\"precipitation_amount\":").append(sixHours).append("}}}}");
        }
        return json.append("]}}").toString().getBytes(StandardCharsets.UTF_8);
    }
}
