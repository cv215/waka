-- Founder, 9 December 2026: the one who orders sets the base meeting point (the quote's departure); then the client or
-- the driver may propose another, at most 500 m away, which the other accepts or refuses (refused, the point stays).
-- Points are encrypted like every other position (AES-GCM with the ride's key, AAD bound to the ride and the use).
ALTER TABLE ride_reservation
    ADD COLUMN meeting_cipher VARBINARY(256) NULL,
    ADD COLUMN proposal_cipher VARBINARY(256) NULL,
    ADD COLUMN proposal_by VARCHAR(6) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN proposal_at DATETIME(6) NULL,
    ADD COLUMN meeting_changes TINYINT UNSIGNED NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_ride_meeting_proposal CHECK (
        (proposal_cipher IS NULL AND proposal_by IS NULL AND proposal_at IS NULL)
        OR (proposal_cipher IS NOT NULL AND proposal_by IN ('client', 'driver') AND proposal_at IS NOT NULL)),
    ADD CONSTRAINT ck_ride_meeting_changes CHECK (meeting_changes <= 6);
