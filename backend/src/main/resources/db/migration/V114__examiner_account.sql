-- Fondateur, 25 decembre 2026 (« Compte d'examen isole ») : le compte que l'examinateur de Google Play ouvre dans Ouimoon
-- Chauffeur. Il voit les ecrans du chauffeur avec une course simulee dans son telephone ; le serveur lui refuse tout ce qui
-- touche une vraie course ou de l'argent. Seul le fondateur l'allume ou l'eteint, depuis la fiche du compte ; jamais pour son
-- propre compte. Aucune ligne n'est ajoutee ici, et aucune ligne d'argent, de droit ou de poste.
CREATE TABLE examiner_account (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    active TINYINT NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_examiner_account_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT fk_examiner_account_by FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_examiner_account_active CHECK (active IN (0, 1)),
    CONSTRAINT ck_examiner_account_not_self CHECK (changed_by <> account_id)
) ENGINE=InnoDB;
