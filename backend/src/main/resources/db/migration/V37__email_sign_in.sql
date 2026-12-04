-- K41 (founder, 4 December 2026): an account opens with an e-mail address and a password, or with Google; no more
-- sign-in by number. The address is kept encrypted (to send codes) with a keyed lookup value; the password only as a
-- slow salted hash. The verified number column stays: it is now the withdrawal number, set with a code sent by e-mail.
ALTER TABLE identity_account
    ADD COLUMN email_lookup_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN email_cipher VARBINARY(600) NULL,
    ADD COLUMN email_key_id VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN email_verified_at DATETIME(6) NULL,
    ADD COLUMN password_hash VARCHAR(160) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN password_changed_at DATETIME(6) NULL,
    ADD CONSTRAINT uq_identity_email UNIQUE (email_lookup_mac);

ALTER TABLE identity_account DROP CHECK ck_identity_account_way;

ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_way CHECK (
    (phone_lookup_mac IS NOT NULL OR google_lookup_mac IS NOT NULL OR email_lookup_mac IS NOT NULL)
    AND ((phone_lookup_mac IS NULL) = (phone_verified_at IS NULL))
    AND ((google_lookup_mac IS NULL) = (google_linked_at IS NULL))
    AND ((email_lookup_mac IS NULL) = (email_verified_at IS NULL))
    AND ((email_lookup_mac IS NULL) = (email_cipher IS NULL))
    AND ((email_cipher IS NULL) = (email_key_id IS NULL))
    AND (password_hash IS NULL OR email_lookup_mac IS NOT NULL)
    AND ((password_hash IS NULL) = (password_changed_at IS NULL)));

ALTER TABLE identity_session DROP CHECK ck_session_source;

ALTER TABLE identity_session ADD CONSTRAINT ck_session_source CHECK (
    (source_kind = 'PHONE' AND source_challenge_id IS NOT NULL AND source_proof_id IS NOT NULL)
    OR (source_kind IN ('GOOGLE', 'EMAIL') AND source_challenge_id IS NULL AND source_proof_id IS NULL));

-- One row per code sent by e-mail: confirming an address (SIGNUP), choosing a new password (RESET), setting the
-- withdrawal number (PAYOUT). Only a keyed hash of the code is kept. A request for an address that cannot receive a
-- code (already used, or unknown for a reset) still gets a row, so that answers look the same.
CREATE TABLE identity_email_code (
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    purpose VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    email_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    context_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    code_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    pending_password VARCHAR(160) CHARACTER SET ascii COLLATE ascii_bin NULL,
    pending_email_cipher VARBINARY(600) NULL,
    pending_email_key_id VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    pending_phone_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    attempts INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL,
    expires_at DATETIME(6) NOT NULL,
    used_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    KEY ix_email_code_address (gate_hash, email_mac, created_at),
    CONSTRAINT ck_email_code_purpose CHECK (purpose IN ('SIGNUP', 'RESET', 'PAYOUT')),
    CONSTRAINT ck_email_code_attempts CHECK (attempts >= 0 AND attempts <= 10),
    CONSTRAINT ck_email_code_deadline CHECK (expires_at > created_at),
    CONSTRAINT ck_email_code_payout CHECK ((purpose = 'PAYOUT') = (pending_phone_mac IS NOT NULL)),
    CONSTRAINT ck_email_code_signup CHECK (purpose = 'SIGNUP' OR pending_password IS NULL),
    CONSTRAINT ck_email_code_pending CHECK ((pending_email_cipher IS NULL) = (pending_email_key_id IS NULL))
);

-- Failed password sign-ins per address (known or not), to slow down guessing: 10 in 15 minutes lock that address.
CREATE TABLE identity_password_failure (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    email_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    failed_at DATETIME(6) NOT NULL,
    KEY ix_password_failure (gate_hash, email_mac, failed_at)
);
