package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.MapsChoice;
import com.waka.geo.PlacesProvider;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.QuoteException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/** K44: prices and addresses without an account, never stored, limited per address and for the whole service. */
class PublicPreviewControllerTest {
    private static final String TRIP = "{\"passengerCount\":2,"
            + "\"origin\":{\"latitude\":3.848,\"longitude\":11.502},\"destination\":{\"latitude\":3.87,\"longitude\":11.52}}";
    private static final GeoPoint ORIGIN = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));

    @Test void withoutMapsOrPricesItFailsClosed() throws Exception {
        MockMvc mvc = mvc(null, null, wide(), wide(), new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC()));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isServiceUnavailable()).andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isServiceUnavailable());
    }

    @Test void bothPricesComeFromTheServerAndNothingCanBeOrderedWithThem() throws Exception {
        var quotes = mock(PersistentQuoteService.class);
        when(quotes.preview(eq(2), eq(ORIGIN), any())).thenReturn(new PersistentQuoteService.Preview(3120, 2, 1300L, 4300, "XAF", "launch-v1"));
        MockMvc mvc = mvc(null, quotes, wide(), wide(), new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC()));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.sharedXaf").value(1300)).andExpect(jsonPath("$.vipXaf").value(4300))
                .andExpect(jsonPath("$.distanceMetres").value(3120)).andExpect(jsonPath("$.quoteId").doesNotExist())
                .andExpect(jsonPath("$.origin").doesNotExist());
    }

    @Test void pricesFromTheClientAndLooseNumbersAreRefusedBeforeAnyMapsCall() throws Exception {
        var quotes = mock(PersistentQuoteService.class);
        MockMvc mvc = mvc(null, quotes, wide(), wide(), new PublicPreviewController.Ceiling(100, 100, Clock.systemUTC()));
        for (String body : new String[] {
                TRIP.replace("}}", "},\"sharedXaf\":100}"),
                TRIP.replace("\"passengerCount\":2", "\"passengerCount\":6"),
                TRIP.replace("\"passengerCount\":2", "\"passengerCount\":0"),
                TRIP.replace("\"passengerCount\":2", "\"passengerCount\":\"2\""),
                TRIP.replace("\"passengerCount\":2,", "\"mode\":\"vip\",\"passengerCount\":2,"),
                TRIP.replace("3.848", "3.8481234"),
                TRIP.replace("3.848", "3.848e0"),
                "{\"passengerCount\":1,\"origin\":{\"latitude\":3.848,\"longitude\":11.502}}",
                "[]" }) {
            mvc.perform(trip(body, "198.51.100.7")).andExpect(status().isBadRequest());
        }
        mvc.perform(post("/api/v1/public/quote-previews").contentType(MediaType.TEXT_PLAIN).content(TRIP))
                .andExpect(status().isUnsupportedMediaType());
        verifyNoInteractions(quotes);
    }

    @Test void outsideTheCityOrWithoutRoadTheAnswerSaysWhy() throws Exception {
        var quotes = mock(PersistentQuoteService.class);
        when(quotes.preview(anyInt(), any(), any())).thenThrow(new QuoteException(QuoteException.Code.OUTSIDE_SERVICE_AREA))
                .thenThrow(new QuoteException(QuoteException.Code.DISTANCE_OUT_OF_RANGE))
                .thenThrow(new QuoteException(QuoteException.Code.NO_ROUTE))
                .thenThrow(new QuoteException(QuoteException.Code.ROUTE_UNAVAILABLE));
        MockMvc mvc = mvc(null, quotes, wide(), wide(), new PublicPreviewController.Ceiling(100, 100, Clock.systemUTC()));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("OUTSIDE_SERVICE_AREA"));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isUnprocessableContent())
                .andExpect(jsonPath("$.code").value("DISTANCE_OUT_OF_RANGE"));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isUnprocessableContent()).andExpect(jsonPath("$.code").value("NO_ROUTE"));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isServiceUnavailable());
    }

    @Test void oneAddressCannotSpendTheMapsBudgetAndTheServiceHasItsOwnCeiling() throws Exception {
        var quotes = mock(PersistentQuoteService.class);
        when(quotes.preview(anyInt(), any(), any())).thenReturn(new PersistentQuoteService.Preview(3120, 2, 1300L, 4300, "XAF", "launch-v1"));
        var perAddress = new AddressLimiter(2, Duration.ofMinutes(15), 3, Duration.ofDays(1), Clock.systemUTC());
        MockMvc mvc = mvc(null, quotes, wide(), perAddress, new PublicPreviewController.Ceiling(3, 3, Clock.systemUTC()));
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
        mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isTooManyRequests());
        // A forged forwarding header from outside does not give a new address.
        mvc.perform(trip(TRIP, "198.51.100.7").header("X-Forwarded-For", "203.0.113.9")).andExpect(status().isTooManyRequests());
        mvc.perform(trip(TRIP, "203.0.113.20")).andExpect(status().isOk());
        mvc.perform(trip(TRIP, "192.0.2.44")).andExpect(status().isTooManyRequests()); // the service's ceiling of 3 is reached
        verify(quotes, times(3)).preview(anyInt(), any(), any());
    }

    @Test void addressSearchWorksWithoutAccountAndIsCounted() throws Exception {
        var places = mock(PlacesProvider.class);
        when(places.suggestions(eq("Poste centrale"), any(), isNull())).thenReturn(List.of(new PlacesProvider.Suggestion("pl-1", "Poste centrale", "Yaoundé")));
        var typing = new AddressLimiter(1, Duration.ofMinutes(15), 1, Duration.ofDays(1), Clock.systemUTC());
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("places", places);
        MockMvc mvc = mvc(beans, new PublicPreviewController.Limits(typing, wide(), new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC()),
                new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC())), PublicPreviewController.Limits.ours(Clock.systemUTC()));
        mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk())
                .andExpect(jsonPath("$[0].placeId").value("pl-1")).andExpect(jsonPath("$[0].mainText").value("Poste centrale"));
        mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
        mvc.perform(post("/api/v1/public/places/suggestions").with(from("198.51.100.8")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"query\":\"Poste\",\"sessionToken\":\"s\",\"key\":\"x\"}")).andExpect(status().isBadRequest());
        verify(places, times(1)).suggestions(any(), any(), any());
    }

    /** Founder, 11 December 2026: every city of Cameroon; the phone's point guides the search, never outside Cameroon. */
    @Test void addressSearchIsGuidedByThePhonePointInCameroonOnly() throws Exception {
        var places = mock(PlacesProvider.class);
        when(places.suggestions(any(), any(), any())).thenReturn(List.of());
        var typing = new AddressLimiter(5, Duration.ofMinutes(15), 5, Duration.ofDays(1), Clock.systemUTC());
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("places", places);
        MockMvc mvc = mvc(beans, new PublicPreviewController.Limits(typing, wide(), new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC()),
                new PublicPreviewController.Ceiling(10, 10, Clock.systemUTC())), PublicPreviewController.Limits.ours(Clock.systemUTC()));
        mvc.perform(near("Akwa", "4.0511,9.7679")).andExpect(status().isOk());
        verify(places).suggestions(eq("Akwa"), any(), eq(new com.waka.geo.GeoPoint(new java.math.BigDecimal("4.0511"), new java.math.BigDecimal("9.7679"))));
        // 20 December 2026: all of France may be opened by the founder, so a phone in Paris guides its search too.
        mvc.perform(near("Gare", "48.8566,2.3522")).andExpect(status().isOk());
        verify(places).suggestions(eq("Gare"), any(), eq(new com.waka.geo.GeoPoint(new java.math.BigDecimal("48.8566"), new java.math.BigDecimal("2.3522"))));
        mvc.perform(near("Manneken", "50.8503,4.3517")).andExpect(status().isOk());
        verify(places).suggestions(eq("Manneken"), any(), isNull()); // Bruxelles: never served, not used
        // 18 December 2026: the Nord in France is served, so a phone in Lille guides its search.
        mvc.perform(near("Grand Place", "50.6292,3.0573")).andExpect(status().isOk());
        verify(places).suggestions(eq("Grand Place"), any(), eq(new com.waka.geo.GeoPoint(new java.math.BigDecimal("50.6292"), new java.math.BigDecimal("3.0573"))));
        for (String bad : List.of("abc", "4.05", "4.0511;9.7679", "4.0511,9.7679,1", "91,9.7", "4.1234567,9.7")) {
            mvc.perform(near("Bonapriso", bad)).andExpect(status().isBadRequest());
        }
        verify(places, times(4)).suggestions(any(), any(), any());
    }

    private static org.springframework.test.web.servlet.RequestBuilder near(String query, String near) {
        return post("/api/v1/public/places/suggestions").with(from("198.51.100.30")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"query\":\"" + query + "\",\"sessionToken\":\"9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c\",\"near\":\"" + near + "\"}");
    }

    @Test void theServiceCeilingStartsAgainEachHourAndEachDay() {
        var clock = new MutableClock(Instant.parse("2026-12-05T10:59:00Z"));
        var ceiling = new PublicPreviewController.Ceiling(2, 3, clock);
        assertTrue(ceiling.allow());
        assertTrue(ceiling.allow());
        assertFalse(ceiling.allow(), "two per hour");
        clock.now = Instant.parse("2026-12-05T11:00:00Z");
        assertTrue(ceiling.allow());
        assertFalse(ceiling.allow(), "three per day");
        clock.now = Instant.parse("2026-12-06T00:00:00Z");
        assertTrue(ceiling.allow());
        assertThrows(IllegalArgumentException.class, () -> new PublicPreviewController.Ceiling(5, 4, clock));
    }

    // ---- K75 (audit of 21 December 2026): the numbers follow the passengers' map ----

    /** The numbers themselves, to the last one: today's while each call costs money, wide while our own services answer. */
    @Test void theNumbersOfEachMap() {
        var clock = new MutableClock(Instant.parse("2026-12-21T00:00:00Z"));
        numbers(PublicPreviewController.Limits.google(clock), clock, 40, 200, 20, 100, 600, 3_000, 100, 500);
        clock.now = Instant.parse("2026-12-25T00:00:00Z");
        numbers(PublicPreviewController.Limits.ours(clock), clock, 600, 10_000, 200, 3_000, 20_000, 200_000, 6_000, 60_000);
    }

    private static void numbers(PublicPreviewController.Limits limits, MutableClock clock, int typing, int typingDay, int choosing, int choosingDay,
            int suggestions, int suggestionsDay, int choices, int choicesDay) {
        var visitor = new org.springframework.mock.web.MockHttpServletRequest();
        visitor.setRemoteAddr("198.51.100.7");
        Instant start = clock.now;
        assertEquals(typing, taken(typing + 1, () -> limits.typing().allow(visitor)), "typing in a quarter of an hour");
        assertEquals(choosing, taken(choosing + 1, () -> limits.choosing().allow(visitor)), "choosing in a quarter of an hour");
        assertEquals(suggestions, taken(suggestions + 1, () -> limits.suggestions().allow()), "suggestions in an hour");
        assertEquals(choices, taken(choices + 1, () -> limits.choices().allow()), "choices in an hour");
        int typed = typing, chosen = choosing, suggested = suggestions, picked = choices;
        for (int quarter = 1; quarter < 96; quarter++) {
            clock.now = start.plus(Duration.ofMinutes(15L * quarter));
            typed += taken(typing, () -> limits.typing().allow(visitor));
            chosen += taken(choosing, () -> limits.choosing().allow(visitor));
            if (quarter % 4 == 0) {
                suggested += taken(suggestions, () -> limits.suggestions().allow());
                picked += taken(choices, () -> limits.choices().allow());
            }
        }
        assertEquals(List.of(typingDay, choosingDay, suggestionsDay, choicesDay), List.of(typed, chosen, suggested, picked), "in a day");
    }
    private static int taken(int times, java.util.function.BooleanSupplier one) {
        int taken = 0;
        for (int i = 0; i < times; i++) if (one.getAsBoolean()) taken++;
        return taken;
    }

    /** The founder's button at work: each request follows the choice of the moment, and each map keeps its own count. */
    @Test void theLimitsFollowThePassengersMapAtEachRequest() throws Exception {
        var trial = new Trial();
        trial.passengers(MapProvider.GOOGLE);
        for (int i = 0; i < 2; i++) trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk());
        trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
        trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
        trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isTooManyRequests());
        trial.mvc.perform(place("198.51.100.7")).andExpect(status().isTooManyRequests()); // a place chosen counts with the prices

        trial.passengers(MapProvider.OUIMOON);
        for (int i = 0; i < 6; i++) trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk());
        trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
        for (int i = 0; i < 2; i++) trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
        for (int i = 0; i < 2; i++) trial.mvc.perform(place("198.51.100.7")).andExpect(status().isOk());
        trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isTooManyRequests());

        // Back to Google: what was typed for free did not use Google's numbers, and what they had used is still used.
        trial.passengers(MapProvider.GOOGLE);
        trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
        trial.mvc.perform(suggest("Poste centrale", "203.0.113.20")).andExpect(status().isOk());
    }

    /** A screen that shows Google's map (« google » is believed while the drivers use it) searches Google's places: they cost money. */
    @Test void aScreenShowingGooglesMapKeepsGooglesNumbers() throws Exception {
        var trial = new Trial();
        trial.passengers(MapProvider.OUIMOON);
        MapScreen.showing(MapProvider.GOOGLE, () -> {
            try {
                for (int i = 0; i < 2; i++) trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk());
                trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
                trial.mvc.perform(place("198.51.100.7")).andExpect(status().isOk());
                trial.mvc.perform(place("198.51.100.7")).andExpect(status().isTooManyRequests());
                // The prices are measured for the passengers' map whatever the screen shows: our engine, free.
                for (int i = 0; i < 4; i++) trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
                return null;
            } catch (Exception failed) { throw new AssertionError(failed); }
        });
    }

    /** Without our engine, or without the maps' choice, the prices keep Google's numbers: Google would measure them. */
    @Test void withoutOurEngineThePricesKeepGooglesNumbers() throws Exception {
        for (MapProvider measuring : new MapProvider[] { MapProvider.GOOGLE, null }) {
            var trial = new Trial();
            trial.passengers(MapProvider.OUIMOON);
            when(trial.quotes.measuredBy()).thenReturn(measuring);
            trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isOk());
            trial.mvc.perform(trip(TRIP, "198.51.100.7")).andExpect(status().isTooManyRequests());
        }
        var beans = new DefaultListableBeanFactory();
        var places = mock(PlacesProvider.class);
        when(places.suggestions(any(), any(), any())).thenReturn(List.of());
        beans.registerSingleton("places", places);
        MockMvc mvc = mvc(beans, limits(2, 1, 100, Clock.systemUTC()), limits(6, 4, 100, Clock.systemUTC()));
        for (int i = 0; i < 2; i++) mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk());
        mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
    }

    /** Refused because the whole site has reached its hour: the visitor's own count is untouched (and no memory is used for it). */
    @Test void theSiteCeilingCountsNothingAgainstTheVisitor() throws Exception {
        var clock = new MutableClock(Instant.parse("2026-12-21T09:55:00Z"));
        var trial = new Trial(limits(2, 1, 1, clock), limits(2, 1, 1, clock));
        for (MapProvider map : new MapProvider[] { MapProvider.OUIMOON, MapProvider.GOOGLE }) {
            trial.passengers(map);
            trial.mvc.perform(suggest("Poste centrale", "203.0.113.20")).andExpect(status().isOk());
            for (int i = 0; i < 5; i++) trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isTooManyRequests());
            clock.now = clock.now.plus(Duration.ofMinutes(5)); // the next hour, inside the visitor's quarter of an hour
            trial.mvc.perform(suggest("Poste centrale", "198.51.100.7")).andExpect(status().isOk());
            clock.now = clock.now.plus(Duration.ofMinutes(55));
        }
    }

    /** {@code typing} suggestions and {@code choosing} choices per visitor and quarter of an hour, {@code site} an hour for everybody. */
    private static PublicPreviewController.Limits limits(int typing, int choosing, int site, Clock clock) {
        return new PublicPreviewController.Limits(new AddressLimiter(typing, Duration.ofMinutes(15), 1000, Duration.ofDays(1), clock),
                new AddressLimiter(choosing, Duration.ofMinutes(15), 1000, Duration.ofDays(1), clock),
                new PublicPreviewController.Ceiling(site, 1000, clock), new PublicPreviewController.Ceiling(site, 1000, clock));
    }

    /** The controller with its two sets of limits: 2 suggestions and 1 choice on Google, 6 and 4 on our map. */
    private static final class Trial {
        final PersistentQuoteService quotes = mock(PersistentQuoteService.class);
        final MapsChoice choice = mock(MapsChoice.class);
        final MockMvc mvc;
        Trial() throws Exception { this(limits(2, 1, 100, Clock.systemUTC()), limits(6, 4, 100, Clock.systemUTC())); }
        Trial(PublicPreviewController.Limits google, PublicPreviewController.Limits ours) throws Exception {
            var places = mock(PlacesProvider.class);
            when(places.suggestions(any(), any(), any())).thenReturn(List.of());
            when(places.location(any(), any())).thenReturn(ORIGIN);
            when(quotes.preview(anyInt(), any(), any())).thenReturn(new PersistentQuoteService.Preview(3120, 2, 1300L, 4300, "XAF", "launch-v1"));
            var beans = new DefaultListableBeanFactory();
            beans.registerSingleton("places", places);
            beans.registerSingleton("quotes", quotes);
            beans.registerSingleton("choice", choice);
            mvc = mvc(beans, google, ours);
        }
        void passengers(MapProvider map) {
            when(choice.of(MapsChoice.Audience.PASSENGERS)).thenReturn(map);
            when(choice.of(MapsChoice.Audience.DRIVERS)).thenReturn(MapProvider.GOOGLE);
            when(quotes.measuredBy()).thenReturn(map);
        }
    }

    private static MockHttpServletRequestBuilder place(String address) {
        return post("/api/v1/public/places/locations").with(from(address)).contentType(MediaType.APPLICATION_JSON)
                .content("{\"placeId\":\"pl-1\",\"sessionToken\":\"9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c\"}");
    }

    private static AddressLimiter wide() {
        return new AddressLimiter(1000, Duration.ofMinutes(15), 1000, Duration.ofDays(1), Clock.systemUTC());
    }

    private static MockMvc mvc(PlacesProvider places, PersistentQuoteService quotes, AddressLimiter typing, AddressLimiter choosing,
            PublicPreviewController.Ceiling ceiling) {
        var beans = new DefaultListableBeanFactory();
        if (places != null) beans.registerSingleton("places", places);
        if (quotes != null) beans.registerSingleton("quotes", quotes);
        return mvc(beans, new PublicPreviewController.Limits(typing, choosing, ceiling, ceiling), PublicPreviewController.Limits.ours(Clock.systemUTC()));
    }

    private static MockMvc mvc(DefaultListableBeanFactory beans, PublicPreviewController.Limits google, PublicPreviewController.Limits ours) {
        return MockMvcBuilders.standaloneSetup(new PublicPreviewController(beans.getBeanProvider(PlacesProvider.class),
                beans.getBeanProvider(PersistentQuoteService.class), beans.getBeanProvider(MapsChoice.class), google, ours))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    private static MockHttpServletRequestBuilder trip(String body, String address) {
        return post("/api/v1/public/quote-previews").with(from(address)).contentType(MediaType.APPLICATION_JSON).content(body);
    }

    private static MockHttpServletRequestBuilder suggest(String query, String address) {
        return post("/api/v1/public/places/suggestions").with(from(address)).contentType(MediaType.APPLICATION_JSON)
                .content("{\"query\":\"" + query + "\",\"sessionToken\":\"9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c\"}");
    }

    private static org.springframework.test.web.servlet.request.RequestPostProcessor from(String address) {
        return request -> { request.setRemoteAddr(address); return request; };
    }

    private static final class MutableClock extends Clock {
        Instant now;
        MutableClock(Instant now) { this.now = now; }
        @Override public ZoneOffset getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(java.time.ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    }
}
