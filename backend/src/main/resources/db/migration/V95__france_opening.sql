-- Fondateur, 20 décembre 2026 : « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet
-- moi de fermer cette possibilité moi meme depuis mon poste admin ». Toute la France métropolitaine ouverte ou fermée, changée
-- par le seul super administrateur (HABILITATIONS) depuis la page des cartes. Pas de ligne veut dire fermé. Chaque changement
-- est gardé à part, jamais modifié ni effacé. Aucune ligne n'est ajoutée ici, et aucune ligne d'argent, de droit ou de poste.
CREATE TABLE region_opening (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    region VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    opened BOOLEAN NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, region),
    CONSTRAINT ck_region_opening_region CHECK (region IN ('france'))
) ENGINE=InnoDB;

-- Chaque changement, dans l'ordre : la clé d'idempotence du fondateur (empreinte) rend le même changement rejoué une seule
-- fois, et les 20 changements par jour au plus se comptent ici.
CREATE TABLE region_opening_change (
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    region VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    opened BOOLEAN NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT uq_region_opening_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT ck_region_opening_change_region CHECK (region IN ('france')),
    INDEX ix_region_opening_change_day (gate_hash, changed_at)
) ENGINE=InnoDB;
