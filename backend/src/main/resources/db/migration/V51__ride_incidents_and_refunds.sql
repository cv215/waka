-- E1 and E5 (founder, 5 December 2026). An incident is attached either to a voyage seat (as before) or to a city
-- ride, each kind with its own foreign key and its own "one open incident per reporter" key. Two new categories.
-- FINANCE writes messages in an incident (a refund credited or refused), some read by one party only. A refund
-- that ASSISTANCE decides waits in refund_request until FINANCE credits or refuses it; no money moves here.
-- Existing incidents are voyage incidents (the new column's default). No other row is inserted or changed.

ALTER TABLE incident DROP FOREIGN KEY fk_incident_reservation;

ALTER TABLE incident
    CHANGE COLUMN reservation_id voyage_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN reservation_kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'voyage',
    ADD COLUMN ride_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL;

-- uq_incident_open keeps one open incident per voyage seat and reporter; this key does the same for a city ride.
ALTER TABLE incident
    ADD CONSTRAINT uq_incident_open_ride UNIQUE (gate_hash, ride_reservation_id, reporter_account_id, open_marker),
    ADD INDEX ix_incident_reporter (gate_hash, reporter_account_id, created_at);

ALTER TABLE incident
    ADD CONSTRAINT fk_incident_voyage_reservation FOREIGN KEY (gate_hash, voyage_reservation_id) REFERENCES voyage_reservation(gate_hash, id),
    ADD CONSTRAINT fk_incident_ride_reservation FOREIGN KEY (gate_hash, ride_reservation_id) REFERENCES ride_reservation(gate_hash, id);

ALTER TABLE incident
    ADD CONSTRAINT ck_incident_reservation_kind CHECK (
        (reservation_kind = 'voyage' AND voyage_reservation_id IS NOT NULL AND ride_reservation_id IS NULL)
        OR (reservation_kind = 'ride' AND ride_reservation_id IS NOT NULL AND voyage_reservation_id IS NULL)),
    DROP CHECK ck_incident_category,
    ADD CONSTRAINT ck_incident_category CHECK (category IN ('no_show_dispute', 'safety', 'behaviour', 'payment', 'vehicle',
        'lost_item', 'delay', 'other'));

ALTER TABLE incident_message
    DROP CHECK ck_incident_message_role,
    DROP CHECK ck_incident_message_kind,
    DROP CHECK ck_incident_message_decision;

-- A finance message holds a fixed sentence and up to 1 000 characters of reason: the cipher may be a little longer.
ALTER TABLE incident_message
    MODIFY COLUMN kind VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    MODIFY COLUMN text_cipher VARBINARY(4608) NULL,
    ADD COLUMN audience VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL;

ALTER TABLE incident_message
    ADD CONSTRAINT ck_incident_message_role CHECK (author_role IN ('client', 'driver', 'assistance', 'finance')),
    ADD CONSTRAINT ck_incident_message_kind CHECK (kind IN ('report', 'reply', 'contest', 'decision',
        'refund_granted', 'refund_charged', 'refund_refused')),
    ADD CONSTRAINT ck_incident_message_decision CHECK ((kind = 'decision') = (decision IS NOT NULL AND reason_code IS NOT NULL)),
    -- Only FINANCE writes the refund messages, and FINANCE writes nothing else.
    ADD CONSTRAINT ck_incident_message_finance CHECK ((author_role = 'finance')
        = (kind IN ('refund_granted', 'refund_charged', 'refund_refused'))),
    -- NULL: both parties read it; otherwise only the named party (ASSISTANCE always reads everything).
    ADD CONSTRAINT ck_incident_message_audience CHECK (audience IS NULL OR audience IN ('client', 'driver'));

CREATE TABLE refund_request (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    incident_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voyage_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ride_reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    client_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    driver_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    amount_xaf INT NOT NULL,
    fault VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    pending_marker TINYINT NULL,
    version BIGINT NOT NULL,
    decision_message_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    decided_reason_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    decided_at DATETIME(6) NOT NULL,
    settled_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    settled_reason_code VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NULL,
    settled_at DATETIME(6) NULL,
    settle_request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    settle_payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    driver_taken_xaf INT NULL,
    revenue_taken_xaf INT NULL,
    PRIMARY KEY (gate_hash, id),
    -- At most one request waits per incident: a new decision replaces the one still waiting.
    CONSTRAINT uq_refund_request_pending UNIQUE (gate_hash, incident_id, pending_marker),
    CONSTRAINT uq_refund_request_decision UNIQUE (gate_hash, decision_message_id),
    CONSTRAINT uq_refund_request_settle UNIQUE (gate_hash, settle_request_mac),
    CONSTRAINT fk_refund_request_incident FOREIGN KEY (gate_hash, incident_id) REFERENCES incident(gate_hash, id),
    CONSTRAINT fk_refund_request_decision FOREIGN KEY (gate_hash, decision_message_id) REFERENCES incident_message(gate_hash, id),
    CONSTRAINT fk_refund_request_voyage_reservation FOREIGN KEY (gate_hash, voyage_reservation_id) REFERENCES voyage_reservation(gate_hash, id),
    CONSTRAINT fk_refund_request_ride_reservation FOREIGN KEY (gate_hash, ride_reservation_id) REFERENCES ride_reservation(gate_hash, id),
    CONSTRAINT ck_refund_request_kind CHECK (
        (reservation_kind = 'voyage' AND voyage_reservation_id IS NOT NULL AND ride_reservation_id IS NULL)
        OR (reservation_kind = 'ride' AND ride_reservation_id IS NOT NULL AND voyage_reservation_id IS NULL)),
    CONSTRAINT ck_refund_request_amount CHECK (amount_xaf >= 1),
    CONSTRAINT ck_refund_request_fault CHECK (fault IN ('driver', 'none')),
    CONSTRAINT ck_refund_request_state CHECK (state IN ('pending', 'approved', 'rejected')),
    CONSTRAINT ck_refund_request_pending CHECK ((state = 'pending') = (pending_marker IS NOT NULL)
        AND (pending_marker IS NULL OR pending_marker = 1)),
    CONSTRAINT ck_refund_request_version CHECK (version >= 1),
    CONSTRAINT ck_refund_request_settled CHECK ((state = 'pending') = (settled_at IS NULL)
        AND (settled_at IS NULL) = (settled_by IS NULL)
        AND (state = 'rejected') = (settled_reason_code IS NOT NULL)),
    -- Credited: the driver's part (only when he is at fault) and Ouimoon's part make the whole amount.
    CONSTRAINT ck_refund_request_takings CHECK ((state = 'approved') = (driver_taken_xaf IS NOT NULL AND revenue_taken_xaf IS NOT NULL)
        AND (driver_taken_xaf IS NULL OR (driver_taken_xaf >= 0 AND revenue_taken_xaf >= 0
            AND driver_taken_xaf + revenue_taken_xaf = amount_xaf AND (fault = 'driver' OR driver_taken_xaf = 0)))),
    INDEX ix_refund_request_state (gate_hash, state, decided_at),
    INDEX ix_refund_request_voyage (gate_hash, voyage_reservation_id, state),
    INDEX ix_refund_request_ride (gate_hash, ride_reservation_id, state),
    INDEX ix_refund_request_client (gate_hash, client_account_id, state),
    INDEX ix_refund_request_driver (gate_hash, driver_account_id, state)
) ENGINE=InnoDB;
