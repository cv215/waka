-- Fondateur, 22 décembre 2026 : « l'heure d'arrivée devrait être calculée par l'app directement (la map) [...] juste indiquer
-- la durée de l'escale [...] un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une
-- escale ». Un arrêt choisi dans notre liste de lieux garde ce lieu et son point ; son arrivée et la durée de l'escale
-- viennent du calcul du serveur. planned_at garde son sens (l'heure où la voiture quitte l'arrêt, l'arrivée pour le dernier) :
-- toutes les règles d'argent lisent la même heure qu'avant. arrived_at et left_at sont ce que le chauffeur déclare en route.
-- Les voyages publiés avant restent tels quels : toutes les nouvelles colonnes sont vides pour eux.
ALTER TABLE voyage_stop
    ADD COLUMN place_id VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN latitude DECIMAL(9,6) NULL,
    ADD COLUMN longitude DECIMAL(9,6) NULL,
    ADD COLUMN arrives_at DATETIME(6) NULL,
    ADD COLUMN wait_minutes SMALLINT NULL,
    ADD COLUMN arrived_at DATETIME(6) NULL,
    ADD COLUMN left_at DATETIME(6) NULL,
    ADD CONSTRAINT ck_voyage_stop_wait CHECK (wait_minutes IS NULL OR wait_minutes IN (0, 15, 30, 45, 60, 90, 120)),
    ADD CONSTRAINT ck_voyage_stop_point CHECK ((latitude IS NULL) = (longitude IS NULL)),
    ADD CONSTRAINT ck_voyage_stop_arrives CHECK (arrives_at IS NULL OR arrives_at <= planned_at),
    ADD CONSTRAINT ck_voyage_stop_declared CHECK (left_at IS NULL OR arrived_at IS NOT NULL AND left_at >= arrived_at);

-- Une seule annonce de retard par escale au plus, quoi que le chauffeur touche.
CREATE TABLE voyage_late_notice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voyage_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    stop_index TINYINT NOT NULL,
    sent_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, voyage_id, stop_index),
    CONSTRAINT fk_voyage_late_notice_voyage FOREIGN KEY (gate_hash, voyage_id) REFERENCES voyage(gate_hash, id) ON DELETE CASCADE,
    CONSTRAINT ck_voyage_late_notice_index CHECK (stop_index BETWEEN 1 AND 4)
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
