-- Founder, 11 December 2026: « ajoute un onglet qui fasse classer le véhicule par le chauffeur lui-même, un système à 3
-- niveaux simple et efficace, et nous le validons ou pas dans l'administration selon sa véracité ». The condition of the
-- car: 1 Correct, 2 Bon, 3 Excellent. Only the validated level is shown, to the client of a ride; it changes nothing in
-- prices, commissions, assignment or access.
--
-- One row per declaration. At most one is 'pending' per account (pending_marker); the level the client sees is the latest
-- 'validated' one whose vehicle_key is the driver's current car (the car the agent saw on the file's photos). A new
-- declaration replaces the pending one ('replaced'); the rows of the last 24 hours give the daily limit. No free text.
CREATE TABLE vehicle_condition (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    level TINYINT NOT NULL,
    state VARCHAR(9) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pending_marker TINYINT NULL,
    declared_at DATETIME(6) NOT NULL,
    replaced_at DATETIME(6) NULL,
    decided_at DATETIME(6) NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason_code VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NULL,
    decision_key CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    vehicle_key CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_vehicle_condition_pending UNIQUE (gate_hash, account_id, pending_marker),
    CONSTRAINT uq_vehicle_condition_decision UNIQUE (gate_hash, decision_key),
    CONSTRAINT fk_vehicle_condition_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_vehicle_condition_level CHECK (level BETWEEN 1 AND 3),
    CONSTRAINT ck_vehicle_condition_reason CHECK (reason_code IS NULL OR reason_code IN ('LEVEL_TOO_HIGH', 'PHOTOS_UNCLEAR', 'VEHICLE_MISMATCH')),
    CONSTRAINT ck_vehicle_condition_state CHECK (
        (state = 'pending' AND pending_marker = 1 AND replaced_at IS NULL AND decided_at IS NULL AND decided_by IS NULL
            AND reason_code IS NULL AND decision_key IS NULL AND vehicle_key IS NULL)
        OR (state = 'replaced' AND pending_marker IS NULL AND replaced_at IS NOT NULL AND decided_at IS NULL AND decided_by IS NULL
            AND reason_code IS NULL AND decision_key IS NULL AND vehicle_key IS NULL)
        OR (state = 'validated' AND pending_marker IS NULL AND replaced_at IS NULL AND decided_at IS NOT NULL AND decided_by IS NOT NULL
            AND reason_code IS NULL AND decision_key IS NOT NULL AND vehicle_key IS NOT NULL)
        OR (state = 'refused' AND pending_marker IS NULL AND replaced_at IS NULL AND decided_at IS NOT NULL AND decided_by IS NOT NULL
            AND reason_code IS NOT NULL AND decision_key IS NOT NULL AND vehicle_key IS NULL)),
    CONSTRAINT ck_vehicle_condition_times CHECK ((decided_at IS NULL OR decided_at >= declared_at)
        AND (replaced_at IS NULL OR replaced_at >= declared_at)),
    INDEX ix_vehicle_condition_queue (gate_hash, state, declared_at),
    INDEX ix_vehicle_condition_account (gate_hash, account_id, state, decided_at),
    INDEX ix_vehicle_condition_limit (gate_hash, account_id, declared_at)
) ENGINE=InnoDB;
