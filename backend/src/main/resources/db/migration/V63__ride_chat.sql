-- Founder, 9 December 2026: messages inside the app between a city ride's client and driver, from the driver's
-- acceptance to the end of the ride, so that no phone number has to circulate. Ready-made or free text (phone numbers,
-- links and e-mail addresses refused by the server) and photos to show where one stands (re-encoded, without
-- metadata, kept in the private file store). Kept 90 days for disputes, then erased.
CREATE TABLE ride_message (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    sender_role VARCHAR(6) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(5) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    text_cipher VARBINARY(2304) NULL,
    photo_file_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    erase_after DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_ride_message_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT uq_ride_message_photo UNIQUE (gate_hash, photo_file_id),
    CONSTRAINT fk_ride_message_ride FOREIGN KEY (gate_hash, reservation_id) REFERENCES ride_reservation(gate_hash, id),
    CONSTRAINT ck_ride_message_sender CHECK (sender_role IN ('client', 'driver')),
    CONSTRAINT ck_ride_message_kind CHECK ((kind = 'text' AND text_cipher IS NOT NULL AND photo_file_id IS NULL)
        OR (kind = 'photo' AND photo_file_id IS NOT NULL AND text_cipher IS NULL)),
    INDEX ix_ride_message_ride (gate_hash, reservation_id, created_at),
    INDEX ix_ride_message_erase (gate_hash, erase_after)
) ENGINE=InnoDB;
