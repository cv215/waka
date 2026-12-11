-- Cost audit of 11 December 2026 (founder: « Réduire les appels »): the paid Google calls of each Douala day, by kind,
-- and the calls refused because the day's allowance was spent. Only counts: no point, query, account or identifier.
-- Read by the STATISTICS page of the administration.
CREATE TABLE maps_usage (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    day DATE NOT NULL,
    kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    calls INT NOT NULL,
    PRIMARY KEY (gate_hash, day, kind),
    CONSTRAINT ck_maps_usage_kind CHECK (kind IN ('place_suggest', 'place_details', 'place_refused',
        'route_quote', 'route_time', 'route_path', 'route_refused')),
    CONSTRAINT ck_maps_usage_calls CHECK (calls >= 1)
) ENGINE=InnoDB;
