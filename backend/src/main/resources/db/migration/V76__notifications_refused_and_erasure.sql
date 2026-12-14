-- Founder, 14 December 2026 (« Oui, corrige-les »), two corrections of the activity notifications.
--
-- 1. A subscription its push service keeps refusing (not gone, not an outage: for example a website subscription made
-- with a key the server no longer has) was kept for ever and tried again at every notification. Its refusals are now
-- counted on the device; the device is forgotten once refused again and again for a day while the same push service
-- delivered to others in between (so that a fault of ours never wipes every subscription at once).
ALTER TABLE push_device
    ADD COLUMN refused_since DATETIME(6) NULL,
    ADD COLUMN refusals SMALLINT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_push_device_refusals CHECK (refusals BETWEEN 0 AND 1000);

-- 2. An erased account leaves nothing behind in the notifications. The count of turn-offs kept a keyed hash of the
-- person and the day for 90 days; it now keeps only a kind, a cause and a day, and the « once a day per person » rule
-- uses this short register, emptied after two days and at the closing and the erasure of the account.
CREATE TABLE activity_optout_day (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    slot_day DATE NOT NULL,
    PRIMARY KEY (gate_hash, account_id, slot_day),
    CONSTRAINT fk_activity_optout_day_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    INDEX ix_activity_optout_day (gate_hash, slot_day)
) ENGINE=InnoDB;

ALTER TABLE activity_notification_optout
    DROP CHECK ck_activity_optout_day_mac,
    DROP INDEX uq_activity_optout_day,
    DROP COLUMN day_mac;
-- The counts already kept keep their day only (midnight in Douala, UTC+1 all year).
UPDATE activity_notification_optout SET created_at = DATE_SUB(TIMESTAMP(DATE(DATE_ADD(created_at, INTERVAL 1 HOUR))), INTERVAL 1 HOUR);
