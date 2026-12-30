-- Founder, 12 December 2026: the first name or nickname a client chooses for the driver, and nothing else of his name.
-- Encrypted like the profile name; erased with the account. No personal value is inserted by this migration.
CREATE TABLE identity_nickname (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    nickname_cipher VARBINARY(256) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    window_start DATETIME(6) NOT NULL,
    changes INT NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_nickname_account FOREIGN KEY (gate_hash, account_id)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_nickname_changes CHECK (changes BETWEEN 1 AND 1000)
) ENGINE=InnoDB;
