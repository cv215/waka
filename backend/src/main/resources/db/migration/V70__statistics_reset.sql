-- Founder, 13 December 2026: « mettre à 0 certaines statistiques », buttons for the super administrator, who may entrust
-- them to chosen members. Nothing is ever deleted: a reset only records, per category, the moment from which the
-- dashboard and the connection map count again. Removing the row gives the full figures back. Rides, payments, the
-- audit journal and accounts are untouched. STATISTICS_RESET (« Remise à zéro des statistiques ») is given by the
-- super administrator only, member by member, never through a post; every reset and every restore is in the journal.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES','STATISTICS_RESET'));

CREATE TABLE admin_statistics_baseline (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    category VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    count_from DATETIME(6) NOT NULL,
    set_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    set_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, category),
    CONSTRAINT ck_admin_statistics_baseline_category CHECK (category IN
        ('ACCOUNTS','DRIVERS','RIDES','VOYAGES','REFERRALS','OFFERS','MAPS','CONNECTIONS'))
);
