-- K88 (founder, 22 December 2026: « en fonction de leur bilan d'activité sur le mois, leur proposer une offre sur mesure qui
-- est adaptée à leur utilisation de la plateforme », then « Bilan et offre, avec accord »).
-- Nothing new is collected: the month is read in the rides the account already keeps. No row is inserted by this migration.

-- The offer of a month is one of Ouimoon's offers (K43): same budget, same seals, same reservation by ride. What each person
-- has is in monthly_offer.
-- max_uses 0: the version before this one would read an unknown kind as an offer for every newcomer. With no use left, it gives
-- it to nobody; this version counts the rides of each person instead.
ALTER TABLE promotion
    DROP CHECK ck_promotion_kind,
    ADD CONSTRAINT ck_promotion_kind CHECK (kind IN ('code', 'first_rides', 'monthly')),
    DROP CHECK ck_promotion_uses,
    ADD CONSTRAINT ck_promotion_uses CHECK ((kind = 'monthly' AND max_uses IS NOT NULL AND max_uses = 0)
        OR (kind <> 'monthly' AND (max_uses IS NULL OR max_uses BETWEEN 1 AND 1000000)));

-- « Mes offres sur mesure »: off for everybody at first. notice: the wording the person agreed to.
CREATE TABLE personal_offer_consent (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    active TINYINT NOT NULL,
    notice VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    agreed_at DATETIME(6) NOT NULL,
    stopped_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_personal_offer_consent_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_personal_offer_consent CHECK (active IN (0, 1) AND (active = 1) = (stopped_at IS NULL)
        AND (stopped_at IS NULL OR stopped_at >= agreed_at)),
    INDEX ix_personal_offer_consent_active (gate_hash, active, account_id)
) ENGINE=InnoDB;

-- One row a month, with an offer or not: totals only, never a person. It also keeps the calculation to once a month.
CREATE TABLE monthly_offer_run (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    month_start DATE NOT NULL,
    promotion_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    people INT NOT NULL,
    offers INT NOT NULL,
    rides INT NOT NULL,
    earned_xaf BIGINT NOT NULL,
    offered_xaf BIGINT NOT NULL,
    largest_xaf BIGINT NOT NULL,
    share_percent TINYINT NOT NULL,
    computed_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, month_start),
    CONSTRAINT fk_monthly_offer_run_promotion FOREIGN KEY (gate_hash, promotion_id) REFERENCES promotion(gate_hash, id),
    CONSTRAINT ck_monthly_offer_run_month CHECK (DAYOFMONTH(month_start) = 1),
    CONSTRAINT ck_monthly_offer_run_offers CHECK ((promotion_id IS NULL) = (offers = 0) AND offers BETWEEN 0 AND people AND rides >= offers),
    CONSTRAINT ck_monthly_offer_run_money CHECK (offered_xaf BETWEEN 0 AND 500000 AND largest_xaf BETWEEN 0 AND offered_xaf
        AND share_percent BETWEEN 0 AND 20 AND offered_xaf * 100 <= GREATEST(earned_xaf, 0) * 20)
) ENGINE=InnoDB;

-- What one person may use in the month: an amount on each of a few rides. Written by the calculation alone, and sealed.
CREATE TABLE monthly_offer (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    promotion_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    discount_xaf INT NOT NULL,
    rides TINYINT NOT NULL,
    created_at DATETIME(6) NOT NULL,
    -- The person stopped « Mes offres sur mesure »: nothing new; a ride already lowered keeps its price.
    withdrawn_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_monthly_offer_person UNIQUE (gate_hash, promotion_id, account_id),
    CONSTRAINT fk_monthly_offer_promotion FOREIGN KEY (gate_hash, promotion_id) REFERENCES promotion(gate_hash, id),
    CONSTRAINT ck_monthly_offer_amount CHECK (discount_xaf BETWEEN 50 AND 50000 AND rides BETWEEN 1 AND 10),
    INDEX ix_monthly_offer_account (gate_hash, account_id)
) ENGINE=InnoDB;

-- The notification of the month's offer, for those who also turned on « Activité et bons plans ».
ALTER TABLE activity_notification_sent
    DROP CHECK ck_activity_sent_kind,
    ADD CONSTRAINT ck_activity_sent_kind CHECK (kind IN ('drivers_nearby', 'city_moment', 'weekly_rides', 'voyage_seats', 'first_ride', 'ride_wish',
        'monthly_offer'));
ALTER TABLE activity_notification_optout
    DROP CHECK ck_activity_optout_kind,
    ADD CONSTRAINT ck_activity_optout_kind CHECK (kind IN ('drivers_nearby', 'city_moment', 'weekly_rides', 'voyage_seats', 'first_ride', 'ride_wish',
        'monthly_offer', 'none'));
