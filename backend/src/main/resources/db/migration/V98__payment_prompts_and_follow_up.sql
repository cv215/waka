-- Audit du 21 décembre 2026 (constats 1 et 6). Deux tables à part : les lignes de paiement et de retrait sont scellées, on
-- ne touche pas à leurs tables. Aucune ligne n'est ajoutée ici, et aucune ligne d'argent, de droit ou de poste.

-- Une ligne par demande Mobile Money envoyée sur un téléphone, écrite avec son paiement, pour compter celles d'un compte et
-- celles d'un numéro, tous comptes confondus. Le numéro n'y est jamais : seulement son empreinte à clé, la même pour tous
-- les comptes. Effacée par le serveur après 48 heures ; les paiements d'avant n'en ont pas.
CREATE TABLE payment_prompt (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payment_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    phone_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    asked_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, payment_id),
    INDEX ix_payment_prompt_account (gate_hash, account_id, asked_at),
    INDEX ix_payment_prompt_phone (gate_hash, phone_mac, asked_at),
    INDEX ix_payment_prompt_age (gate_hash, asked_at)
) ENGINE=InnoDB;

-- Quand le serveur a demandé pour la dernière fois au prestataire où en est un paiement ou un retrait en attente : le moins
-- récemment regardé passe devant, pour que des demandes bloquées ne retiennent jamais les autres. Rien ici ne décide de
-- l'état ni de l'argent.
CREATE TABLE payment_follow_up (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    checked_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, kind, item_id),
    CONSTRAINT ck_payment_follow_up_kind CHECK (kind IN ('payment', 'withdrawal')),
    INDEX ix_payment_follow_up_age (gate_hash, checked_at)
) ENGINE=InnoDB;
