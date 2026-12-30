-- 18 December 2026, demo: a ride from Lille to Roubaix answered 503 at the search. With Mapbox's travel times (about 25 %
-- longer than Google's) the search keeps a driver up to 750 s away (PersistentRideService.MAX_PICKUP_SECONDS_MAPBOX), but
-- the base refused any proposal beyond 600 s (V23). The base now accepts what the server itself allows: at most 1 800 s,
-- the bound of PersistentRideService.pickupWithin. No row changes.
ALTER TABLE ride_proposal DROP CHECK ck_ride_proposal_pickup;
ALTER TABLE ride_proposal ADD CONSTRAINT ck_ride_proposal_pickup CHECK (pickup_seconds BETWEEN 0 AND 1800);
