-- Founder, 15 December 2026 (« Sonnerie + notification »): the client is told once, two minutes before the driver reaches
-- him. The moment is kept on the ride so that the driver's position, sent every few seconds, never repeats it.
ALTER TABLE ride_reservation ADD COLUMN near_alert_at DATETIME(6) NULL;
