-- Founder, 4 and 5 December 2026: « que l'app envoie les messages aux chauffeurs aux alentours lorsque le client fait
-- une annonce, pareil pour le covoiturage interurbain ». The driver chosen for a ride is alerted on his phone even when
-- it is locked; when nobody online can take the client, drivers who went offline nearby are invited to come online;
-- a client may publish an intercity request, which reaches the drivers who make that trip.

-- The driver's switch for « courses près de moi » (on unless he turns it off).
CREATE TABLE driver_alert_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    nearby_alerts TINYINT NOT NULL DEFAULT 1,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_driver_alert_setting_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_driver_alert_setting CHECK (nearby_alerts IN (0, 1))
) ENGINE=InnoDB;

-- Where a driver was when he went offline, to about 1 km (a cell of 0.01 degree), kept 12 hours, never his exact
-- position (that one is erased when he goes offline). Removed as soon as he comes online again or turns alerts off.
CREATE TABLE driver_alert_area (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    cell_lat INT NOT NULL,
    cell_lng INT NOT NULL,
    kept_until DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_driver_alert_area_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_driver_alert_area_cell CHECK (cell_lat BETWEEN -9000 AND 9000 AND cell_lng BETWEEN -18000 AND 18000),
    INDEX ix_driver_alert_area_cell (gate_hash, cell_lat, cell_lng, kept_until)
) ENGINE=InnoDB;

-- Every alert sent: to a driver, one per ride search or request; to a client, one per voyage that answers him
-- (« voyage_match »). driver_account_id is the account alerted. Used for the spacing and the daily ceilings.
CREATE TABLE driver_alert_sent (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    driver_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ref_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    sent_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_driver_alert_once UNIQUE (gate_hash, kind, ref_id, driver_account_id),
    CONSTRAINT fk_driver_alert_sent_account FOREIGN KEY (gate_hash, driver_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_driver_alert_kind CHECK (kind IN ('nearby', 'voyage_request', 'voyage_match')),
    INDEX ix_driver_alert_sent_driver (gate_hash, driver_account_id, kind, sent_at)
) ENGINE=InnoDB;

-- One call to the drivers around per ride search, and a ceiling per client and per hour.
CREATE TABLE ride_alert_round (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    search_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    client_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    drivers INT NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, search_id),
    CONSTRAINT fk_ride_alert_round_client FOREIGN KEY (gate_hash, client_account_id) REFERENCES identity_account(gate_hash, id),
    INDEX ix_ride_alert_round_client (gate_hash, client_account_id, created_at)
) ENGINE=InnoDB;

-- A client's intercity request: from one town to another, on a day, for a number of seats. The prices stay the ones
-- the driver sets when he publishes a voyage. The keys are the towns without case nor accents, to match the voyages.
CREATE TABLE voyage_request (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    client_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    from_place VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    to_place VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    from_key VARCHAR(60) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    to_key VARCHAR(60) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    travel_day DATE NOT NULL,
    seats TINYINT NOT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    drivers_alerted INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_voyage_request_key UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_voyage_request_client FOREIGN KEY (gate_hash, client_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_voyage_request_seats CHECK (seats BETWEEN 1 AND 5),
    CONSTRAINT ck_voyage_request_state CHECK (state IN ('open', 'cancelled')),
    CONSTRAINT ck_voyage_request_towns CHECK (from_key <> to_key),
    INDEX ix_voyage_request_trip (gate_hash, state, from_key, to_key, travel_day),
    INDEX ix_voyage_request_client (gate_hash, client_account_id, created_at)
) ENGINE=InnoDB;

-- A published voyage that answers a request: the client is told once per voyage.
CREATE TABLE voyage_request_match (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voyage_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, request_id, voyage_id),
    CONSTRAINT fk_voyage_request_match_request FOREIGN KEY (gate_hash, request_id) REFERENCES voyage_request(gate_hash, id)
) ENGINE=InnoDB;
