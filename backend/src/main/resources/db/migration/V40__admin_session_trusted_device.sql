-- The administrative sessions a device reopened: removing the device (or signing out from it) ends them at once,
-- with the sign-in sessions under them, instead of letting them run to their own end.
ALTER TABLE admin_session ADD COLUMN trusted_device_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL;

CREATE INDEX ix_admin_session_device ON admin_session (gate_hash, trusted_device_id);
