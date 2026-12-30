-- Founder, 7 December 2026: « juste la localisation (la ville) [...] de ceux qui se connecte et quels comptes ils ont
-- créé [...] bleu pour les chauffeurs et vert pour les passagers ». The squares of about 1 km (V59) give way to the town:
-- the phone sends the town it is in, never its point; without it, the departure of the person's ride gives the town.
DROP TABLE connection_zone;

-- The person's latest town, for the map of the last 30 days. Short: removed 30 days after it was last seen, and at once
-- when the account is closed. counted_on and counted_city say when and where the person was last counted in the
-- anonymous counts below, so that one person counts once a day in a town.
CREATE TABLE connection_city (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    city_code VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    source VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seen_at DATETIME(6) NOT NULL,
    counted_on DATE NULL,
    counted_city VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_connection_city_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_connection_city_source CHECK (source IN ('gps', 'ride')),
    CONSTRAINT ck_connection_city_code CHECK (city_code REGEXP '^[A-Z]{2,16}$'),
    INDEX ix_connection_city_seen (gate_hash, seen_at)
);

-- Founder, 7 December 2026: « pour toujours c'est pas un tracking du compte de facon individuel c'est un tracking
-- annonyme ». Kept for ever, and for that tied to no account: a day (Douala time), a town, a kind of account and how
-- many people. Nothing here leads back to a person.
CREATE TABLE connection_city_day (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    day DATE NOT NULL,
    city_code VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(9) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    people INT UNSIGNED NOT NULL,
    PRIMARY KEY (gate_hash, day, city_code, kind),
    CONSTRAINT ck_connection_city_day_kind CHECK (kind IN ('driver', 'passenger')),
    CONSTRAINT ck_connection_city_day_code CHECK (city_code REGEXP '^[A-Z]{2,16}$'),
    CONSTRAINT ck_connection_city_day_people CHECK (people > 0)
);
