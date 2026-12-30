-- Founder, 15 December 2026 (« Rappel, puis fin à 2 h », « Rembourser à 2 h »): a ride nobody ends is ended by the server.
-- code_reminder_at (« oui mais apres 5min »): when its driver was reminded of the client's code, once.
-- finish_reminder_at: when he was reminded to finish, once. closed_by_system: 1 when the server ended it (finished with the
-- driver paid, or cancelled with the client refunded), so that the record tells it from what the driver did himself.
ALTER TABLE ride_reservation
    ADD COLUMN code_reminder_at DATETIME(6) NULL,
    ADD COLUMN finish_reminder_at DATETIME(6) NULL,
    ADD COLUMN closed_by_system TINYINT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_ride_closed_by_system CHECK (closed_by_system = 0
        OR (closed_by_system = 1 AND state IN ('finished', 'cancelled_by_driver'))),
    -- The few rides in progress are found by themselves, whatever the number of rides already made.
    ADD INDEX ix_ride_reservation_state (gate_hash, state, hold_expires_at);
