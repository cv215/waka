-- Audit du 21 décembre 2026 : un chauffeur pouvait déclarer « absent » un passager payé sans être venu au rendez-vous.
-- waited_from et waited_until : depuis quand et jusqu'à quand le serveur a vu la voiture à cet arrêt, par ses positions
-- (des heures seulement, jamais un lieu : la position elle-même s'efface comme avant). Vides quand elle n'y a pas été vue,
-- ou quand elle en est repartie avant la fin de l'attente.
-- absence_claimed_at : le chauffeur a voulu déclarer ce passager absent sans cette preuve. Sa place n'est alors plus payée
-- toute seule un jour après l'arrivée : l'assistance décide. Aucune ligne existante ne change.
ALTER TABLE voyage_stop
    ADD COLUMN waited_from DATETIME(6) NULL,
    ADD COLUMN waited_until DATETIME(6) NULL,
    ADD CONSTRAINT ck_voyage_stop_waited CHECK ((waited_from IS NULL) = (waited_until IS NULL)
        AND (waited_until IS NULL OR waited_until >= waited_from));
ALTER TABLE voyage_reservation
    ADD COLUMN absence_claimed_at DATETIME(6) NULL;
