-- Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
-- personnes », then « Oui, corrige »). Three protections of the balances:
-- 1. a launch offer created by anyone but the super administrator waits for a second person (« moi ou le chef des finance
--    ou l'admin adjoint »), and no new offer has a budget above 500 000 F;
-- 2. the ledger is sealed line by line and checked every night, so a line changed, removed or added by hand is seen, and
--    the withdrawals stop until the super administrator has looked (« Alerte, blocage si fraude »);
-- 3. every night the operations of the payment provider are compared with ours, one by one.

-- 1. PROMOTION_APPROVAL, « Accord des offres »: the deputy and the chief of finances hold it through their post.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES','STATISTICS_RESET','SUPPORT_MAIL','PROMOTION_APPROVAL'));

INSERT INTO admin_grant (gate_hash, id, account_id, admin_function, granted_at, granted_by, reason_code)
SELECT p.gate_hash, UUID(), p.account_id, 'PROMOTION_APPROVAL', UTC_TIMESTAMP(6), p.assigned_by, CONCAT('POST_', p.post)
FROM admin_staff_post p
WHERE p.post = 'SUPPLEANT' OR (p.post = 'FINANCES' AND p.post_level = 'CHEF');

-- The offers created before this date keep decided_at NULL and stay as they are.
ALTER TABLE promotion
    ADD COLUMN decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN decided_at DATETIME(6) NULL,
    DROP CHECK ck_promotion_state,
    ADD CONSTRAINT ck_promotion_state CHECK (state IN ('pending', 'refused', 'active', 'paused', 'ended')),
    ADD CONSTRAINT ck_promotion_decision CHECK ((decided_at IS NULL) = (decided_by IS NULL)
        AND (state <> 'pending' OR decided_at IS NULL) AND (state <> 'refused' OR decided_at IS NOT NULL)),
    ADD CONSTRAINT ck_promotion_budget_cap CHECK (budget_xaf <= 500000 OR (decided_at IS NULL AND state <> 'pending'));

-- 2. The seal of a line: HMAC-SHA256 of its content with a key only the server holds, never in the database.
-- Lines put by hand under the name of a journal to come can no longer use up all its numbers, nor make a sum too long to read.
ALTER TABLE ledger_entry
    ADD COLUMN seal BINARY(32) NULL,
    MODIFY COLUMN line_no INT NOT NULL,
    DROP CHECK ck_ledger_amount,
    ADD CONSTRAINT ck_ledger_amount CHECK (amount_xaf BETWEEN 1 AND 1000000000000 AND debit_account <> credit_account);

-- The seal of a line that has none of its own: those written before this date, sealed once at the first start, and those
-- the super administrator keeps after having looked at an alarm. Rows are only ever added.
CREATE TABLE ledger_late_seal (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    entry_id BIGINT NOT NULL,
    seal BINARY(32) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, entry_id, seal)
) ENGINE=InnoDB;

-- One row a night: the running digest of every line up to up_to_id, sealed too. 'start' is the first, 'reviewed' the one
-- the super administrator asks for after having looked at an alarm (alarm_id: the last alarm it answers; strangers: the rows
-- of this table without a genuine seal already seen then). Never changed.
CREATE TABLE ledger_checkpoint (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seq INT NOT NULL,
    kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    up_to_id BIGINT NOT NULL,
    line_count BIGINT NOT NULL,
    digest BINARY(32) NOT NULL,
    alarm_id BIGINT NOT NULL,
    strangers INT NOT NULL,
    created_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    created_at DATETIME(6) NOT NULL,
    seal BINARY(32) NOT NULL,
    PRIMARY KEY (gate_hash, seq),
    CONSTRAINT ck_ledger_checkpoint_kind CHECK (kind IN ('start', 'check', 'reviewed')),
    CONSTRAINT ck_ledger_checkpoint_values CHECK (seq >= 1 AND up_to_id >= 0 AND line_count >= 0 AND alarm_id >= 0 AND strangers >= 0),
    CONSTRAINT ck_ledger_checkpoint_author CHECK ((kind = 'reviewed') = (created_by IS NOT NULL))
) ENGINE=InnoDB;

-- What a check found. The withdrawals stay stopped while an alarm is later than the last reviewed checkpoint.
CREATE TABLE ledger_alarm (
    id BIGINT NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reason VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    entry_id BIGINT NULL,
    raised_at DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT ck_ledger_alarm_reason CHECK (reason IN ('LINE_FORGED', 'HISTORY_CHANGED', 'CHECKPOINT_CHANGED', 'CHECKPOINT_MISSING')),
    INDEX ix_ledger_alarm_gate (gate_hash, id)
) ENGINE=InnoDB;

-- The server writes its lines from figures kept in other tables. Each of those rows has a seal too, made with the same key
-- when the server writes it and checked before any money moves or any right is used. Rows are only ever added.
CREATE TABLE money_seal (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seal BINARY(32) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, kind, item_id, seal)
) ENGINE=InnoDB;

-- A session has its seal on its own row: whose it is, its token and its end, made when the server opens it. A session written
-- by hand, or one given to another person, opens nothing.
ALTER TABLE identity_session ADD COLUMN seal BINARY(32) NULL;

-- 3. One row for each nightly comparison with the provider.
CREATE TABLE provider_check (
    id BIGINT NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    from_at DATETIME(6) NOT NULL,
    to_at DATETIME(6) NOT NULL,
    state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    operations INT NOT NULL,
    new_gaps INT NOT NULL,
    finished_at DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT ck_provider_check_state CHECK (state IN ('ok', 'partial', 'failed')),
    CONSTRAINT ck_provider_check_values CHECK (to_at > from_at AND operations >= 0 AND new_gaps >= 0),
    INDEX ix_provider_check_gate (gate_hash, provider, state, id)
) ENGINE=InnoDB;

-- A difference found once, whatever the number of nights that see it again. References and amounts only, never a person.
CREATE TABLE provider_gap (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reference VARCHAR(100) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item_kind VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NULL,
    item_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ours_xaf BIGINT NULL,
    theirs_xaf BIGINT NULL,
    occurred_at DATETIME(6) NOT NULL,
    found_at DATETIME(6) NOT NULL,
    closed_at DATETIME(6) NULL,
    closed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    close_reason VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_provider_gap UNIQUE (gate_hash, provider, kind, reference),
    CONSTRAINT ck_provider_gap_kind CHECK (kind IN ('UNKNOWN_IN', 'UNKNOWN_OUT', 'RECEIVED_NOT_CREDITED', 'CREDITED_NOT_RECEIVED',
        'SENT_AND_GIVEN_BACK', 'MARKED_SENT_NOT_SENT', 'AMOUNT_DIFFERS', 'LEDGER_WITHOUT_OPERATION')),
    CONSTRAINT ck_provider_gap_item CHECK ((item_kind IS NULL) = (item_id IS NULL) AND (item_kind IS NULL OR item_kind IN ('payment', 'withdrawal'))),
    CONSTRAINT ck_provider_gap_closed CHECK ((closed_at IS NULL) = (closed_by IS NULL) AND (closed_at IS NULL) = (close_reason IS NULL)),
    INDEX ix_provider_gap_open (gate_hash, closed_at, found_at)
) ENGINE=InnoDB;

-- The nightly comparison reads the payments and withdrawals of a period.
ALTER TABLE payment ADD INDEX ix_payment_created (gate_hash, created_at);
ALTER TABLE withdrawal ADD INDEX ix_withdrawal_created (gate_hash, created_at);

ALTER TABLE founder_notice
    DROP CHECK ck_founder_notice_kind,
    ADD CONSTRAINT ck_founder_notice_kind CHECK (kind IN ('PAYMENT_DISPUTES_OVERDUE', 'LEDGER_ALARM', 'PROVIDER_GAPS', 'PROVIDER_CHECK_LATE',
        'WITHDRAWALS_REOPENED'));
