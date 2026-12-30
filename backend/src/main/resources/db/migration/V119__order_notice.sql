-- K102 (founder, 26 December 2026): « met une notification qui signale à tout les chauffeur qu'une course + lieu(ville) a été
-- commandé ». Every approved driver who takes notifications and left the switch on. One row per driver: until when the rides
-- were told, so that several rides make one message and nobody gets two within ten minutes.
CREATE TABLE driver_order_notice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    told_until DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_driver_order_notice_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;

ALTER TABLE driver_alert_setting
    ADD COLUMN order_alerts TINYINT NOT NULL DEFAULT 1,
    ADD CONSTRAINT ck_driver_alert_setting_orders CHECK (order_alerts IN (0, 1));

-- The rides ordered in the last minutes, whoever ordered them.
ALTER TABLE ride_search ADD INDEX ix_ride_search_created (gate_hash, created_at);
