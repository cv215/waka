-- Fondateur, 20 décembre 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur
-- compris aussi ») : la carte des passagers et celle des chauffeurs, Google ou la carte Ouimoon (MapLibre et notre moteur).
-- Pas de ligne veut dire Google. Une ligne par public, changée seulement par le fondateur ; chaque changement est gardé à
-- part, jamais modifié ni effacé. Aucune ligne n'est ajoutée ici, et aucune ligne d'argent, de droit ou de poste.
CREATE TABLE maps_choice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    audience VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    previous_provider VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, audience),
    CONSTRAINT ck_maps_choice_audience CHECK (audience IN ('passengers', 'drivers')),
    CONSTRAINT ck_maps_choice_provider CHECK (provider IN ('google', 'ouimoon')),
    CONSTRAINT ck_maps_choice_previous CHECK (previous_provider IS NULL OR previous_provider IN ('google', 'ouimoon'))
) ENGINE=InnoDB;

-- Chaque changement, dans l'ordre : la clé d'idempotence du fondateur (empreinte) rend le même changement rejoué une seule
-- fois, et les 20 changements par jour au plus se comptent ici.
CREATE TABLE maps_choice_change (
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    audience VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT uq_maps_choice_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT ck_maps_choice_change_audience CHECK (audience IN ('passengers', 'drivers')),
    CONSTRAINT ck_maps_choice_change_provider CHECK (provider IN ('google', 'ouimoon')),
    INDEX ix_maps_choice_change_day (gate_hash, changed_at)
) ENGINE=InnoDB;
