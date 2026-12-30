-- Fondateur, 30 decembre 2026 : « il faut ramener le VIP au prix de yango », puis par formulaire « yango + 50f » et « 700 F au
-- minimum » pour un petit trajet, les places gardant leur prix.
-- launch-v11 reprend launch-v10 : memes tranches, memes places, memes bonus de parrainage. Seul le VIP change.
-- Reference : tarif Eco de Yango lu le 30 decembre 2026 sur ses pages officielles, valable jusqu'au 5 janvier 2027, hors
-- majoration. Yaounde : 450 F jusqu'a 1,3 km et 4 min, puis 88 F/km et 25 F/min. Douala : 430 F jusqu'a 1,8 km et 5 min, puis
-- 90 F/km et 25 F/min. On retient la moins chere des deux villes au debut de la tranche, arrondie aux 50 F superieurs comme
-- chez Yango, a 25 km/h jusqu'a 10,3 km puis a 30 km/h, jamais moins que la tranche d'avant ; puis 50 F de plus. C'est un
-- calcul, pas un prix releve dans l'application Yango.
-- Le chauffeur garde 85 % : base_vip_price_xaf est NULL (le VIP n'a pas monte) et vip_rule_unit_price_xaf vaut 240, la valeur
-- pour laquelle la regle R03, V x (240 + 300) / (15 x 240), donne exactement 15 % du prix.
-- Un devis ou une course deja faits gardent leur prix. Aucune ligne d'argent, aucun droit ici.
INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent)
SELECT 'launch-v11', currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent
FROM fare_schedule WHERE version = 'launch-v10';

INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf, vip_rule_unit_price_xaf)
VALUES
    ('launch-v11', 'B01', 0, 1000, 0, 300, 700, 150, NULL, 240),
    ('launch-v11', 'B02', 1000, 1900, 0, 300, 700, 170, NULL, 240),
    ('launch-v11', 'B03', 1900, 2700, 0, 350, 700, 190, NULL, 240),
    ('launch-v11', 'B04', 2700, 3600, 0, 420, 700, 230, NULL, 240),
    ('launch-v11', 'B05', 3600, 4400, 0, 520, 750, 280, NULL, 240),
    ('launch-v11', 'B06', 4400, 5300, 0, 580, 900, 320, NULL, 240),
    ('launch-v11', 'B07', 5300, 6100, 0, 660, 1000, 370, NULL, 240),
    ('launch-v11', 'B08', 6100, 7000, 0, 760, 1150, 420, NULL, 240),
    ('launch-v11', 'B09', 7000, 7800, 0, 800, 1250, 400, NULL, 240),
    ('launch-v11', 'B10', 7800, 8600, 0, 800, 1400, 400, NULL, 240),
    ('launch-v11', 'B11', 8600, 9400, 0, 800, 1500, 400, NULL, 240),
    ('launch-v11', 'B12', 9400, 10000, 0, 800, 1650, 400, NULL, 240),
    ('launch-v11', 'B13', 10000, 10300, 0, 900, 1700, 450, NULL, 240),
    ('launch-v11', 'B14', 10300, 11100, 0, 900, 1700, 450, NULL, 240),
    ('launch-v11', 'B15', 11100, 12200, 0, 900, 1750, 450, NULL, 240),
    ('launch-v11', 'B16', 12200, 13400, 0, 900, 1950, 450, NULL, 240),
    ('launch-v11', 'B17', 13400, 14500, 0, 900, 2100, 450, NULL, 240),
    ('launch-v11', 'B18', 14500, 15000, 0, 900, 2250, 450, NULL, 240),
    ('launch-v11', 'B19', 15000, 15600, 0, 998, 2300, 500, NULL, 240),
    ('launch-v11', 'B20', 15600, 16800, 0, 998, 2400, 500, NULL, 240),
    ('launch-v11', 'B21', 16800, 17900, 0, 998, 2550, 500, NULL, 240),
    ('launch-v11', 'B22', 17900, 19000, 0, 998, 2700, 500, NULL, 240),
    ('launch-v11', 'B23', 19000, 20100, 0, 998, 2900, 500, NULL, 240),
    ('launch-v11', 'B24', 20100, 21000, 0, 998, 3050, 500, NULL, 240),
    ('launch-v11', 'B25', 21000, 21200, 0, 1100, 3150, 550, NULL, 240),
    ('launch-v11', 'B26', 21200, 22300, 0, 1100, 3200, 550, NULL, 240),
    ('launch-v11', 'B27', 22300, 23400, 0, 1100, 3350, 550, NULL, 240),
    ('launch-v11', 'B28', 23400, 24500, 0, 1100, 3500, 550, NULL, 240),
    ('launch-v11', 'B29', 24500, 25000, 0, 1100, 3650, 550, NULL, 240),
    ('launch-v11', 'B30', 25000, 25600, 0, 1180, 3700, 590, NULL, 240),
    ('launch-v11', 'B31', 25600, 26700, 0, 1180, 3800, 590, NULL, 240),
    ('launch-v11', 'B32', 26700, 27800, 0, 1180, 3950, 590, NULL, 240),
    ('launch-v11', 'B33', 27800, 28900, 0, 1180, 4100, 590, NULL, 240),
    ('launch-v11', 'B34', 28900, 30000, 0, 1180, 4250, 590, NULL, 240),
    ('launch-v11', 'B35', 30000, 30001, 0, 1250, 4400, 626, NULL, 240),
    ('launch-v11', 'B36', 30001, 31100, 0, 1250, 4400, 626, NULL, 240),
    ('launch-v11', 'B37', 31100, 32200, 0, 1250, 4550, 626, NULL, 240),
    ('launch-v11', 'B38', 32200, 33300, 0, 1250, 4750, 626, NULL, 240),
    ('launch-v11', 'B39', 33300, 34400, 0, 1250, 4900, 626, NULL, 240),
    ('launch-v11', 'B40', 34400, 35500, 0, 1250, 5050, 626, NULL, 240),
    ('launch-v11', 'B41', 35500, 36000, 0, 1250, 5200, 626, NULL, 240),
    ('launch-v11', 'B42', 36000, 36600, 0, 1320, 5250, 660, NULL, 240),
    ('launch-v11', 'B43', 36600, 37700, 0, 1320, 5350, 660, NULL, 240),
    ('launch-v11', 'B44', 37700, 38800, 0, 1320, 5500, 660, NULL, 240),
    ('launch-v11', 'B45', 38800, 39900, 0, 1320, 5650, 660, NULL, 240),
    ('launch-v11', 'B46', 39900, 41000, 0, 1320, 5800, 660, NULL, 240),
    ('launch-v11', 'B47', 41000, 42100, 0, 1390, 5950, 696, NULL, 240),
    ('launch-v11', 'B48', 42100, 43200, 0, 1390, 6100, 696, NULL, 240),
    ('launch-v11', 'B49', 43200, 44300, 0, 1390, 6250, 696, NULL, 240),
    ('launch-v11', 'B50', 44300, 45400, 0, 1390, 6400, 696, NULL, 240),
    ('launch-v11', 'B51', 45400, 46000, 0, 1390, 6550, 696, NULL, 240),
    ('launch-v11', 'B52', 46000, 46500, 0, 1460, 6650, 730, NULL, 240),
    ('launch-v11', 'B53', 46500, 47600, 0, 1460, 6750, 730, NULL, 240),
    ('launch-v11', 'B54', 47600, 48700, 0, 1460, 6900, 730, NULL, 240),
    ('launch-v11', 'B55', 48700, 49800, 0, 1460, 7050, 730, NULL, 240),
    ('launch-v11', 'B56', 49800, 50900, 0, 1460, 7200, 730, NULL, 240),
    ('launch-v11', 'B57', 50900, 51000, 0, 1460, 7350, 730, NULL, 240),
    ('launch-v11', 'B58', 51000, 52000, 0, 1530, 7350, 766, NULL, 240),
    ('launch-v11', 'B59', 52000, 53100, 0, 1530, 7500, 766, NULL, 240),
    ('launch-v11', 'B60', 53100, 54200, 0, 1530, 7650, 766, NULL, 240),
    ('launch-v11', 'B61', 54200, 55300, 0, 1530, 7800, 766, NULL, 240),
    ('launch-v11', 'B62', 55300, 56000, 0, 1530, 7950, 766, NULL, 240),
    ('launch-v11', 'B63', 56000, 56400, 0, 1600, 8050, 800, NULL, 240),
    ('launch-v11', 'B64', 56400, 57500, 0, 1600, 8100, 800, NULL, 240),
    ('launch-v11', 'B65', 57500, 58600, 0, 1600, 8250, 800, NULL, 240),
    ('launch-v11', 'B66', 58600, 59700, 0, 1600, 8400, 800, NULL, 240),
    ('launch-v11', 'B67', 59700, 60000, 1, 1600, 8550, 800, NULL, 240);

-- Les prix choisis depuis l'administration, s'il y en a : les nouveaux passent en vente pour tous, et « Revenir aux prix
-- d'avant » ne ramene pas au VIP que le fondateur remplace. Sans ligne, le serveur vend deja launch-v11.
UPDATE fare_choice SET version = 'launch-v11', previous_version = 'launch-v11', changed_at = UTC_TIMESTAMP(6);
