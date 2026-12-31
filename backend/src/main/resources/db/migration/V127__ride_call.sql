-- Founder, 30 December 2026 (« est-ce qu'on peut mettre l'appel dans le chat […] sans avoir à payer quoi que ce soit? »), built on
-- 31 December (« Oui, construis-le »): a voice call over the internet between a ride's client and its driver. What is kept:
-- who called, when, how it ended and how long it lasted. Never the voice, never what the two phones say to each other to
-- connect, never an address. Erased after 90 days with the ride's messages.
CREATE TABLE ride_call (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    caller_role VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    answered_at DATETIME(6) NULL,
    ended_at DATETIME(6) NULL,
    outcome VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NULL,
    erase_after DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_ride_call_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_ride_call_ride FOREIGN KEY (gate_hash, reservation_id) REFERENCES ride_reservation(gate_hash, id),
    CONSTRAINT ck_ride_call_role CHECK (caller_role IN ('client', 'driver')),
    CONSTRAINT ck_ride_call_outcome CHECK (outcome IS NULL OR outcome IN ('cancelled', 'declined', 'missed', 'hung_up', 'time_over', 'lost')),
    CONSTRAINT ck_ride_call_end CHECK ((ended_at IS NULL) = (outcome IS NULL)),
    INDEX ix_ride_call_ride (gate_hash, reservation_id, created_at),
    INDEX ix_ride_call_erase (gate_hash, erase_after)
) ENGINE=InnoDB;
