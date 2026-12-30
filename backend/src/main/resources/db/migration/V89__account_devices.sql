-- Founder, 18 December 2026: « tu arrives à reconnaître les téléphones sur lesquels chacun ouvre l'app ? », then
-- « Oui, le type seulement » and « Totaux + recherche ». The kind of device an account opens Ouimoon on, never its model,
-- its number nor its point: an iPhone (icon of the home screen, or a browser), an Android phone (the Play Store app, an
-- icon of the home screen, or a browser), or a computer. One row per account and kind, with the last opening; removed at
-- once when the account is closed. The administration reads counts (STATISTICS) and, for the super administrator only,
-- the kinds of one account found by its e-mail address; each reading is written to the audit journal.
CREATE TABLE account_device (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seen_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id, kind),
    CONSTRAINT fk_account_device_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_account_device_kind CHECK (kind IN ('iphone_home', 'iphone_browser', 'android_store', 'android_home',
        'android_browser', 'computer')),
    INDEX ix_account_device_seen (gate_hash, seen_at)
);
