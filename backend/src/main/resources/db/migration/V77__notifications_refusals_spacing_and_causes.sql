-- Founder, 14 December 2026 (« Oui, corrige-les »), after the second review of the same day.
--
-- A refusal counts once an hour at most: three refusals then mean three moments, never two notifications in a row.
ALTER TABLE push_device ADD COLUMN last_refused_at DATETIME(6) NULL;

-- A turn-off counts once a day per person and per cause: turning the switch off and losing a phone the same day are both
-- counted, two phones lost the same day count once (the counts are about people, never about devices). The register
-- keeps two days at most and is emptied at the closing and the erasure of the account: it starts empty again here.
DROP TABLE activity_optout_day;
CREATE TABLE activity_optout_day (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    slot_day DATE NOT NULL,
    cause VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, account_id, slot_day, cause),
    CONSTRAINT fk_activity_optout_day_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_activity_optout_day_cause CHECK (cause IN ('switch', 'device')),
    INDEX ix_activity_optout_day (gate_hash, slot_day)
) ENGINE=InnoDB;
