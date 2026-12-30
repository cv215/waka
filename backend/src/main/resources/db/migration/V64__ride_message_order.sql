-- Messages of a ride in the order they were sent, even when two share the same instant (found by the test of
-- 9 December 2026): a number that only grows.
ALTER TABLE ride_message
    ADD COLUMN seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    ADD CONSTRAINT uq_ride_message_seq UNIQUE (seq);
