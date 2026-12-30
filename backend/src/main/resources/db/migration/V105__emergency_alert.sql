-- K82 (audit du 21 décembre 2026) : le bouton « Urgence » prévient aussi l'équipe. Une alerte est un signalement de danger
-- (catégorie « safety », lu par son auteur et l'assistance seulement) d'une classe à part : elle existe à côté d'un
-- signalement ordinaire, et reste unique par réservation et par auteur, même répétée. Aucune ligne n'est ajoutée ni changée.
ALTER TABLE incident
    ADD COLUMN emergency TINYINT(1) NOT NULL DEFAULT 0;

ALTER TABLE incident
    ADD CONSTRAINT ck_incident_emergency CHECK (emergency IN (0, 1) AND (emergency = 0 OR category = 'safety'));

ALTER TABLE incident
    MODIFY COLUMN report_class VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin
        GENERATED ALWAYS AS (IF(emergency = 1, 'alert', IF(category = 'payment', 'payment', 'other'))) STORED NOT NULL;

-- Les appuis d'une alerte : le premier, le dernier, leur nombre, le dernier numéro choisi (« choisi » : le téléphone a
-- préparé l'appel, rien ne prouve qu'il a eu lieu). La dernière position du téléphone, si la personne l'a permise, est
-- chiffrée et effacée 30 jours après avoir été reçue ; position_erased_at dit alors qu'il y en a eu une.
CREATE TABLE emergency_alert (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    incident_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    first_at DATETIME(6) NOT NULL,
    last_at DATETIME(6) NOT NULL,
    presses INT NOT NULL,
    called VARCHAR(3) CHARACTER SET ascii COLLATE ascii_bin NULL,
    last_request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    last_payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    position_cipher VARBINARY(256) NULL,
    position_at DATETIME(6) NULL,
    position_erased_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, incident_id),
    CONSTRAINT uq_emergency_alert_request UNIQUE (gate_hash, last_request_mac),
    CONSTRAINT fk_emergency_alert_incident FOREIGN KEY (gate_hash, incident_id) REFERENCES incident(gate_hash, id) ON DELETE CASCADE,
    CONSTRAINT ck_emergency_alert_presses CHECK (presses >= 1 AND last_at >= first_at),
    CONSTRAINT ck_emergency_alert_called CHECK (called IS NULL OR called IN ('117', '113', '118')),
    CONSTRAINT ck_emergency_alert_position CHECK ((position_cipher IS NULL) = (position_at IS NULL) AND (position_cipher IS NULL) = (key_id IS NULL)
        AND (position_cipher IS NULL OR position_erased_at IS NULL)),
    INDEX ix_emergency_alert_position (gate_hash, position_at)
) ENGINE=InnoDB;
