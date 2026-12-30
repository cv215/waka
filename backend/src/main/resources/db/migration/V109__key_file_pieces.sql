-- Founder, 24 December 2026: « permet aux admin de definir les pieces les plus importante de facon libre dans l'admin ».
-- The pieces the daily reminder of a driver file names first, in order, separated by commas (empty: none is named). It
-- changes the reminder's words only, never what a file needs. No row is inserted: without one, the default list serves.
CREATE TABLE key_file_piece_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pieces VARCHAR(400) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    updated_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT fk_key_file_piece_by FOREIGN KEY (gate_hash, updated_by) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;

-- Every change, kept with its author and the request's fingerprints (the same Idempotency-Key is one change).
CREATE TABLE key_file_piece_setting_change (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pieces VARCHAR(400) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_key_file_piece_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_key_file_piece_change_by FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;
