package com.waka.identity.api;

import static org.mockito.Mockito.mock;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import com.waka.geo.GeoPoint;
import com.waka.geo.OwnPlacesProvider;
import com.waka.geo.PlacesProvider;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Duration;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

class MapPlacesControllerTest {
    private static final PlacesProvider OWN = new OwnPlacesProvider(new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502")));
    private static final String YAOUNDE = "/api/v1/public/map-places/14/8716/8015";

    private static MockMvc server(PlacesProvider provider, int limit) {
        var beans = new DefaultListableBeanFactory();
        if (provider != null) beans.registerSingleton("places", provider);
        return MockMvcBuilders.standaloneSetup(new MapPlacesController(beans.getBeanProvider(PlacesProvider.class),
                new AddressLimiter(limit, Duration.ofMinutes(15), limit, Duration.ofDays(1), Clock.systemUTC()))).build();
    }

    @Test void aSquareIsKeptByThePhoneForADay() throws Exception {
        server(OWN, 10).perform(get(YAOUNDE)).andExpect(status().isOk())
                .andExpect(content().contentType("application/x-protobuf"))
                .andExpect(header().string("Cache-Control", "max-age=86400, public"));
    }

    @Test void anEmptyOrImpossibleSquare() throws Exception {
        var server = server(OWN, 50);
        server.perform(get("/api/v1/public/map-places/14/8299/5636")).andExpect(status().isNoContent());
        for (String bad : new String[]{"3/1/1", "17/1/1", "14/99999/1", "14/-1/1", "14/1/1e3", "99/1/1", "14/9999999/1"}) {
            server.perform(get("/api/v1/public/map-places/" + bad)).andExpect(status().isNotFound());
        }
    }

    /** With the Nord of France our list sits behind the provider that asks Google there: its names still reach the map (bug found on the demo, 18 December 2026). */
    @Test void ourListBehindTheNordSearchStillWritesTheMap() throws Exception {
        var region = new com.waka.geo.RegionPlacesProvider(OWN, mock(PlacesProvider.class), com.waka.geo.ServedAreas.NORD);
        server(region, 10).perform(get(YAOUNDE)).andExpect(status().isOk()).andExpect(content().contentType("application/x-protobuf"));
    }

    /** Founder, 20 December 2026: the names of our map are written whatever map the founder chose, Google included. */
    @Test void mapPlacesAreServedWhateverTheChoice() throws Exception {
        var screen = new com.waka.geo.ScreenPlacesProvider(mock(PlacesProvider.class), OWN, (OwnPlacesProvider) OWN);
        server(screen, 10).perform(get(YAOUNDE)).andExpect(status().isOk()).andExpect(content().contentType("application/x-protobuf"));
    }

    /** Google's places never leave this way, and neither does anything when no search is set up. */
    @Test void onlyOurOwnList() throws Exception {
        server(mock(PlacesProvider.class), 10).perform(get(YAOUNDE)).andExpect(status().isNotFound());
        server(null, 10).perform(get(YAOUNDE)).andExpect(status().isNotFound());
    }

    @Test void oneAddressCannotAskWithoutEnd() throws Exception {
        var server = server(OWN, 2);
        server.perform(get(YAOUNDE)).andExpect(status().isOk());
        server.perform(get(YAOUNDE)).andExpect(status().isOk());
        server.perform(get(YAOUNDE)).andExpect(status().isTooManyRequests());
    }
}
