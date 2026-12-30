-- K109. Fondateur, 30 décembre 2026 : « voulez-vous mettre le code promo de parrainage de la personne ? Directement au
-- début », « s'il a refusé de le faire, on ne lui pose pas la question », « la question est reposée au moment de prendre sa
-- première course », puis « il y a un onglet dédié ».

-- La réponse qui arrête la question : « NONE », pas de code ; « LATER », plus tard, dit à la première course. Une seule ligne
-- par compte, jamais changée. L'onglet, lui, reste ouvert tant qu'un code peut encore être donné (referral_link et R12).
CREATE TABLE sponsor_question (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    answer VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    answered_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_sponsor_question_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_sponsor_question_answer CHECK (answer IN ('NONE','LATER'))
) ENGINE=InnoDB;
