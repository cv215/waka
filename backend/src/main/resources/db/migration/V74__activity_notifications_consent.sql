-- Founder, 13 December 2026, after the security review of the activity notifications.
-- « Activité et bons plans » (push_reminders) now leaves only after the person's yes: the sheet's « Activer », shown once
-- after a first useful action, or the switch in Compte. Until now it was on by default and meant a weekly reminder at most;
-- that reminder by notification is retired, so nobody moves to several notifications a day without being asked again.
ALTER TABLE notification_preference ALTER COLUMN push_reminders SET DEFAULT 0;
UPDATE notification_preference SET push_reminders = 0 WHERE push_reminders = 1;

-- One turn-off per person and per day at most in the founder's counts, under a keyed hash that names nobody.
ALTER TABLE activity_notification_optout
    ADD COLUMN day_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD CONSTRAINT uq_activity_optout_day UNIQUE (gate_hash, day_mac),
    ADD CONSTRAINT ck_activity_optout_day_mac CHECK (day_mac IS NULL OR day_mac REGEXP '^[0-9a-f]{64}$');
