-- K101 (founder, 26 December 2026): the documents sent are « ranger et classer et daté et nommé par le nom du chauffeur dans
-- un lot chauffeur + nom de sa ville pareil pour les clients », and for the town: « la ville est prise avec le lieu de
-- connexion et ca reste fixe ». The first town the person connects from once the privacy page says so: written once, never
-- moved after. Nothing is copied from connection_city, whose towns were given to count people only, without a name.
CREATE TABLE filing_city (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    city_code VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    fixed_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_filing_city_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_filing_city_code CHECK (city_code REGEXP '^[A-Z]{2,16}$')
) ENGINE=InnoDB;
