-- Fondateur, 19 décembre 2026 (« Les 4 corrections ») : suspendre un compte et lever la suspension (T40). Une ligne par
-- décision, jamais modifiée ni effacée : qui a décidé, à quel titre, quand, et le motif chiffré (un texte court écrit par
-- l'agent, jamais dans les journaux). Le statut DISABLED du compte reste la seule chose que lisent les autres modules.
-- Aucune ligne d'argent, de droit ou de poste n'est ajoutée ici.
CREATE TABLE account_suspension (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- L'ordre des décisions, même quand deux tombent dans la même microseconde : la dernière fait foi.
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    action VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- FOUNDER : décidée par le fondateur (seul lui peut alors la lever) ; ASSISTANCE : par un agent de l'assistance.
    decided_as VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    decided_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    decided_at DATETIME(6) NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reason_cipher VARBINARY(1536) NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_account_suspension_seq UNIQUE (seq),
    CONSTRAINT uq_account_suspension_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_account_suspension_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_account_suspension_decider FOREIGN KEY (gate_hash, decided_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_account_suspension_action CHECK (action IN ('suspend', 'lift')),
    CONSTRAINT ck_account_suspension_as CHECK (decided_as IN ('FOUNDER', 'ASSISTANCE')),
    -- Personne ne décide pour son propre compte.
    CONSTRAINT ck_account_suspension_not_self CHECK (decided_by <> account_id),
    INDEX ix_account_suspension_account (gate_hash, account_id, seq),
    INDEX ix_account_suspension_decider (gate_hash, decided_by, action, decided_at)
) ENGINE=InnoDB;
