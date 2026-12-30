-- E6 (founder, 5 December 2026): the media library of the marketing, advertising, design and graphic posts, and the
-- indexes of the statistics page (aggregate counts per Douala day). No row is inserted by this migration.
--
-- The bytes live in the private encrypted storage (PrivateFileStore), never in a public folder; this table keeps only
-- what the library shows. A deleted file keeps its row without its bytes, so the daily limit of an agent and a repeated
-- Idempotency-Key still see it.
CREATE TABLE media_item (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    name VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    content_type VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    size_bytes INT NOT NULL,
    width INT NULL,
    height INT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    uploaded_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    uploaded_at DATETIME(6) NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    deleted_at DATETIME(6) NULL,
    deleted_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_media_item_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_media_item_uploader FOREIGN KEY (gate_hash, uploaded_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_media_item_type CHECK (content_type IN ('image/png', 'image/jpeg', 'application/pdf')),
    CONSTRAINT ck_media_item_size CHECK (size_bytes BETWEEN 1 AND 10485760),
    CONSTRAINT ck_media_item_dimensions CHECK (
        (content_type = 'application/pdf' AND width IS NULL AND height IS NULL)
        OR (content_type <> 'application/pdf' AND width BETWEEN 1 AND 8000 AND height BETWEEN 1 AND 8000
            AND width * height <= 25000000)),
    CONSTRAINT ck_media_item_name CHECK (CHAR_LENGTH(name) BETWEEN 1 AND 80),
    CONSTRAINT ck_media_item_deleted CHECK ((deleted_at IS NULL) = (deleted_by IS NULL)),
    INDEX ix_media_item_listing (gate_hash, deleted_at, uploaded_at),
    INDEX ix_media_item_uploader (gate_hash, uploaded_by, uploaded_at)
) ENGINE=InnoDB;

-- Statistics: one query per measure over a period, each reading only its range.
CREATE INDEX ix_identity_account_created ON identity_account (gate_hash, created_at);
CREATE INDEX ix_ride_reservation_ended ON ride_reservation (gate_hash, state, ended_at);
CREATE INDEX ix_voyage_reservation_boarded ON voyage_reservation (gate_hash, state, boarded_at);
CREATE INDEX ix_driver_application_submitted ON driver_application (gate_hash, submitted_at);
CREATE INDEX ix_admission_decision_action ON admission_decision (gate_hash, action, decided_at);
CREATE INDEX ix_referral_link_linked ON referral_link (gate_hash, linked_at);
CREATE INDEX ix_promotion_use_updated ON promotion_use (gate_hash, state, updated_at);
