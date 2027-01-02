-- Le programme des prospecteurs (V136) revient apres un retour en arriere : remet ce que retour-avant-prospecteurs.sql a mis de cote.
--   1. sudo systemctl stop waka
--   2. sudo mysql waka_prod < retour-des-prospecteurs.sql
--   3. remettre le nouveau programme, puis sudo systemctl start waka
-- Chaque ligne revient telle quelle, avec son sceau. Ne revient pas comme prospecteur quelqu'un qui a ferme son compte, ou dont le
-- poste a change entre-temps (son sceau ne vaut plus) : le dernier tableau donne ces comptes, a nommer de nouveau dans
-- l'administration. Une invitation ne remplace pas celle envoyee depuis a la meme adresse.
-- Le relancer apres une reussite s'arrete a la premiere ligne, sans rien changer.
START TRANSACTION;
INSERT INTO admin_staff_post SELECT w.* FROM attente_prospecteurs_postes w
    JOIN attente_prospecteurs_tours t ON t.gate_hash = w.gate_hash AND t.account_id = w.account_id
    JOIN identity_account a ON a.gate_hash = w.gate_hash AND a.id = w.account_id AND a.status IN ('ACTIVE','DISABLED')
    LEFT JOIN admin_staff_post p ON p.gate_hash = w.gate_hash AND p.account_id = w.account_id
    WHERE p.account_id IS NULL AND t.tours = (SELECT COUNT(*) FROM money_seal s WHERE s.gate_hash = w.gate_hash AND s.kind = 'POST_TURN' AND s.item_id = w.account_id);
-- Un acces encore ouvert ne revient qu'avec le poste qui l'a donne, jamais a cote d'un poste plus recent.
INSERT INTO admin_grant SELECT w.* FROM attente_prospecteurs_acces w
    JOIN identity_account a ON a.gate_hash = w.gate_hash AND a.id = w.account_id
    LEFT JOIN admin_grant g ON g.gate_hash = w.gate_hash AND g.id = w.id
    WHERE g.id IS NULL AND (w.revoked_at IS NOT NULL OR EXISTS (SELECT 1 FROM attente_prospecteurs_postes m JOIN admin_staff_post p
        ON p.gate_hash = m.gate_hash AND p.account_id = m.account_id AND p.post = m.post AND p.assigned_at = m.assigned_at
        WHERE m.gate_hash = w.gate_hash AND m.account_id = w.account_id));
INSERT IGNORE INTO admin_invitation SELECT * FROM attente_prospecteurs_invitations;
COMMIT;

SELECT (SELECT COUNT(*) FROM attente_prospecteurs_postes) AS postes_de_cote,
       (SELECT COUNT(*) FROM attente_prospecteurs_postes w JOIN admin_staff_post p ON p.gate_hash = w.gate_hash AND p.account_id = w.account_id
           AND p.post = w.post AND p.assigned_at = w.assigned_at) AS postes_remis,
       (SELECT COUNT(*) FROM attente_prospecteurs_acces) AS acces_de_cote,
       (SELECT COUNT(*) FROM attente_prospecteurs_acces w JOIN admin_grant g ON g.gate_hash = w.gate_hash AND g.id = w.id) AS acces_remis,
       (SELECT COUNT(*) FROM attente_prospecteurs_invitations) AS invitations_de_cote,
       (SELECT COUNT(*) FROM attente_prospecteurs_invitations w JOIN admin_invitation i ON i.gate_hash = w.gate_hash AND i.id = w.id) AS invitations_remises;
SELECT w.account_id AS compte_a_nommer_de_nouveau FROM attente_prospecteurs_postes w
    LEFT JOIN admin_staff_post p ON p.gate_hash = w.gate_hash AND p.account_id = w.account_id AND p.post = w.post WHERE p.account_id IS NULL;
DROP TABLE attente_prospecteurs_acces, attente_prospecteurs_postes, attente_prospecteurs_invitations, attente_prospecteurs_tours;
