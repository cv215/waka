-- Founder's decision of 5 December 2026 (« Code envoyé au compte »): a deletion asked by e-mail, outside the app. A PRIVACY
-- agent types the address; Ouimoon sends a 6-digit code to it, or, when no account uses it, says so to that address only.
-- The person sends the code back and the agent types it: the account is then closed as from the app (K46). Only keyed
-- hashes of the address and of the code are kept, never the address; before the right code the agent learns nothing about
-- the address. Rows go at the erasure of the account; those never closed, a day after they expire.
ALTER TABLE account_deletion DROP CHECK ck_account_deletion_origin;
ALTER TABLE account_deletion ADD CONSTRAINT ck_account_deletion_origin CHECK (origin IN ('APP', 'PRIVACY', 'EMAIL'));

CREATE TABLE privacy_email_deletion (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    agent_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    email_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    code_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    attempts TINYINT NOT NULL,
    created_at DATETIME(6) NOT NULL,
    expires_at DATETIME(6) NOT NULL,
    verified_at DATETIME(6) NULL,
    closed_at DATETIME(6) NULL,
    privacy_request_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT fk_privacy_email_deletion_agent FOREIGN KEY (gate_hash, agent_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_privacy_email_deletion_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_privacy_email_deletion_request FOREIGN KEY (gate_hash, privacy_request_id) REFERENCES privacy_request(gate_hash, id),
    -- No account uses the address: no code exists, every code typed is wrong.
    CONSTRAINT ck_privacy_email_deletion_code CHECK ((account_id IS NULL) = (code_mac IS NULL)),
    CONSTRAINT ck_privacy_email_deletion_attempts CHECK (attempts BETWEEN 0 AND 20),
    CONSTRAINT ck_privacy_email_deletion_dates CHECK (expires_at > created_at AND (verified_at IS NULL OR verified_at >= created_at)),
    CONSTRAINT ck_privacy_email_deletion_closed CHECK ((closed_at IS NULL) = (privacy_request_id IS NULL)
        AND (closed_at IS NULL OR verified_at IS NOT NULL)),
    INDEX ix_privacy_email_deletion_agent (gate_hash, agent_account_id, created_at),
    INDEX ix_privacy_email_deletion_address (gate_hash, email_mac, created_at),
    INDEX ix_privacy_email_deletion_account (gate_hash, account_id)
) ENGINE=InnoDB;
