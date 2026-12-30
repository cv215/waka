-- Founder, 16 December 2026: « Le chauffeur validé envoie les pièces manquantes depuis son dossier, un examinateur les
-- regarde, et il continue de rouler pendant ce temps. »
--
-- One row per piece (document or vehicle photo) to examine once the driver is approved: the queue of the examiners
-- (waiting_marker = 1) and the record of their decision. The file itself stays in driver_document or vehicle_photo.
-- 'closed': the piece no longer waits here, because another one replaced it or a whole file was decided.
-- The decision of the file (admission_decision) is never touched: what it did without keeps its trace.
-- No free text, no name, no plate. No row is inserted by this migration.
CREATE TABLE driver_piece_review (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    application_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    piece_code VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    document_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    photo_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    state VARCHAR(10) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    waiting_marker TINYINT NULL,
    sent_at DATETIME(6) NOT NULL,
    closed_at DATETIME(6) NULL,
    decided_at DATETIME(6) NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NULL,
    decision_key CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    -- A piece waits once at most, and a request decides one piece only.
    CONSTRAINT uq_driver_piece_review_document UNIQUE (gate_hash, document_id, waiting_marker),
    CONSTRAINT uq_driver_piece_review_photo UNIQUE (gate_hash, photo_id, waiting_marker),
    CONSTRAINT uq_driver_piece_review_decision UNIQUE (gate_hash, decision_key),
    CONSTRAINT fk_driver_piece_review_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_driver_piece_review_application FOREIGN KEY (gate_hash, application_id) REFERENCES driver_application(gate_hash, id),
    CONSTRAINT fk_driver_piece_review_document FOREIGN KEY (gate_hash, document_id) REFERENCES driver_document(gate_hash, id),
    CONSTRAINT fk_driver_piece_review_photo FOREIGN KEY (gate_hash, photo_id) REFERENCES vehicle_photo(gate_hash, id),
    CONSTRAINT ck_driver_piece_review_piece CHECK ((document_id IS NULL) <> (photo_id IS NULL)),
    CONSTRAINT ck_driver_piece_review_state CHECK (
        (state = 'waiting' AND waiting_marker = 1 AND closed_at IS NULL AND decided_at IS NULL AND decided_by IS NULL
            AND reason_code IS NULL AND decision_key IS NULL)
        OR (state = 'closed' AND waiting_marker IS NULL AND closed_at IS NOT NULL AND decided_at IS NULL AND decided_by IS NULL
            AND reason_code IS NULL AND decision_key IS NULL)
        OR (state = 'accepted' AND waiting_marker IS NULL AND closed_at IS NULL AND decided_at IS NOT NULL AND decided_by IS NOT NULL
            AND reason_code IS NULL AND decision_key IS NOT NULL)
        OR (state = 'to_correct' AND waiting_marker IS NULL AND closed_at IS NULL AND decided_at IS NOT NULL AND decided_by IS NOT NULL
            AND reason_code IS NOT NULL AND decision_key IS NOT NULL)),
    INDEX ix_driver_piece_review_queue (gate_hash, waiting_marker, sent_at, id),
    INDEX ix_driver_piece_review_account (gate_hash, account_id, waiting_marker)
) ENGINE=InnoDB;
