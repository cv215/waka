-- Fondateur, 21 décembre 2026 : « il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des
-- chauffeurs ». La rubrique « Personnes » de l'administration : la liste, la recherche et la fiche d'une personne. Rien de
-- nouveau n'est recueilli ici : la fiche lit ce que le serveur garde déjà.
--
-- 1. Ce que chaque agent du service client a consulté : 60 fiches différentes et 120 pages de liste ou recherches par agent
-- sur 24 heures. Une ligne par page de liste, une ligne par fiche ouverte (la même fiche rouverte dans les 24 heures ne
-- compte qu'une fois). Jamais le texte cherché, un nom ni une adresse ; le journal d'audit garde la trace durable. Les lignes
-- de plus de 24 heures d'un agent sont effacées à sa consultation suivante.
CREATE TABLE people_lookup (
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    agent_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    opened_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    looked_at DATETIME(6) NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT ck_people_lookup_kind CHECK (kind IN ('list', 'sheet')),
    CONSTRAINT ck_people_lookup_opened CHECK ((kind = 'sheet') = (opened_account_id IS NOT NULL)),
    INDEX ix_people_lookup_day (gate_hash, agent_account_id, kind, looked_at)
) ENGINE=InnoDB;

-- 2. Les index de la liste (les plus récents d'abord, par état) et de la fiche (courses conduites, signalements où la personne
-- est mise en cause). Sans eux, chaque fiche lirait toute la table avec 100 000 comptes.
ALTER TABLE identity_account ADD INDEX ix_identity_account_people (gate_hash, status, created_at, id);
ALTER TABLE ride_reservation ADD INDEX ix_ride_reservation_driver (gate_hash, driver_account_id, created_at);
ALTER TABLE incident
    ADD INDEX ix_incident_client (gate_hash, client_account_id),
    ADD INDEX ix_incident_driver (gate_hash, driver_account_id);
-- Aucune ligne n'est ajoutée ici : ni argent, ni droit, ni poste. Les droits du compte du service sont redonnés table par
-- table après chaque migration (tools/serveur/preparer-base.sh).
