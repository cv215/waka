-- Revenir a un programme d'avant les prospecteurs (avant V136). Ce programme ne sait pas lire la fonction PROSPECTION, meme
-- retiree depuis longtemps : toute la page de l'equipe et des acces s'arreterait. Ce fichier met donc ces lignes de cote, sans
-- rien perdre ; retour-des-prospecteurs.sql les remet le jour ou le nouveau programme revient.
--   1. sudo systemctl stop waka
--   2. sudo mysql waka_prod < retour-avant-prospecteurs.sql
--   3. remettre l'ancien programme, l'ancienne administration et l'ancien site ensemble, puis sudo systemctl start waka
-- Pendant ce temps : les prospecteurs n'entrent plus dans l'administration, leurs codes et leurs inscrits restent comptes, et leur
-- code de parrain remarche. Une personne en pause reste sans acces ; l'ancien programme ne dit pas pourquoi.
-- Le relancer ne fait rien de plus.
CREATE TABLE IF NOT EXISTS attente_prospecteurs_acces LIKE admin_grant;
CREATE TABLE IF NOT EXISTS attente_prospecteurs_postes LIKE admin_staff_post;
CREATE TABLE IF NOT EXISTS attente_prospecteurs_invitations LIKE admin_invitation;

START TRANSACTION;
INSERT IGNORE INTO attente_prospecteurs_acces SELECT * FROM admin_grant WHERE admin_function = 'PROSPECTION';
INSERT IGNORE INTO attente_prospecteurs_postes SELECT * FROM admin_staff_post WHERE post = 'PROSPECTEUR';
INSERT IGNORE INTO attente_prospecteurs_invitations SELECT * FROM admin_invitation WHERE post = 'PROSPECTEUR';
DELETE FROM admin_grant WHERE admin_function = 'PROSPECTION';
DELETE FROM admin_staff_post WHERE post = 'PROSPECTEUR';
DELETE FROM admin_invitation WHERE post = 'PROSPECTEUR';
COMMIT;

SELECT (SELECT COUNT(*) FROM attente_prospecteurs_acces) AS acces_de_cote, (SELECT COUNT(*) FROM attente_prospecteurs_postes) AS postes_de_cote,
       (SELECT COUNT(*) FROM attente_prospecteurs_invitations) AS invitations_de_cote;
