-- K117. Fondateur, 31 décembre 2026 : « quelle offre peut-on faire pour encourager les gens qui s'inscrivent avec le code de
-- parrainage », puis « c'est à activer manuellement dans l'admin ».

-- Une offre de plus parmi les offres de lancement (V43) : « referred », réservée à qui a donné le code de son parrain. Aucune
-- n'est créée ici : rien ne commence avant que l'équipe l'allume dans l'administration, avec son budget et sa date de fin.
-- Un montant fixe seulement : c'est lui qui est promis, en francs, à la personne parrainée. max_uses vaut 0, comme pour la
-- remise du mois (V107) : une version du serveur qui ne connaît pas cette offre ne la donne alors à personne.
ALTER TABLE promotion
    DROP CHECK ck_promotion_kind,
    ADD CONSTRAINT ck_promotion_kind CHECK (kind IN ('code', 'first_rides', 'monthly', 'referred')),
    DROP CHECK ck_promotion_uses,
    ADD CONSTRAINT ck_promotion_uses CHECK ((kind IN ('monthly', 'referred') AND max_uses IS NOT NULL AND max_uses = 0)
        OR (kind NOT IN ('monthly', 'referred') AND (max_uses IS NULL OR max_uses BETWEEN 1 AND 1000000))),
    ADD CONSTRAINT ck_promotion_referred CHECK (kind <> 'referred' OR discount_kind = 'amount');
