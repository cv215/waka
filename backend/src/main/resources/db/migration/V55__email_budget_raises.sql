-- K48 (founder, 6 December 2026): the e-mail budget, 200 an hour and 1 000 a day by default, can be raised from the
-- administration for 24 hours, 7 days or 30 days, from 1 001 to 10 000 a day (the hour is the day divided by 5, rounded
-- down). New function EMAIL_BUDGET, held by the super administrator and given by him only. No row is inserted here.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET'));

-- Every raise, kept after its end. At most one is current (current_marker = 1); a raise past its end stays current until
-- the next one replaces it, and is read as no raise. The raise survives a restart: the server reads it when it starts.
CREATE TABLE email_budget_raise (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    per_day INT NOT NULL,
    per_hour INT NOT NULL,
    duration_code VARCHAR(3) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    raised_at DATETIME(6) NOT NULL,
    until_at DATETIME(6) NOT NULL,
    raised_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    current_marker TINYINT NULL,
    ended_at DATETIME(6) NULL,
    ended_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    end_reason VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_email_budget_raise_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT uq_email_budget_raise_current UNIQUE (gate_hash, current_marker),
    CONSTRAINT fk_email_budget_raise_by FOREIGN KEY (gate_hash, raised_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_email_budget_raise_day CHECK (per_day BETWEEN 1001 AND 10000),
    CONSTRAINT ck_email_budget_raise_hour CHECK (per_hour = per_day DIV 5),
    CONSTRAINT ck_email_budget_raise_duration CHECK (duration_code IN ('24h', '7d', '30d')),
    CONSTRAINT ck_email_budget_raise_until CHECK (until_at > raised_at),
    CONSTRAINT ck_email_budget_raise_marker CHECK (current_marker IS NULL OR current_marker = 1),
    CONSTRAINT ck_email_budget_raise_end CHECK ((current_marker = 1 AND ended_at IS NULL AND end_reason IS NULL)
        OR (current_marker IS NULL AND ended_at IS NOT NULL
            AND end_reason IN ('ENDED_EARLY', 'REPLACED', 'EXPIRED'))),
    INDEX ix_email_budget_raise_at (gate_hash, raised_at)
) ENGINE=InnoDB;

-- The founder's alerts at 80 % and 100 % of the hourly or daily limit: the last one sent of each kind, so that at most
-- one leaves per hour for the hourly limit and per day for the daily limit, also across a restart.
CREATE TABLE email_budget_alert (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    scope VARCHAR(4) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    threshold VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    last_sent_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, scope, threshold),
    CONSTRAINT ck_email_budget_alert_scope CHECK (scope IN ('HOUR', 'DAY')),
    CONSTRAINT ck_email_budget_alert_threshold CHECK (threshold IN ('NEAR', 'REACHED'))
) ENGINE=InnoDB;
