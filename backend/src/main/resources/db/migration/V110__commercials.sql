-- Founder, 24 December 2026: « maintenant que tu le dis il faut que pendant la premiere ouverture après la création du compte
-- [...] un onglet qui demande comment ils ont entendu parlé de ouimoon et leur donnes un endroit ou mettre le code de son
-- parrain », and which commercial signed up which driver. Apart from the referral: no money follows from any of these rows.

-- A commercial signs drivers up in the street. Not an account: a name (encrypted), a town and a code to pass on.
CREATE TABLE commercial (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    name_cipher VARBINARY(512) NOT NULL,
    city VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    code CHAR(6) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    active TINYINT NOT NULL,
    created_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_commercial_code UNIQUE (gate_hash, code),
    CONSTRAINT fk_commercial_author FOREIGN KEY (gate_hash, created_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_commercial_code CHECK (code REGEXP '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$'),
    CONSTRAINT ck_commercial_city CHECK (city IN ('YAOUNDE','DOUALA','OTHER')),
    CONSTRAINT ck_commercial_active CHECK (active IN (0, 1))
) ENGINE=InnoDB;

-- One commercial per account, once, before the driver's file is first sent. sent_at: that first sending, never moved after.
CREATE TABLE commercial_link (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    commercial_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    linked_at DATETIME(6) NOT NULL,
    sent_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_commercial_link_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_commercial_link_commercial FOREIGN KEY (gate_hash, commercial_id) REFERENCES commercial(gate_hash, id),
    CONSTRAINT ck_commercial_link_sent CHECK (sent_at IS NULL OR sent_at >= linked_at),
    INDEX ix_commercial_link_commercial (gate_hash, commercial_id, linked_at)
) ENGINE=InnoDB;

-- « Comment as-tu connu Ouimoon ? »: one answer per account, the first one; SKIPPED when the person passed.
CREATE TABLE account_welcome (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    source VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    answered_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_account_welcome_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_account_welcome_source CHECK (source IN ('COMMERCIAL','FRIEND','DRIVER','FLYER','SOCIAL','SEARCH','OTHER','SKIPPED')),
    INDEX ix_account_welcome_day (gate_hash, answered_at)
) ENGINE=InnoDB;
