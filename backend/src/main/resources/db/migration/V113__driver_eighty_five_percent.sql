-- Fondateur, 25 decembre 2026 : « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », puis dans le
-- formulaire : « 85 % partout » pour les places et « Au moins comme les places » pour le VIP.
-- launch-v9 reprend launch-v8 au franc pres : le client paie le meme prix. commission_ceiling_percent est la part du prix
-- qu'Ouimoon ne depasse jamais : la commission est la plus petite entre celle de launch-v8 et 15 % du prix, arrondie une fois.
-- A 4,5 km, une place : le chauffeur 408 F au lieu de 359 F, Ouimoon 72 F au lieu de 121 F ; un VIP : 892 F au lieu de 877 F.
-- Les VIP longs, ou le chauffeur touchait deja plus, ne bougent pas : aucun chauffeur ne touche moins qu'avant. Les bonus des
-- parrains ne changent pas. Les grilles precedentes n'ont pas de plafond (NULL) : une course deja commandee garde ses parts.
-- Aucune ligne d'argent, aucun droit ici.
ALTER TABLE fare_schedule
    ADD COLUMN commission_ceiling_percent INT NULL,
    ADD CONSTRAINT chk_fare_schedule_ceiling CHECK (commission_ceiling_percent IS NULL OR commission_ceiling_percent BETWEEN 1 AND 100);

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent)
SELECT 'launch-v9', currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, 15
FROM fare_schedule WHERE version = 'launch-v8';

INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf, vip_rule_unit_price_xaf)
SELECT 'launch-v9', band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
       base_vip_price_xaf, vip_rule_unit_price_xaf
FROM fare_band WHERE schedule_version = 'launch-v8';

-- Les prix choisis depuis l'administration, s'il y en a : le client continue de les payer, au franc pres. La meme grille passe
-- en vente avec le plafond, sous son nom suivi de -85 ; launch-v8 devient launch-v9. Les prix d'avant deviennent launch-v9 :
-- le bouton ne ramene jamais aux anciennes parts. Sans ligne, le serveur vend deja launch-v9.
INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent)
SELECT CONCAT(s.version, '-85'), s.currency, s.vip_referral_units, s.seat_payer_referral_xaf, s.seat_driver_referral_xaf, 15
FROM fare_schedule s WHERE s.version <> 'launch-v8' AND s.version IN (SELECT c.version FROM fare_choice c);

INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf, vip_rule_unit_price_xaf)
SELECT CONCAT(b.schedule_version, '-85'), b.band_code, b.lower_metres, b.upper_metres, b.upper_inclusive, b.unit_price_xaf, b.vip_price_xaf,
       b.base_unit_price_xaf, b.base_vip_price_xaf, b.vip_rule_unit_price_xaf
FROM fare_band b WHERE b.schedule_version <> 'launch-v8' AND b.schedule_version IN (SELECT c.version FROM fare_choice c);

UPDATE fare_choice SET version = IF(version = 'launch-v8', 'launch-v9', CONCAT(version, '-85')), previous_version = 'launch-v9',
    changed_at = UTC_TIMESTAMP(6);
