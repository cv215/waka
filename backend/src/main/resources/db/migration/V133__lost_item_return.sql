-- Founder, 31 December 2026: once the thirty minutes are over, « le service client se charge […] de contacter le chauffeur. Mais tout le
-- trajet pour revenir déposer son colis est aux frais du client […] c'est l'application qui va se charger de calculer ». One row per
-- return asked for, beside the « lost_item » report it answers (incident): never a second kind of report. The price is the VIP one, one
-- way, written by the server; its money waits in the ledger under hold:return:<id> until the client gives the code.
ALTER TABLE incident ADD COLUMN lost_object VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL;

CREATE TABLE lost_item_return (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    incident_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ride_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    voyage_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    client_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    driver_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- What the driver looks for, in one word; null when the client did not say (an older app).
    object_kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- 1 while it goes on and once the object was handed over: a trip has one return at most. Null once refunded or cancelled.
    live_marker TINYINT NULL,
    created_at DATETIME(6) NOT NULL,
    asked_at DATETIME(6) NOT NULL,
    answered_at DATETIME(6) NULL,
    answered_by VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NULL,
    changed_at DATETIME(6) NOT NULL,
    key_id VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NULL,
    -- Where the return starts (never sent to anybody), where the client wants the object, and his six digits: encrypted, and
    -- erased as soon as the return is over.
    start_cipher VARBINARY(96) NULL,
    place_cipher VARBINARY(96) NULL,
    code_cipher VARBINARY(64) NULL,
    -- The neighbourhoods priced so far, as MACs: three at most, so that nobody works out where the driver is.
    places VARCHAR(200) CHARACTER SET ascii COLLATE ascii_bin NULL,
    pricings TINYINT UNSIGNED NOT NULL DEFAULT 0,
    distance_metres INT UNSIGNED NULL,
    trip_seconds INT UNSIGNED NULL,
    price_xaf INT UNSIGNED NULL,
    commission_xaf INT UNSIGNED NULL,
    driver_xaf INT UNSIGNED NULL,
    fare_version VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    price_expires_at DATETIME(6) NULL,
    code_failures TINYINT UNSIGNED NOT NULL DEFAULT 0,
    paid_at DATETIME(6) NULL,
    left_at DATETIME(6) NULL,
    arrived_at DATETIME(6) NULL,
    -- How far his phone was from the place when he said he had arrived: for the assistance, never a position.
    arrived_metres INT UNSIGNED NULL,
    ended_at DATETIME(6) NULL,
    -- Why the assistance decides, and how it ended. For the assistance: the two people only read what concerns them.
    dispute_reason VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    end_reason VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_lost_item_return_ride UNIQUE (gate_hash, ride_reservation_id, live_marker),
    CONSTRAINT uq_lost_item_return_voyage UNIQUE (gate_hash, voyage_reservation_id, live_marker),
    CONSTRAINT fk_lost_item_return_incident FOREIGN KEY (gate_hash, incident_id) REFERENCES incident(gate_hash, id),
    CONSTRAINT fk_lost_item_return_ride FOREIGN KEY (gate_hash, ride_reservation_id) REFERENCES ride_reservation(gate_hash, id),
    CONSTRAINT fk_lost_item_return_voyage FOREIGN KEY (gate_hash, voyage_reservation_id) REFERENCES voyage_reservation(gate_hash, id),
    CONSTRAINT fk_lost_item_return_client FOREIGN KEY (gate_hash, client_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_lost_item_return_driver FOREIGN KEY (gate_hash, driver_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_lost_item_return_state CHECK (state IN ('asked','found','not_found','priced','paid','on_way','arrived','disputed',
        'delivered','refunded','cancelled')),
    CONSTRAINT ck_lost_item_return_live CHECK ((live_marker IS NULL AND state IN ('refunded','cancelled'))
        OR (live_marker IS NOT NULL AND live_marker=1 AND state NOT IN ('refunded','cancelled'))),
    CONSTRAINT ck_lost_item_return_trip CHECK ((reservation_kind='ride' AND ride_reservation_id IS NOT NULL AND voyage_reservation_id IS NULL)
        OR (reservation_kind='voyage' AND voyage_reservation_id IS NOT NULL AND ride_reservation_id IS NULL)),
    CONSTRAINT ck_lost_item_return_people CHECK (client_account_id<>driver_account_id),
    CONSTRAINT ck_lost_item_return_price CHECK ((price_xaf IS NULL AND commission_xaf IS NULL AND driver_xaf IS NULL)
        OR (price_xaf IS NOT NULL AND commission_xaf IS NOT NULL AND driver_xaf IS NOT NULL AND price_xaf>0
            AND price_xaf=commission_xaf+driver_xaf)),
    CONSTRAINT ck_lost_item_return_paid CHECK (state NOT IN ('priced','paid','on_way','arrived','disputed','delivered','refunded')
        OR price_xaf IS NOT NULL),
    CONSTRAINT ck_lost_item_return_money CHECK ((state IN ('paid','on_way','arrived','disputed','delivered','refunded'))=(paid_at IS NOT NULL)),
    CONSTRAINT ck_lost_item_return_ended CHECK ((state IN ('delivered','refunded','cancelled'))=(ended_at IS NOT NULL)),
    CONSTRAINT ck_lost_item_return_erased CHECK (state NOT IN ('delivered','refunded','cancelled')
        OR (start_cipher IS NULL AND place_cipher IS NULL AND code_cipher IS NULL)),
    CONSTRAINT ck_lost_item_return_tries CHECK (code_failures<=10),
    INDEX ix_lost_item_return_client (gate_hash, client_account_id, state),
    INDEX ix_lost_item_return_driver (gate_hash, driver_account_id, state),
    INDEX ix_lost_item_return_state (gate_hash, state, changed_at)
) ENGINE=InnoDB;

-- The payment service pays it as it pays a ride: the client's money is kept until the object is handed over.
ALTER TABLE payment DROP CHECK ck_payment_purpose,
    ADD CONSTRAINT ck_payment_purpose CHECK (purpose IN ('ride','voyage','subscription','topup','return'));
