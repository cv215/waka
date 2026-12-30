-- K42 (founder, 4 December 2026): staff posts with a level (chief or member), invitations bound to an e-mail address,
-- and three new functions: TEAM (manage the team within the limits of one's post), STATISTICS and MEDIA (part 2 tools).
-- The super administrator (HABILITATIONS) receives every function, present and future. No row is inserted here.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA'));

-- One post per person. Leaving the team deletes the row; the audit journal keeps the history.
CREATE TABLE admin_staff_post (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    post VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    post_level VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    invitation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    assigned_at DATETIME(6) NOT NULL,
    assigned_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_admin_staff_post_account FOREIGN KEY (gate_hash, account_id)
        REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_admin_staff_post_post CHECK (post IN ('SUPPLEANT','EXAMINATEUR','SERVICE_CLIENT','FINANCES','RH',
        'MARKETING','PUBLICITAIRE','DESIGNER','GRAPHISTE','AUDITEUR')),
    CONSTRAINT ck_admin_staff_post_level CHECK (post_level IN ('CHEF','MEMBRE')),
    CONSTRAINT ck_admin_staff_post_deputy CHECK (post <> 'SUPPLEANT' OR post_level = 'CHEF')
) ENGINE=InnoDB;

-- The address is kept encrypted (shown in the team list) and as the same keyed lookup value as identity_account, so
-- the invitation is matched to the account whose verified address it is. No link or code is ever sent.
CREATE TABLE admin_invitation (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    email_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    email_cipher VARBINARY(512) NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    post VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    post_level VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    invited_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    expires_at DATETIME(6) NOT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    open_marker TINYINT NULL,
    closed_at DATETIME(6) NULL,
    closed_by VARCHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    accepted_account CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    -- At most one pending invitation per address.
    CONSTRAINT uq_admin_invitation_open UNIQUE (gate_hash, email_mac, open_marker),
    CONSTRAINT ck_admin_invitation_state CHECK (state IN ('pending','accepted','cancelled','expired')),
    CONSTRAINT ck_admin_invitation_open CHECK ((state = 'pending' AND open_marker = 1 AND closed_at IS NULL AND closed_by IS NULL)
        OR (state <> 'pending' AND open_marker IS NULL AND closed_at IS NOT NULL AND closed_by IS NOT NULL)),
    CONSTRAINT ck_admin_invitation_accepted CHECK ((state = 'accepted') = (accepted_account IS NOT NULL)),
    CONSTRAINT ck_admin_invitation_post CHECK (post IN ('SUPPLEANT','EXAMINATEUR','SERVICE_CLIENT','FINANCES','RH',
        'MARKETING','PUBLICITAIRE','DESIGNER','GRAPHISTE','AUDITEUR')),
    CONSTRAINT ck_admin_invitation_level CHECK (post_level IN ('CHEF','MEMBRE')),
    CONSTRAINT ck_admin_invitation_deadline CHECK (expires_at > created_at),
    INDEX ix_admin_invitation_state (gate_hash, state, created_at),
    INDEX ix_admin_invitation_inviter (gate_hash, invited_by, created_at)
) ENGINE=InnoDB;
