package com.waka.mobility.ride;

import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.Polylines;
import com.waka.geo.RoutePathProvider.Tour;
import com.waka.mobility.ride.PersistentRideService.RideView;
import com.waka.mobility.ride.PersistentRideService.StopView;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/** Private, short-lived prefixes of the driver's tour. Only a line ever leaves the service. */
final class OnboardRoutes {
    record Section(Instant seenAt, MapProvider screen, List<StopView> through, String path) {
        @Override public String toString() { return "Section[REDACTED]"; }
    }

    private final Map<UUID, Section> byReservation = new ConcurrentHashMap<>();
    private volatile Instant sweepAt = Instant.EPOCH;

    /** Publish only after the driver has sent a real fix. A late routing response cannot replace a newer one. */
    List<UUID> publish(Instant at, List<StopView> stops, Tour road, Map<UUID, UUID> aboard) {
        if (!at.isBefore(sweepAt)) {
            sweepAt = at.plus(PersistentRideService.POSITION_FRESHNESS);
            Instant expired = at.minus(PersistentRideService.POSITION_FRESHNESS);
            byReservation.values().removeIf(section -> section.seenAt.isBefore(expired));
        }
        List<UUID> changed = new ArrayList<>();
        if (aboard.isEmpty()) return changed;
        List<GeoPoint> prefix = new ArrayList<>();
        for (int i = 0; i < stops.size(); i++) {
            // Stop boundaries are supplied by the routing engine. A later leg may cross this same
            // street again, so a nearest-point search would risk drawing past the passenger's stop.
            if (i < road.legs().size()) {
                List<GeoPoint> leg = road.legs().get(i);
                if (!leg.isEmpty()) prefix.addAll(prefix.isEmpty() ? leg : leg.subList(1, leg.size()));
            }
            StopView stop = stops.get(i);
            UUID passenger = aboard.get(stop.reservationId());
            if (passenger == null || !"dropoff".equals(stop.kind())) continue;
            String path = road.path() != null && road.legs().size() >= stops.size() && prefix.size() >= 2
                    ? Polylines.encode(prefix) : null;
            Section next = new Section(at, MapScreen.current(), List.copyOf(stops.subList(0, i + 1)), path);
            byReservation.compute(stop.reservationId(), (id, old) -> {
                if (old != null && old.seenAt.isAfter(at)) return old;
                if (old == null || old.screen != next.screen || !old.through.equals(next.through)
                        || !java.util.Objects.equals(old.path, next.path)) changed.add(passenger);
                return next;
            });
        }
        return changed;
    }

    /** The normal ride read authorizes the caller and checks the freshness of the car position. */
    Section forRide(RideView ride, Instant now) {
        if (!"client".equals(ride.viewerRole()) || !"boarded".equals(ride.state()) || ride.driverPosition() == null) return null;
        Section section = byReservation.get(ride.reservationId());
        // The position write precedes routing. During that short interval keep the last
        // authorized prefix for this ride instead of briefly drawing a different, direct road.
        // The same server clock is stored as UTC DATETIME(6) in driver_presence.
        if (section == null || ride.driverPositionAt() == null || section.seenAt.isAfter(ride.driverPositionAt())
                || section.seenAt.isBefore(now.minus(PersistentRideService.POSITION_FRESHNESS))) return null;
        return section.through.getLast().point().equals(ride.dropoff()) ? section : null;
    }
}
