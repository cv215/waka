-- Founder, 6 December 2026: a person films themself holding their national identity card, easy to read. The video is
-- required in a driver's file and optional for a client. Examiners (ADMISSION) accept or refuse it with a reason. The
-- encrypted content lives in the private directory, never in this table, Git or a public root; it is erased 30 days
-- after the decision (or at once when a newer video replaces one that was never examined). The decision, its date, its
-- reason and the examiner stay. Nothing is inserted here.
CREATE TABLE identity_video (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    current_marker TINYINT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    container VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    byte_size INT NOT NULL,
    duration_ms INT NOT NULL,
    width INT NOT NULL,
    height INT NOT NULL,
    consent_version VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    superseded_at DATETIME(6) NULL,
    decided_at DATETIME(6) NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NULL,
    decision_request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    decision_payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    erase_after DATETIME(6) NULL,
    content_erased_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_identity_video_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT uq_identity_video_decision UNIQUE (gate_hash, decision_request_mac),
    CONSTRAINT uq_identity_video_current UNIQUE (gate_hash, account_id, current_marker),
    CONSTRAINT fk_identity_video_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_identity_video_state CHECK (state IN ('received', 'accepted', 'refused')),
    CONSTRAINT ck_identity_video_container CHECK (container IN ('mp4', 'webm')),
    CONSTRAINT ck_identity_video_size CHECK (byte_size > 0 AND byte_size <= 10485760 AND duration_ms >= 0 AND duration_ms <= 31000
        AND width >= 0 AND height >= 0 AND width <= 8000 AND height <= 8000),
    CONSTRAINT ck_identity_video_current CHECK ((current_marker = 1 AND superseded_at IS NULL)
        OR (current_marker IS NULL AND superseded_at IS NOT NULL)),
    CONSTRAINT ck_identity_video_decision CHECK ((state = 'received' AND decided_at IS NULL AND decided_by IS NULL AND reason_code IS NULL)
        OR (state = 'accepted' AND decided_at IS NOT NULL AND decided_by IS NOT NULL AND reason_code IS NULL)
        OR (state = 'refused' AND decided_at IS NOT NULL AND decided_by IS NOT NULL AND reason_code IS NOT NULL)),
    INDEX ix_identity_video_queue (gate_hash, state, current_marker, created_at),
    INDEX ix_identity_video_account (gate_hash, account_id, created_at),
    INDEX ix_identity_video_erase (gate_hash, content_erased_at, erase_after)
) ENGINE=InnoDB;

-- Founder, 6 December 2026: active clients city by city. A city ride counts in the served city of its departure, known
-- when the quote is made (the points stay encrypted; only the city code is kept in clear). Every quote made so far was
-- in the only served city, Yaoundé.
ALTER TABLE quote ADD COLUMN city_code VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NULL;
UPDATE quote SET city_code = 'YAOUNDE' WHERE city_code IS NULL;
ALTER TABLE quote ADD CONSTRAINT ck_quote_city CHECK (city_code IS NULL OR city_code REGEXP '^[A-Z]{3,12}$');
