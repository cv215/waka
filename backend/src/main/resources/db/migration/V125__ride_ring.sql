-- Founder, 30 December 2026 (« un client se rend compte qu'il a oublié un truc […] faire sonner le téléphone du chauffeur »):
-- each time a client made his driver's phone ring in the thirty minutes after their ride. Three per ride, two minutes
-- apart, all counted here. Who rang and when, nothing else; erased after 90 days with the ride's messages.
CREATE TABLE ride_ring (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    erase_after DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_ride_ring_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_ride_ring_ride FOREIGN KEY (gate_hash, reservation_id) REFERENCES ride_reservation(gate_hash, id),
    INDEX ix_ride_ring_ride (gate_hash, reservation_id, created_at),
    INDEX ix_ride_ring_erase (gate_hash, erase_after)
) ENGINE=InnoDB;
