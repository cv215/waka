-- Founder, 7 December 2026: « le nombre de personnes par zone, et quelles proportions sont actives et qui sont
-- chauffeurs ». Squares of about 1 km (a hundredth of a degree); the phone sends its square only, never its point. The
-- square comes from the phone's position when the app opens (with the person's consent; mandatory for drivers), else
-- from the departure of the person's latest ride. One row per account, its latest square, kept 30 days after it was
-- last seen and removed at once when the account is closed. Read through a function of its own, CONNECTION_ZONES
-- (« Connexions par zone »), given by the super administrator; every reading is written to the audit journal.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES'));

CREATE TABLE connection_zone (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    cell_lat INT NOT NULL,
    cell_lng INT NOT NULL,
    source VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seen_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_connection_zone_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_connection_zone_source CHECK (source IN ('gps', 'ride')),
    -- Cameroon with a margin: 1.5 to 13.2 degrees north, 8.3 to 16.3 degrees east.
    CONSTRAINT ck_connection_zone_cell CHECK (cell_lat BETWEEN 150 AND 1320 AND cell_lng BETWEEN 830 AND 1630),
    INDEX ix_connection_zone_seen (gate_hash, seen_at)
);
