-- Founder, 19 December 2026 (« Les 4 corrections », after the audit before the opening): where each maps service's
-- allowance of the UTC day stands, so that a restart never gives a new allowance and the founder is told at 80 % and
-- when it is spent (STAFF notices MAPS_NEAR and MAPS_SPENT). Only counts: no point, query, account or identifier.
CREATE TABLE maps_allowance (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    day DATE NOT NULL,
    service VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    used INT NOT NULL,
    daily_limit INT NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, day, service),
    CONSTRAINT ck_maps_allowance_service CHECK (service IN ('mapbox_routes', 'google_routes', 'google_places')),
    CONSTRAINT ck_maps_allowance_used CHECK (used BETWEEN 0 AND 10000000),
    CONSTRAINT ck_maps_allowance_limit CHECK (daily_limit BETWEEN 1 AND 1000000)
) ENGINE=InnoDB;
