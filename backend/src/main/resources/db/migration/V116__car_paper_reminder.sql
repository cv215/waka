-- K99, founder, 26 December 2026: « Prévenir sans bloquer ». One row for each accepted paper of a car that is about to expire
-- or expired: the last day (in Douala) its driver was reminded, on the phone and by e-mail, so that a restart or a second
-- server never sends two. The team's notice reads it too. Nothing of the paper itself. No row is inserted by this migration.
CREATE TABLE car_paper_reminder (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    document_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pushed_on DATE NULL,
    emailed_on DATE NULL,
    PRIMARY KEY (gate_hash, document_id),
    CONSTRAINT fk_car_paper_reminder_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    INDEX ix_car_paper_reminder_emailed (gate_hash, emailed_on)
) ENGINE=InnoDB;
