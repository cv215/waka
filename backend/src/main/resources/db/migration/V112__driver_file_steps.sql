-- Founder, 25 December 2026: « diminue la longueur des document à remplir pour le chauffeur ou donnes moi juste la main mise
-- dessus ». What a driver gives BEFORE sending his file, separated by commas; everything else is asked after the sending.
-- Identity and licence always come before (the server adds them back). No row is inserted: without one, the short default
-- list serves. Nothing already received is touched, and what an approval needs does not change.
CREATE TABLE driver_file_step_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    before_items VARCHAR(600) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    updated_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT fk_driver_file_step_by FOREIGN KEY (gate_hash, updated_by) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;

-- Every change, kept with its author and the request's fingerprints (the same Idempotency-Key is one change).
CREATE TABLE driver_file_step_setting_change (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    before_items VARCHAR(600) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_driver_file_step_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_driver_file_step_change_by FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;
