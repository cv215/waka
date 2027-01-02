-- Le programme des prospecteurs (V136) revient apres un retour en arriere : remet ce que retour-avant-prospecteurs.sql a mis de cote.
--   1. sudo systemctl stop waka
--   2. sudo mysql waka_prod < retour-des-prospecteurs.sql
--   3. remettre le nouveau programme, puis sudo systemctl start waka
-- Chaque ligne revient telle quelle : son sceau est encore bon. Ne revient pas comme prospecteur quelqu'un qui a ferme son compte ou
-- recu un autre poste entre-temps ; une invitation ne remplace pas celle envoyee depuis a la meme adresse.
START TRANSACTION;
INSERT INTO admin_staff_post SELECT w.* FROM attente_prospecteurs_postes w
    JOIN identity_account a ON a.gate_hash = w.gate_hash AND a.id = w.account_id AND a.status IN ('ACTIVE','DISABLED')
    LEFT JOIN admin_staff_post p ON p.gate_hash = w.gate_hash AND p.account_id = w.account_id WHERE p.account_id IS NULL;
INSERT INTO admin_grant SELECT w.* FROM attente_prospecteurs_acces w
    LEFT JOIN admin_grant g ON g.gate_hash = w.gate_hash AND g.id = w.id
    LEFT JOIN admin_staff_post p ON p.gate_hash = w.gate_hash AND p.account_id = w.account_id AND p.post = 'PROSPECTEUR'
    WHERE g.id IS NULL AND (w.revoked_at IS NOT NULL OR p.account_id IS NOT NULL);
INSERT IGNORE INTO admin_invitation SELECT * FROM attente_prospecteurs_invitations;
COMMIT;

SELECT (SELECT COUNT(*) FROM admin_grant WHERE admin_function = 'PROSPECTION') AS acces, (SELECT COUNT(*) FROM admin_staff_post WHERE post = 'PROSPECTEUR') AS postes,
       (SELECT COUNT(*) FROM admin_invitation WHERE post = 'PROSPECTEUR') AS invitations;
DROP TABLE attente_prospecteurs_acces, attente_prospecteurs_postes, attente_prospecteurs_invitations;
