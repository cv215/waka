-- Founder, 16 December 2026 (« Demander au client »): a ride its driver ends more than 500 m from the arrival keeps its
-- money until the client has answered « Es-tu bien arrivé ? ».
-- arrival_asked_at: when the question was asked (the ride's end), NULL when it was not. arrival_distance_m: how far the
-- driver's phone was from the arrival, NULL when its position was not known. arrival_answer: the client's answer, once.
-- arrival_held: 1 while the ride's money waits in its hold, NULL as soon as it is shared out (an index finds the few waiting).
ALTER TABLE ride_reservation
    ADD COLUMN arrival_asked_at DATETIME(6) NULL,
    ADD COLUMN arrival_distance_m INT NULL,
    ADD COLUMN arrival_answer VARCHAR(3) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN arrival_answered_at DATETIME(6) NULL,
    ADD COLUMN arrival_held TINYINT NULL,
    ADD CONSTRAINT ck_ride_arrival_asked CHECK (arrival_asked_at IS NOT NULL
        OR (arrival_distance_m IS NULL AND arrival_answer IS NULL AND arrival_held IS NULL)),
    ADD CONSTRAINT ck_ride_arrival_distance CHECK (arrival_distance_m >= 0),
    ADD CONSTRAINT ck_ride_arrival_answer CHECK ((arrival_answer IS NULL AND arrival_answered_at IS NULL)
        OR (arrival_answer IN ('yes', 'no') AND arrival_answered_at IS NOT NULL)),
    ADD CONSTRAINT ck_ride_arrival_held CHECK (arrival_held IS NULL
        OR (arrival_held = 1 AND state = 'finished' AND dispute_until IS NOT NULL)),
    ADD INDEX ix_ride_reservation_arrival (gate_hash, arrival_held, dispute_until);
