-- K45 (founder, 4 December 2026): reminders so that Ouimoon is not forgotten. A notification on the phone (Firebase)
-- and an e-mail, each with its own switch in the account, and a one-click unsubscribe link in every e-mail.

-- One row per account, created the first time the account reads or changes its choices or receives a reminder.
CREATE TABLE notification_preference (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    push_reminders TINYINT NOT NULL DEFAULT 1,
    email_reminders TINYINT NOT NULL DEFAULT 1,
    -- Keyed hash of the unsubscribe link's secret (the secret itself is derived again for each e-mail, never stored).
    unsubscribe_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- Reminders sent since the account last opened the app; at three, no more until it comes back.
    reminders_in_row TINYINT NOT NULL DEFAULT 0,
    last_reminder_at DATETIME(6) NULL,
    -- When nothing reached the account (a failure, no phone, no verified address): not before this moment, so that it
    -- is neither tried every hour nor left ten days without a reminder.
    next_try_at DATETIME(6) NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT uq_notification_unsubscribe UNIQUE (gate_hash, unsubscribe_mac),
    CONSTRAINT fk_notification_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_notification_switches CHECK (push_reminders IN (0, 1) AND email_reminders IN (0, 1)),
    CONSTRAINT ck_notification_row CHECK (reminders_in_row BETWEEN 0 AND 10)
) ENGINE=InnoDB;

-- A phone that accepted notifications. The Firebase token is encrypted; a keyed hash finds it again.
CREATE TABLE push_device (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_cipher VARBINARY(4200) NOT NULL,
    key_id VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    platform VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    last_seen_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_push_device_token UNIQUE (gate_hash, token_mac),
    CONSTRAINT fk_push_device_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_push_device_platform CHECK (platform IN ('android', 'web')),
    INDEX ix_push_device_account (gate_hash, account_id, last_seen_at)
) ENGINE=InnoDB;
