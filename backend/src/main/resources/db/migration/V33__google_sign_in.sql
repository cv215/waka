-- Connexion par Google (fondateur, 3 decembre 2026) : un compte s'ouvre par son numero, par son compte Google, ou les
-- deux relies. Jamais ni l'un ni l'autre. Seule une empreinte du compte Google est gardee (jamais l'adresse e-mail).
ALTER TABLE identity_account
    MODIFY phone_lookup_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    MODIFY phone_verified_at DATETIME(6) NULL,
    ADD COLUMN google_lookup_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN google_linked_at DATETIME(6) NULL,
    ADD CONSTRAINT uq_identity_google UNIQUE (google_lookup_mac),
    ADD CONSTRAINT ck_identity_account_way CHECK (
        (phone_lookup_mac IS NOT NULL OR google_lookup_mac IS NOT NULL)
        AND ((phone_lookup_mac IS NULL) = (phone_verified_at IS NULL))
        AND ((google_lookup_mac IS NULL) = (google_linked_at IS NULL)));

-- Une session Google ne vient pas d'un code SMS : ses colonnes de code restent vides et sa source l'indique.
ALTER TABLE identity_session
    MODIFY source_challenge_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    MODIFY source_proof_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN source_kind VARCHAR(6) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'PHONE',
    ADD CONSTRAINT ck_session_source CHECK (
        (source_kind = 'PHONE' AND source_challenge_id IS NOT NULL AND source_proof_id IS NOT NULL)
        OR (source_kind = 'GOOGLE' AND source_challenge_id IS NULL AND source_proof_id IS NULL));

-- Chaque jeton Google ne sert qu'une fois, jusqu'a son expiration (une heure chez Google).
CREATE TABLE identity_google_token_use (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    expires_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, token_mac),
    CONSTRAINT fk_google_token_gate FOREIGN KEY (gate_hash) REFERENCES identity_session_gate(gate_hash),
    INDEX ix_google_token_expiry (gate_hash, expires_at)
) ENGINE=InnoDB;
