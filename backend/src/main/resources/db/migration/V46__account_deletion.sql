-- Simulation of 5 December 2026 (blocker B2) and founder's decisions of the same day: an account can be deleted from
-- the app (Google Play). It is closed at once (CLOSING: no session, no reminder, no alert, no sign-in by an agent), then
-- erased 30 days later; signing in again within those 30 days cancels the deletion. Erased (DELETED): every way to sign
-- in and every contact detail is gone; money entries stay under the bare account id (A05, step 6).
ALTER TABLE identity_account DROP CHECK ck_identity_account_status;
ALTER TABLE identity_account DROP CHECK ck_identity_account_way;

ALTER TABLE identity_account
    ADD COLUMN deletion_due_at DATETIME(6) NULL,
    ADD COLUMN deleted_at DATETIME(6) NULL;

ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_status CHECK (status IN ('ACTIVE', 'DISABLED', 'CLOSING', 'DELETED'));
ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_closing CHECK ((status = 'CLOSING') = (deletion_due_at IS NOT NULL));
ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_deleted CHECK ((status = 'DELETED') = (deleted_at IS NOT NULL));
-- Same rule as V42, except that an erased account keeps no way to sign in at all.
ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_way CHECK (
    (status = 'DELETED' OR phone_lookup_mac IS NOT NULL OR google_lookup_mac IS NOT NULL OR email_lookup_mac IS NOT NULL)
    AND (status <> 'DELETED' OR (phone_lookup_mac IS NULL AND google_lookup_mac IS NULL AND email_lookup_mac IS NULL AND password_hash IS NULL))
    AND ((phone_lookup_mac IS NULL) = (phone_verified_at IS NULL))
    AND ((google_lookup_mac IS NULL) = (google_linked_at IS NULL))
    AND (email_verified_at IS NULL OR email_lookup_mac IS NOT NULL)
    AND ((email_lookup_mac IS NULL) = (email_cipher IS NULL))
    AND ((email_cipher IS NULL) = (email_key_id IS NULL))
    AND (password_hash IS NULL OR email_lookup_mac IS NOT NULL)
    AND ((password_hash IS NULL) = (password_changed_at IS NULL)));

-- The code sent by e-mail to confirm a deletion.
ALTER TABLE identity_email_code DROP CHECK ck_email_code_purpose;
ALTER TABLE identity_email_code ADD CONSTRAINT ck_email_code_purpose CHECK (purpose IN ('SIGNUP', 'RESET', 'PAYOUT', 'DELETE'));

-- A05 step 5: the register of deletions, without any personal data, so that a restored copy can be erased again.
-- renounce_accepted: the person gave up in writing the small balance left (each pocket under the 2 000 F withdrawal
-- minimum); renounced_xaf: what was actually given up at the erasure, kept in the accounts under its own journal.
CREATE TABLE account_deletion (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    origin VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    renounce_accepted TINYINT NOT NULL DEFAULT 0,
    renounced_xaf INT NOT NULL DEFAULT 0,
    requested_at DATETIME(6) NOT NULL,
    due_at DATETIME(6) NOT NULL,
    settled_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT fk_account_deletion_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_account_deletion_origin CHECK (origin IN ('APP', 'PRIVACY')),
    CONSTRAINT ck_account_deletion_state CHECK (state IN ('closing', 'cancelled', 'erased')),
    CONSTRAINT ck_account_deletion_settled CHECK ((state = 'closing') = (settled_at IS NULL)),
    CONSTRAINT ck_account_deletion_renounced CHECK (renounce_accepted IN (0, 1) AND renounced_xaf >= 0 AND renounced_xaf < 4000
        AND (renounce_accepted = 1 OR renounced_xaf = 0)),
    CONSTRAINT ck_account_deletion_due CHECK (due_at > requested_at),
    INDEX ix_account_deletion_due (gate_hash, state, due_at),
    INDEX ix_account_deletion_account (gate_hash, account_id, state)
) ENGINE=InnoDB;
