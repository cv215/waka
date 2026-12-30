-- City ride boarding code: wrong codes are counted, and boarding locks after ten, as for voyages (security audit of 3 December 2026).
ALTER TABLE ride_reservation
    ADD COLUMN boarding_failures INT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_ride_boarding_failures CHECK (boarding_failures BETWEEN 0 AND 1000);
