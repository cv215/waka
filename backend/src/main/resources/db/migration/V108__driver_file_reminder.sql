-- Founder, 24 December 2026: « met aussi une relance à ceux qui commence sans finir leur dossier de revenir le finaliser
-- tout les jours ». The last day (in Douala) each person was reminded, on the phone and by e-mail, so that a restart or a
-- second server never sends two the same day. Nothing of the file itself. No row is inserted by this migration.
CREATE TABLE driver_file_reminder (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pushed_on DATE NULL,
    emailed_on DATE NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_driver_file_reminder_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    INDEX ix_driver_file_reminder_emailed (gate_hash, emailed_on)
) ENGINE=InnoDB;
