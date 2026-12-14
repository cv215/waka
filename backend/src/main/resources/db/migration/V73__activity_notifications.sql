-- Founder, 13 December 2026: notifications that make clients open Ouimoon (« 5 notifications minimum par jour et des
-- notifications qui donnent envie de faire une course »), on the website (standard Web Push) and in the Android app.
-- Five kinds built on real data only, and an always-true « envie de faire une course » message when none fits.

-- The language of the texts the account receives on its phones (the app tells it; French until it does).
ALTER TABLE notification_preference
    ADD COLUMN language CHAR(2) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'fr',
    ADD CONSTRAINT ck_notification_language CHECK (language IN ('fr', 'en'));

-- The founder's setting (super administrator only): how many a day per person, between which hours of Douala, and from
-- how many rides in a week a city's figure is worth telling. No row means the defaults (5 a day, 8:00 to 20:00, 100).
CREATE TABLE activity_notification_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    per_day TINYINT NOT NULL,
    start_hour TINYINT NOT NULL,
    end_hour TINYINT NOT NULL,
    weekly_rides_min INT NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    updated_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT fk_activity_setting_by FOREIGN KEY (gate_hash, updated_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_activity_setting_per_day CHECK (per_day BETWEEN 0 AND 10),
    -- Never at night: from 7:00 at the earliest to 21:00 at the latest, two hours at least.
    CONSTRAINT ck_activity_setting_hours CHECK (start_hour BETWEEN 7 AND 19 AND end_hour BETWEEN 9 AND 21 AND end_hour - start_hour >= 2),
    CONSTRAINT ck_activity_setting_rides CHECK (weekly_rides_min BETWEEN 1 AND 1000000)
) ENGINE=InnoDB;

-- Every change, kept with its author and the request's fingerprints (the same Idempotency-Key is one change).
CREATE TABLE activity_notification_setting_change (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    per_day TINYINT NOT NULL,
    start_hour TINYINT NOT NULL,
    end_hour TINYINT NOT NULL,
    weekly_rides_min INT NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_activity_setting_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_activity_setting_change_by FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id),
    INDEX ix_activity_setting_change_at (gate_hash, changed_at)
) ENGINE=InnoDB;

-- One row per notification slot of a person's day, written before anything leaves: a slot is claimed once, so two
-- rounds or two servers never send it twice. Its id travels with the notification (nothing else does) so that the app
-- can say it was opened. Kept 90 days, for the founder's counts by kind.
CREATE TABLE activity_notification_sent (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    slot_day DATE NOT NULL,
    slot_index TINYINT NOT NULL,
    kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    variant VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- What this notification was about, so that it is never told twice: a voyage's id, a week, a month (never a text).
    ref_key VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NULL,
    state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    opened_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_activity_sent_slot UNIQUE (gate_hash, account_id, slot_day, slot_index),
    CONSTRAINT ck_activity_sent_slot CHECK (slot_index BETWEEN 0 AND 9),
    CONSTRAINT ck_activity_sent_kind CHECK (kind IN ('drivers_nearby', 'city_moment', 'weekly_rides', 'voyage_seats', 'first_ride', 'ride_wish')),
    CONSTRAINT ck_activity_sent_variant CHECK (variant REGEXP '^[a-z0-9_]{1,16}$'),
    CONSTRAINT ck_activity_sent_state CHECK (state IN ('claimed', 'sent', 'failed', 'none')),
    INDEX ix_activity_sent_account (gate_hash, account_id, created_at),
    INDEX ix_activity_sent_kind (gate_hash, kind, created_at),
    INDEX ix_activity_sent_created (gate_hash, created_at)
) ENGINE=InnoDB;

-- Someone who turned the activity notifications off (the switch in Compte), or whose phone or browser stopped taking
-- them: counted under the kind of the last one received in the 48 hours before, « none » otherwise. Nobody is named.
CREATE TABLE activity_notification_optout (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    cause VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT ck_activity_optout_kind CHECK (kind IN ('drivers_nearby', 'city_moment', 'weekly_rides', 'voyage_seats', 'first_ride', 'ride_wish', 'none')),
    CONSTRAINT ck_activity_optout_cause CHECK (cause IN ('switch', 'device')),
    INDEX ix_activity_optout_kind (gate_hash, kind, created_at)
) ENGINE=InnoDB;

-- The intercity routes a person looked for in the app, as two towns of Ouimoon's own list (never the typed text):
-- five at most per person, forgotten after 60 days, so that a voyage with free seats on one of them can be told.
CREATE TABLE voyage_route_interest (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    from_city VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    to_city VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    searched_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id, from_city, to_city),
    CONSTRAINT fk_voyage_interest_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_voyage_interest_cities CHECK (from_city REGEXP '^[A-Z]{3,16}$' AND to_city REGEXP '^[A-Z]{3,16}$' AND from_city <> to_city),
    INDEX ix_voyage_interest_route (gate_hash, from_city, to_city),
    INDEX ix_voyage_interest_searched (gate_hash, searched_at)
) ENGINE=InnoDB;

-- The server's own key pair for standard Web Push (VAPID, RFC 8292), made by the server the first time it is needed:
-- the public half is given to the website, the private half stays encrypted here and never leaves the server.
CREATE TABLE web_push_key (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    public_key VARCHAR(100) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    private_cipher VARBINARY(512) NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT ck_web_push_public CHECK (public_key REGEXP '^[A-Za-z0-9_-]{87}$')
) ENGINE=InnoDB;
