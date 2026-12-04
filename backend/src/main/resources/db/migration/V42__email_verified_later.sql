-- Founder, 4 December 2026 ("plus de code, vérification plus tard"): an account opens at once with its address and a
-- password; the address is verified later, when a forgotten-password or withdrawal-number code reaches it, or by
-- Google. An address may therefore be kept without being verified yet; a verification date still needs an address.
ALTER TABLE identity_account DROP CHECK ck_identity_account_way;

ALTER TABLE identity_account ADD CONSTRAINT ck_identity_account_way CHECK (
    (phone_lookup_mac IS NOT NULL OR google_lookup_mac IS NOT NULL OR email_lookup_mac IS NOT NULL)
    AND ((phone_lookup_mac IS NULL) = (phone_verified_at IS NULL))
    AND ((google_lookup_mac IS NULL) = (google_linked_at IS NULL))
    AND (email_verified_at IS NULL OR email_lookup_mac IS NOT NULL)
    AND ((email_lookup_mac IS NULL) = (email_cipher IS NULL))
    AND ((email_cipher IS NULL) = (email_key_id IS NULL))
    AND (password_hash IS NULL OR email_lookup_mac IS NOT NULL)
    AND ((password_hash IS NULL) = (password_changed_at IS NULL)));
