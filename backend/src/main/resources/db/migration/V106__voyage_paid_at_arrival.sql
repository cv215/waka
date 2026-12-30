-- Fondateur, 22 décembre 2026 : « le chauffeur, lui, n'est pas encore crédité, jusqu'à ce qu'il dépose le passager
-- effectivement à destination » ; « 30 % de sa part » à la montée pour le carburant ; sans réponse du passager, le reste
-- « après 4 heures ».
-- Une place « boarded » dont ended_at est vide : le passager est à bord, l'argent attend. advance_xaf : ce que le chauffeur a
-- déjà reçu à la montée. arrival_declared_at : il a dit être arrivé ; arrival_due_at : à partir de quand le reste est payé tout
-- seul ; arrival_asked_at : le passager a été prévenu sur son téléphone, une fois ; arrival_confirmed_at : il a confirmé. Les places d'avant ont toutes ended_at : elles sont déjà réglées, rien ne
-- change pour elles et aucune ligne n'est modifiée.
-- Un passager monté puis remboursé garde la date de sa montée.
ALTER TABLE voyage_reservation
    ADD COLUMN advance_xaf INT NULL,
    ADD COLUMN arrival_declared_at DATETIME(6) NULL,
    ADD COLUMN arrival_due_at DATETIME(6) NULL,
    ADD COLUMN arrival_asked_at DATETIME(6) NULL,
    ADD COLUMN arrival_confirmed_at DATETIME(6) NULL,
    DROP CHECK ck_voyage_reservation_boarded,
    ADD CONSTRAINT ck_voyage_reservation_boarded CHECK ((state <> 'boarded' OR boarded_at IS NOT NULL)
        AND (boarded_at IS NULL OR state IN ('boarded', 'cancelled_by_driver'))),
    ADD CONSTRAINT ck_voyage_reservation_advance CHECK (advance_xaf IS NULL OR (advance_xaf >= 0 AND advance_xaf <= total_xaf
        AND boarded_at IS NOT NULL)),
    ADD CONSTRAINT ck_voyage_reservation_arrival CHECK ((arrival_declared_at IS NULL) = (arrival_due_at IS NULL)
        AND (arrival_due_at IS NULL OR arrival_due_at >= arrival_declared_at)
        AND (arrival_declared_at IS NULL OR boarded_at IS NOT NULL)
        AND (arrival_asked_at IS NULL OR boarded_at IS NOT NULL)
        AND (arrival_confirmed_at IS NULL OR boarded_at IS NOT NULL));
-- Le lieu exact où le chauffeur attend tous ses passagers à un arrêt, qu'il peut préciser ou changer après la publication, et
-- la prise à domicile qu'un passager demande pour sa place payée. Chiffrés : un domicile n'est lu que par le chauffeur de ce
-- voyage et par ce passager. Une demande refusée ou terminée perd son adresse.
CREATE TABLE voyage_meeting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voyage_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    stop_index TINYINT NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    place_cipher VARBINARY(1024) NOT NULL,
    changes TINYINT UNSIGNED NOT NULL DEFAULT 1,
    set_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, voyage_id, stop_index),
    CONSTRAINT fk_voyage_meeting_stop FOREIGN KEY (gate_hash, voyage_id, stop_index)
        REFERENCES voyage_stop(gate_hash, voyage_id, stop_index) ON DELETE CASCADE,
    CONSTRAINT ck_voyage_meeting_changes CHECK (changes BETWEEN 1 AND 10)
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE TABLE voyage_pickup (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reservation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    state VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    place_cipher VARBINARY(1024) NULL,
    asks TINYINT UNSIGNED NOT NULL DEFAULT 1,
    asked_at DATETIME(6) NOT NULL,
    answered_at DATETIME(6) NULL,
    pickup_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, reservation_id),
    CONSTRAINT fk_voyage_pickup_seat FOREIGN KEY (gate_hash, reservation_id) REFERENCES voyage_reservation(gate_hash, id) ON DELETE CASCADE,
    CONSTRAINT ck_voyage_pickup_state CHECK (state IN ('asked', 'accepted', 'refused', 'withdrawn')),
    CONSTRAINT ck_voyage_pickup_answer CHECK ((state IN ('accepted', 'refused')) = (answered_at IS NOT NULL)
        AND (state = 'accepted') = (pickup_at IS NOT NULL)),
    CONSTRAINT ck_voyage_pickup_asks CHECK (asks BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
