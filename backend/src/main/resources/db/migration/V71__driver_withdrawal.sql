-- Founder, 13 December 2026: the queue stays shared; an examiner never removes an approved driver alone. He asks, with
-- a reason; the chief examiner, the deputy or the super administrator accepts or refuses it, never the one who asked.
-- Accepted, the driver's files are closed as 'withdrawn': nothing is deleted (pieces, photos, decisions, rides and money
-- stay), he receives no more rides, and he may send a new file, examined again.
ALTER TABLE driver_application
    DROP CHECK ck_driver_application_state,
    DROP CHECK ck_driver_application_open_state,
    DROP CHECK ck_driver_application_submitted;

ALTER TABLE driver_application
    ADD CONSTRAINT ck_driver_application_state
        CHECK (state IN ('draft','submitted','correction_requested','refused','approved','replaced','withdrawn')),
    ADD CONSTRAINT ck_driver_application_open_state
        CHECK ((state IN ('refused','replaced','withdrawn')) = (open_marker IS NULL AND serving_marker IS NULL)),
    -- A change of situation still in draft when the driver is withdrawn is closed with him, never sent.
    ADD CONSTRAINT ck_driver_application_submitted
        CHECK (state IN ('draft','withdrawn') OR submitted_at IS NOT NULL),
    -- More than a million files (founder, 13 December 2026): the queue and the list of approved drivers are read page
    -- by page along this index, never by counting or sorting the whole table.
    ADD INDEX ix_driver_application_queue (gate_hash, state, submitted_at, id);

CREATE TABLE driver_withdrawal (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    driver_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    application_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    requested_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reason_code VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    details_cipher VARBINARY(2304) NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    requested_at DATETIME(6) NOT NULL,
    state VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pending_marker TINYINT NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    decided_at DATETIME(6) NULL,
    decision_reason VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_driver_withdrawal_request UNIQUE (gate_hash, request_mac),
    -- One request waiting per driver at a time.
    CONSTRAINT uq_driver_withdrawal_pending UNIQUE (gate_hash, driver_account_id, pending_marker),
    CONSTRAINT fk_driver_withdrawal_application FOREIGN KEY (gate_hash, application_id)
        REFERENCES driver_application(gate_hash, id),
    CONSTRAINT fk_driver_withdrawal_driver FOREIGN KEY (gate_hash, driver_account_id)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_driver_withdrawal_requester FOREIGN KEY (gate_hash, requested_by)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_driver_withdrawal_decider FOREIGN KEY (gate_hash, decided_by)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_driver_withdrawal_state CHECK (state IN ('pending','accepted','refused')),
    CONSTRAINT ck_driver_withdrawal_marker CHECK (pending_marker IS NULL OR pending_marker = 1),
    CONSTRAINT ck_driver_withdrawal_pending CHECK ((state = 'pending') = (pending_marker IS NOT NULL)),
    CONSTRAINT ck_driver_withdrawal_decided
        CHECK ((state = 'pending') = (decided_by IS NULL AND decided_at IS NULL AND decision_reason IS NULL)),
    CONSTRAINT ck_driver_withdrawal_refusal CHECK ((state = 'refused') = (decision_reason IS NOT NULL)),
    CONSTRAINT ck_driver_withdrawal_not_self CHECK (requested_by <> driver_account_id),
    CONSTRAINT ck_driver_withdrawal_four_eyes CHECK (decided_by IS NULL OR (decided_by <> requested_by AND decided_by <> driver_account_id)),
    CONSTRAINT ck_driver_withdrawal_dates CHECK (decided_at IS NULL OR decided_at >= requested_at),
    CONSTRAINT ck_driver_withdrawal_reason CHECK (reason_code IN ('FAUX_DOCUMENTS','CONDUITE_DANGEREUSE','PLAINTES_REPETEES',
        'COMPORTEMENT_INACCEPTABLE','VEHICULE_NON_CONFORME','PAIEMENT_HORS_APPLI','DEMANDE_DU_CHAUFFEUR','AUTRE')),
    CONSTRAINT ck_driver_withdrawal_refusal_reason CHECK (decision_reason IS NULL OR decision_reason IN
        ('MOTIF_INSUFFISANT','AVERTISSEMENT_SUFFIT','ERREUR_DE_CHAUFFEUR','AUTRE')),
    INDEX ix_driver_withdrawal_state (gate_hash, state, requested_at, id),
    INDEX ix_driver_withdrawal_driver (gate_hash, driver_account_id, requested_at)
) ENGINE=InnoDB;
