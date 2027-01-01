-- Founder, 31 December 2026 (« GPS du client s'il est au bon endroit et en plus on lui pose la question de s'il est bien
-- arrivé après 10min ca valide automatiquement »): the ten minutes now follow the client's phone, not the driver's.
-- arrival_client_near: 1 when the client's phone was at the arrival when the ride ended, 0 when it was elsewhere, NULL when
-- it was not known. arrival_client_distance_m: how far it was. arrival_client_at: when that phone said so. Only the distance
-- is kept, never the place. arrival_referred_at: when the server gave a ride nobody answered about to the assistance.
--
-- Founder, 1 January 2027 (« une alerte insistante est envoyé au client [...] une analyse se lance avec un message au chauffeur
-- pour lui dire ce qui se passe et que son argent arrive sous 1h max »): arrival_rings: how many times the question rang again
-- after the first one (NULL: a ride ended before this rule, whose client is not rung again). arrival_checked_at: when
-- the silence was looked into and the driver told. arrival_contacted_at, arrival_contacted_by: when the client was written to on
-- WhatsApp, by Ouimoon itself (auto) or by somebody of the team (team).
-- finish_near_at: when the driver, his client on board, came near the drop-off and was told to end the ride there.
-- finish_left_at: when he was asked whether he forgot to, having driven away from it.
ALTER TABLE ride_reservation
    ADD COLUMN arrival_client_near TINYINT NULL,
    ADD COLUMN arrival_client_distance_m INT NULL,
    ADD COLUMN arrival_client_at DATETIME(6) NULL,
    ADD COLUMN arrival_referred_at DATETIME(6) NULL,
    ADD COLUMN arrival_rings TINYINT NULL,
    ADD COLUMN arrival_checked_at DATETIME(6) NULL,
    ADD COLUMN arrival_contacted_at DATETIME(6) NULL,
    ADD COLUMN arrival_contacted_by VARCHAR(4) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN finish_near_at DATETIME(6) NULL,
    ADD COLUMN finish_left_at DATETIME(6) NULL,
    ADD CONSTRAINT ck_ride_arrival_client CHECK (
        (arrival_client_near IS NULL AND arrival_client_distance_m IS NULL AND arrival_client_at IS NULL)
        OR (arrival_client_near IN (0, 1) AND arrival_client_distance_m >= 0 AND arrival_client_distance_m IS NOT NULL
            AND arrival_client_at IS NOT NULL)),
    ADD CONSTRAINT ck_ride_arrival_referred CHECK (arrival_referred_at IS NULL OR arrival_asked_at IS NOT NULL),
    ADD CONSTRAINT ck_ride_arrival_rings CHECK (arrival_rings IS NULL OR (arrival_rings BETWEEN 0 AND 2 AND arrival_asked_at IS NOT NULL)),
    ADD CONSTRAINT ck_ride_arrival_checked CHECK (arrival_checked_at IS NULL OR arrival_rings IS NOT NULL),
    ADD CONSTRAINT ck_ride_arrival_contacted CHECK (
        (arrival_contacted_at IS NULL AND arrival_contacted_by IS NULL)
        OR (arrival_contacted_at IS NOT NULL AND arrival_contacted_by IN ('auto', 'team') AND arrival_checked_at IS NOT NULL)),
    ADD CONSTRAINT ck_ride_finish_left CHECK (finish_left_at IS NULL OR finish_near_at IS NOT NULL),
    ADD INDEX ix_ride_reservation_contacted (gate_hash, arrival_contacted_by, arrival_contacted_at);
