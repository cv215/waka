-- Load check of 13 December 2026: each round reads the notifications of the day in one pass (count and last moment per
-- account) instead of once per account. With 2 500 accounts, the per-account reading took more than 5 seconds once the
-- first 2 000 notifications of the day were written.
CREATE INDEX ix_activity_sent_day ON activity_notification_sent (gate_hash, slot_day, account_id, created_at);
