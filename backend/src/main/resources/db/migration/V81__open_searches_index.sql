-- Founder, 15 December 2026 (« ouvre plusieurs caisses du coup, pour gérer plus de monde »): the searches in progress,
-- read every few seconds by the drivers with a direction, are found by themselves. Without this index each reading went
-- through every search ever made, so the server slowed down a little more with each ride. No row is changed.
CREATE INDEX ix_ride_search_open ON ride_search (gate_hash, state, expires_at);
