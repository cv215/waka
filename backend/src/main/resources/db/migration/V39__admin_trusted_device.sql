-- Founder, 4 December 2026: « faut me laisser connecté depuis mes appareils de confiance sur le compte admin ».
-- After a full sign-in (password or Google, then the authenticator code), an agent may trust this browser. The
-- browser keeps a random token in an HttpOnly cookie that the page cannot read; only a keyed hash is stored here.
-- Each use replaces the token (the previous hash is kept to detect a stolen copy used twice: the device then ends).
-- Unused for 30 days, or 90 days after the full sign-in, the device must sign in fully again.
CREATE TABLE admin_trusted_device (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    previous_token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    label VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    last_used_at DATETIME(6) NOT NULL,
    idle_expires_at DATETIME(6) NOT NULL,
    absolute_expires_at DATETIME(6) NOT NULL,
    ended_at DATETIME(6) NULL,
    end_reason VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_admin_trusted_token UNIQUE (gate_hash, token_hash),
    KEY ix_admin_trusted_previous (gate_hash, previous_token_hash),
    KEY ix_admin_trusted_account (gate_hash, account_id, ended_at),
    CONSTRAINT fk_admin_trusted_account FOREIGN KEY (gate_hash, account_id)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_admin_trusted_deadlines CHECK (idle_expires_at <= absolute_expires_at AND absolute_expires_at > created_at),
    CONSTRAINT ck_admin_trusted_end CHECK ((ended_at IS NULL) = (end_reason IS NULL))
) ENGINE=InnoDB;

-- A sign-in session reopened by a trusted device.
ALTER TABLE identity_session DROP CHECK ck_session_source;

ALTER TABLE identity_session ADD CONSTRAINT ck_session_source CHECK (
    (source_kind = 'PHONE' AND source_challenge_id IS NOT NULL AND source_proof_id IS NOT NULL)
    OR (source_kind IN ('GOOGLE', 'EMAIL', 'DEVICE') AND source_challenge_id IS NULL AND source_proof_id IS NULL));
