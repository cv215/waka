-- Founder, 15 December 2026 (« visualisation et estimation du temps de route […] le calcul du temps d'arrivé en temps
-- réelle », « le chauffeur peut faire des poses pipi prévu sur la route et des pause pour manger »).
-- The breaks a driver announces with his voyage: short ones (10 minutes each) and meals (30 minutes each).
ALTER TABLE voyage
    ADD COLUMN short_breaks TINYINT NOT NULL DEFAULT 0,
    ADD COLUMN meal_breaks TINYINT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_voyage_breaks CHECK (short_breaks BETWEEN 0 AND 6 AND meal_breaks BETWEEN 0 AND 3);

-- A voyage on the road. The car's position is encrypted, only the last one is kept, and it is erased when the voyage
-- ends (or when no position comes any more): no trace of the way remains. Only the paid passengers may read it.
-- still_cipher and still_since: where the car last stood still and since when, to count its stops in paused_seconds.
CREATE TABLE voyage_live (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voyage_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    started_at DATETIME(6) NOT NULL,
    ended_at DATETIME(6) NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    position_cipher VARBINARY(512) NULL,
    position_at DATETIME(6) NULL,
    still_cipher VARBINARY(512) NULL,
    still_since DATETIME(6) NULL,
    paused_seconds INT NOT NULL DEFAULT 0,
    reached_index TINYINT NULL,
    reached_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, voyage_id),
    CONSTRAINT fk_voyage_live_voyage FOREIGN KEY (gate_hash, voyage_id) REFERENCES voyage(gate_hash, id) ON DELETE CASCADE,
    CONSTRAINT ck_voyage_live_position CHECK ((position_cipher IS NULL) = (position_at IS NULL)
        AND (still_cipher IS NULL) = (still_since IS NULL) AND (position_cipher IS NULL OR key_id IS NOT NULL)),
    CONSTRAINT ck_voyage_live_ended CHECK (ended_at IS NULL OR position_cipher IS NULL),
    CONSTRAINT ck_voyage_live_paused CHECK (paused_seconds >= 0),
    CONSTRAINT ck_voyage_live_reached CHECK ((reached_index IS NULL) = (reached_at IS NULL) AND (reached_index IS NULL OR reached_index BETWEEN 0 AND 5)),
    INDEX ix_voyage_live_position (gate_hash, position_at)
) ENGINE=InnoDB;
