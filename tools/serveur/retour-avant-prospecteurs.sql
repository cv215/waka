-- Revenir a un programme d'avant les prospecteurs (avant V136). Ce programme ne sait pas lire la fonction PROSPECTION, meme
-- retiree depuis longtemps : toute la page de l'equipe et des acces s'arreterait. Ce fichier met donc ces lignes de cote, sans
-- rien perdre ; retour-des-prospecteurs.sql les remet le jour ou le nouveau programme revient.
--   1. sudo systemctl stop waka
--   2. sudo mysql waka_prod < retour-avant-prospecteurs.sql
--   3. remettre l'ancien programme, l'ancienne administration et l'ancien site ensemble, puis sudo systemctl start waka
-- Pendant ce temps : les prospecteurs n'entrent plus dans l'administration, leurs codes et leurs inscrits restent comptes, et leur
-- code de parrain remarche. Une personne en pause reste sans acces ; l'ancien programme ne dit pas pourquoi.
-- Le relancer ne fait rien de plus. S'il s'arrete sur « ARRET_lancer_d_abord_retour-des-prospecteurs », des lignes d'une fois
-- precedente attendent encore : lancer d'abord l'autre fichier, puis celui-ci.
CREATE TABLE IF NOT EXISTS attente_prospecteurs_acces LIKE admin_grant;
CREATE TABLE IF NOT EXISTS attente_prospecteurs_postes LIKE admin_staff_post;
CREATE TABLE IF NOT EXISTS attente_prospecteurs_invitations LIKE admin_invitation;
-- Combien de fois le poste de chacun a change : un sceau ne vaut que pour son tour.
CREATE TABLE IF NOT EXISTS attente_prospecteurs_tours (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    tours INT NOT NULL,
    PRIMARY KEY (gate_hash, account_id)
) ENGINE=InnoDB;

SET @deja = (SELECT COUNT(*) FROM attente_prospecteurs_acces) + (SELECT COUNT(*) FROM attente_prospecteurs_postes)
    + (SELECT COUNT(*) FROM attente_prospecteurs_invitations);
SET @neuves = (SELECT COUNT(*) FROM admin_grant WHERE admin_function = 'PROSPECTION') + (SELECT COUNT(*) FROM admin_staff_post WHERE post = 'PROSPECTEUR')
    + (SELECT COUNT(*) FROM admin_invitation WHERE post = 'PROSPECTEUR');
SET @suite = IF(@deja > 0 AND @neuves > 0, 'SELECT 1 FROM `ARRET_lancer_d_abord_retour-des-prospecteurs`', 'DO 0');
PREPARE suite FROM @suite;
EXECUTE suite;
DEALLOCATE PREPARE suite;

START TRANSACTION;
INSERT IGNORE INTO attente_prospecteurs_tours SELECT p.gate_hash, p.account_id, (SELECT COUNT(*) FROM money_seal s WHERE s.gate_hash = p.gate_hash
    AND s.kind = 'POST_TURN' AND s.item_id = p.account_id) FROM admin_staff_post p WHERE p.post = 'PROSPECTEUR';
INSERT IGNORE INTO attente_prospecteurs_acces SELECT * FROM admin_grant WHERE admin_function = 'PROSPECTION';
INSERT IGNORE INTO attente_prospecteurs_postes SELECT * FROM admin_staff_post WHERE post = 'PROSPECTEUR';
INSERT IGNORE INTO attente_prospecteurs_invitations SELECT * FROM admin_invitation WHERE post = 'PROSPECTEUR';
DELETE FROM admin_grant WHERE admin_function = 'PROSPECTION';
DELETE FROM admin_staff_post WHERE post = 'PROSPECTEUR';
DELETE FROM admin_invitation WHERE post = 'PROSPECTEUR';
COMMIT;

SELECT (SELECT COUNT(*) FROM attente_prospecteurs_acces) AS acces_de_cote, (SELECT COUNT(*) FROM attente_prospecteurs_postes) AS postes_de_cote,
       (SELECT COUNT(*) FROM attente_prospecteurs_invitations) AS invitations_de_cote;
