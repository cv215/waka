-- K100 (founder, 26 December 2026): « demande le numero actuel de préférence le numero whatsapp actif pour une eventuel
-- relance ». Everyone gives it when the account is created; somebody who already had an account is invited to. Encrypted;
-- read by the founder and by those who examine the drivers' files, one at a time, each reading in the journal. Never
-- shown to a client nor to a driver, never used to sign in nor to pay. Gone at once when the account is closed.
CREATE TABLE contact_number (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    number_cipher VARBINARY(256) NOT NULL,
    whatsapp TINYINT NOT NULL,
    given_at DATETIME(6) NOT NULL,
    changed_on DATE NOT NULL,
    changes SMALLINT NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_contact_number_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_contact_number_whatsapp CHECK (whatsapp IN (0, 1)),
    CONSTRAINT ck_contact_number_changes CHECK (changes BETWEEN 1 AND 100)
) ENGINE=InnoDB;

-- « Oui, pour les nouveaux »: an account created from this moment on has to give one. Written once, here.
CREATE TABLE contact_number_rule (
    id TINYINT NOT NULL,
    since DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT ck_contact_number_rule CHECK (id = 1)
) ENGINE=InnoDB;
INSERT INTO contact_number_rule (id, since) VALUES (1, UTC_TIMESTAMP(6));

-- A number read, or a person's classified documents opened (K101), counts like a sheet opened: so many a day for an examiner,
-- the founder without a limit.
ALTER TABLE people_lookup
    DROP CHECK ck_people_lookup_kind,
    DROP CHECK ck_people_lookup_opened,
    ADD CONSTRAINT ck_people_lookup_kind CHECK (kind IN ('list', 'sheet', 'number', 'papers')),
    ADD CONSTRAINT ck_people_lookup_opened CHECK ((kind = 'list') = (opened_account_id IS NULL));
