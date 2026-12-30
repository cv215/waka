package com.waka.mobility.voyage;

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Optional;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Founder, 22 December 2026 (« élargis juste la liste des villes et fais leur calcul »): the places a voyage may stop at. */
class VoyagePlacesTest {
    private static VoyagePlaces of(String... lines) {
        return new VoyagePlaces(new ByteArrayInputStream((String.join("\n", lines) + "\n").getBytes(StandardCharsets.UTF_8)));
    }

    private static String row(String id, String name, String aliases, String region, double lat, double lng, int weight, String kind) {
        return String.join("\t", id, name, aliases, region, Double.toString(lat), Double.toString(lng), Integer.toString(weight), "osm", kind);
    }

    private final VoyagePlaces places = of(
            row("v1", "Edéa", "Edeja", "Littoral", 3.799, 10.126, 100, "ville"),
            row("v2", "Douala", "Duala", "Littoral", 4.043, 9.706, 100, "ville"),
            row("g1", "Edea Bas", "", "Littoral", 3.81, 10.14, 90, "village"),
            row("g2", "Nkolbisson", "", "Centre", 3.87, 11.45, 40, "village"),
            row("v3", "Yaoundé", "Jaunde", "Centre", 3.869, 11.521, 100, "ville"),
            row("e1", "École de Edéa", "", "Littoral", 3.80, 10.13, 30, "ecole"));

    @Test void searchFindsTownsBeforeVillages() {
        List<VoyagePlaces.Place> found = places.search("ede");
        assertEquals(List.of("v1", "g1"), found.stream().map(VoyagePlaces.Place::id).toList());
        assertTrue(found.getFirst().town());
        assertFalse(found.get(1).town());
    }

    @Test void searchIgnoresAccentsAndCase() {
        assertEquals("v1", places.search("ÉDÉ").getFirst().id());
        assertEquals("v3", places.search("jaun").getFirst().id(), "the other names count too");
    }

    @Test void villageKnowsNearestTown() {
        assertEquals("Yaoundé", places.byId("g2").orElseThrow().near());
        assertEquals("Edéa", places.byId("g1").orElseThrow().near());
        assertNull(places.byId("v1").orElseThrow().near(), "a town alone of its name needs no help");
    }

    @Test void namesakesWithin2KmAreOne() {
        var close = of(row("a", "Ndom", "", "Littoral", 4.500, 10.835, 50, "village"),
                row("b", "Ndom", "", "Littoral", 4.513, 10.835, 40, "village"),
                row("t", "Edéa", "", "Littoral", 3.8, 10.1, 100, "ville"));
        assertEquals(List.of("a"), close.search("ndom").stream().map(VoyagePlaces.Place::id).toList());
        var apart = of(row("a", "Ndom", "", "Littoral", 4.500, 10.835, 50, "village"),
                row("b", "Ndom", "", "Littoral", 4.545, 10.835, 40, "village"),
                row("t", "Edéa", "", "Littoral", 3.8, 10.1, 100, "ville"));
        assertEquals(2, apart.search("ndom").size());
    }

    @Test void namesakeTownsSayWhichOne() {
        var two = of(row("d1", "Dir", "", "Adamaoua", 6.311, 14.348, 88, "ville"),
                row("d2", "Dir", "", "Adamaoua", 6.328, 13.539, 86, "ville"),
                row("m", "Meiganga", "", "Adamaoua", 6.52, 14.29, 100, "ville"),
                row("n", "Ngaoundal", "", "Adamaoua", 6.47, 13.27, 100, "ville"));
        var found = two.search("dir");
        assertEquals(2, found.size());
        assertNotEquals(found.get(0).near(), found.get(1).near());
        assertNotNull(found.get(0).near());
    }

    @Test void shortOrLongQueryIsEmpty() {
        assertEquals(List.of(), places.search("e"));
        assertEquals(List.of(), places.search("e".repeat(101)));
        assertEquals(List.of(), places.search(null));
    }

    @Test void byIdFindsOnlyListedPlaces() {
        assertEquals(Optional.empty(), places.byId("nothing"));
        assertEquals(Optional.empty(), places.byId("v1' OR 1=1"));
        assertEquals(Optional.empty(), places.byId("e1"), "a school is not a stop");
        assertEquals(Optional.empty(), places.byId(null));
        assertEquals("Douala", places.byId("v2").orElseThrow().name());
    }

    @Test void atMostTenShown() {
        String[] many = new String[30];
        for (int i = 0; i < 30; i++) many[i] = row("x" + i, "Mbanga " + i, "", "Littoral", 4 + i * 0.1, 9.5, 50, "village");
        assertEquals(VoyagePlaces.SHOWN, of(many).search("mbanga").size());
    }

    /** Android trial, 22 December 2026: Douala read « près de Deido » because a village of the Littoral has its name. */
    @Test void aVillageOfTheSameNameLeavesTheTownAlone() {
        var list = of(row("t", "Douala", "", "Littoral", 4.043, 9.706, 100, "ville"),
                row("g", "Douala", "", "Littoral", 3.750, 9.949, 48, "village"),
                row("d", "Deido", "", "Littoral", 4.064, 9.715, 91, "ville"),
                row("e", "Edéa", "", "Littoral", 3.8, 10.13, 100, "ville"));
        assertNull(list.byId("t").orElseThrow().near(), "the town needs no help");
        assertNotNull(list.byId("g").orElseThrow().near(), "the village says where it is");
    }

    @Test void realListLoads() {
        VoyagePlaces real = VoyagePlaces.load();
        assertTrue(real.size() >= 20_000);
        assertTrue(real.search("yaounde").getFirst().town());
        assertEquals("Douala", real.search("douala").getFirst().name());
        assertNull(real.search("douala").getFirst().near(), "the town of Douala, without « près de »");
        assertEquals("Littoral", real.search("edea").getFirst().region());
    }
}
