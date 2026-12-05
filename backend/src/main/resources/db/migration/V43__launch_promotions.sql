-- K43 (founder, 4 December 2026): launch offers managed from the administration. Two kinds: a code the client types
-- ("code") and a discount on the first rides of new clients ("first_rides"). Ouimoon pays the discount from its own
-- promotion budget (ledger account waka:promotions); the driver's share and the commission never change.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS'));

CREATE TABLE promotion (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- Upper case letters and digits; only for kind 'code'.
    code VARCHAR(20) CHARACTER SET ascii COLLATE ascii_bin NULL,
    label VARCHAR(80) NOT NULL,
    discount_kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- A percentage (1 to 100) or an amount in francs.
    discount_value INT NOT NULL,
    max_discount_xaf INT NOT NULL,
    rides_per_client TINYINT NOT NULL,
    max_uses INT NULL,
    budget_xaf BIGINT NOT NULL,
    spent_xaf BIGINT NOT NULL DEFAULT 0,
    starts_at DATETIME(6) NOT NULL,
    ends_at DATETIME(6) NOT NULL,
    state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_promotion_code UNIQUE (gate_hash, code),
    CONSTRAINT ck_promotion_kind CHECK (kind IN ('code', 'first_rides')),
    CONSTRAINT ck_promotion_code CHECK ((kind = 'code') = (code IS NOT NULL)),
    CONSTRAINT ck_promotion_discount CHECK ((discount_kind = 'percent' AND discount_value BETWEEN 1 AND 100)
        OR (discount_kind = 'amount' AND discount_value BETWEEN 50 AND 50000)),
    CONSTRAINT ck_promotion_cap CHECK (max_discount_xaf BETWEEN 50 AND 50000),
    CONSTRAINT ck_promotion_rides CHECK (rides_per_client BETWEEN 1 AND 10),
    CONSTRAINT ck_promotion_uses CHECK (max_uses IS NULL OR max_uses BETWEEN 1 AND 1000000),
    CONSTRAINT ck_promotion_budget CHECK (budget_xaf BETWEEN 1000 AND 100000000 AND spent_xaf BETWEEN 0 AND budget_xaf),
    CONSTRAINT ck_promotion_period CHECK (ends_at > starts_at),
    CONSTRAINT ck_promotion_state CHECK (state IN ('active', 'paused', 'ended')),
    INDEX ix_promotion_state (gate_hash, state, ends_at)
) ENGINE=InnoDB;

-- A code typed by a client: it waits for his next rides.
CREATE TABLE promotion_claim (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    promotion_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    claimed_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, promotion_id, account_id),
    CONSTRAINT fk_promotion_claim FOREIGN KEY (gate_hash, promotion_id) REFERENCES promotion(gate_hash, id),
    INDEX ix_promotion_claim_account (gate_hash, account_id)
) ENGINE=InnoDB;

-- Wrong codes typed, counted to stop guessing (five in 24 hours per account).
CREATE TABLE promotion_code_failure (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id BIGINT NOT NULL AUTO_INCREMENT,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    failed_at DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    INDEX ix_promotion_code_failure (gate_hash, account_id, failed_at)
) ENGINE=InnoDB;

-- One discount per ride: reserved when the driver accepts, used when the ride is finished, released otherwise.
CREATE TABLE promotion_use (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ride_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    promotion_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    discount_xaf INT NOT NULL,
    state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, ride_id),
    CONSTRAINT fk_promotion_use FOREIGN KEY (gate_hash, promotion_id) REFERENCES promotion(gate_hash, id),
    CONSTRAINT ck_promotion_use_amount CHECK (discount_xaf > 0),
    CONSTRAINT ck_promotion_use_state CHECK (state IN ('reserved', 'used', 'released')),
    INDEX ix_promotion_use_account (gate_hash, promotion_id, account_id, state)
) ENGINE=InnoDB;

ALTER TABLE ride_reservation
    ADD COLUMN discount_xaf INT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_ride_reservation_discount CHECK (discount_xaf >= 0 AND discount_xaf < price_xaf);
