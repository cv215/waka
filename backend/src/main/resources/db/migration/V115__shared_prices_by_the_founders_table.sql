-- Fondateur, 26 decembre 2026 : « on refais le calcul sur cette base pour le partage », avec son tableau, prix d'une place :
-- de 7 a 9 km 800 F, de 10 a 14 km 900 F, de 15 a 20 km 998 F, de 21 a 25 km 1 100 F, de 25 a 29 km 1 180 F, de 30 a 35 km
-- 1 250 F. Apres 35 km, par formulaire : « Continuer ton rythme », 70 F de plus tous les 5 km (1 320 F a 36 km, 1 600 F de 56
-- a 60 km). « 7 a 9 km » va jusqu'a 9,999 km : aucun trou entre deux lignes. 25 km est ecrit deux fois : 1 180 F des 25 km.
-- launch-v10 reprend launch-v9. Sous 7 km, rien ne change. Au-dela, seule la place change : le VIP garde son prix et ses parts
-- a chaque distance (vip_rule_unit_price_xaf garde la base d'avant), d'ou les tranches coupees aux deux bornes.
-- Le chauffeur garde 85 % : au-dela de 7 km, la base de la place est la moitie du prix, si bien que la commission est toujours
-- le plafond de 15 %. Les bonus des parrains ne changent pas. Un devis ou une course deja faits gardent leur prix.
-- Aucune ligne d'argent, aucun droit ici.
INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent)
SELECT 'launch-v10', currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent
FROM fare_schedule WHERE version = 'launch-v9';

INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf, vip_rule_unit_price_xaf)
VALUES
    ('launch-v10', 'B01', 0, 1000, 0, 300, 1000, 150, 550, NULL),
    ('launch-v10', 'B02', 1000, 1900, 0, 300, 1000, 170, 550, NULL),
    ('launch-v10', 'B03', 1900, 2700, 0, 350, 1000, 190, 550, NULL),
    ('launch-v10', 'B04', 2700, 3600, 0, 420, 1000, 230, 650, NULL),
    ('launch-v10', 'B05', 3600, 4400, 0, 520, 1060, 280, 800, NULL),
    ('launch-v10', 'B06', 4400, 5300, 0, 580, 1260, 320, 950, NULL),
    ('launch-v10', 'B07', 5300, 6100, 0, 660, 1390, 370, 1050, NULL),
    ('launch-v10', 'B08', 6100, 7000, 0, 760, 1580, 420, 1200, NULL),
    ('launch-v10', 'B09', 7000, 7800, 0, 800, 1720, 400, 1300, 460),
    ('launch-v10', 'B10', 7800, 8600, 0, 800, 1980, 400, 1500, 510),
    ('launch-v10', 'B11', 8600, 9400, 0, 800, 2110, 400, 1600, 550),
    ('launch-v10', 'B12', 9400, 10000, 0, 800, 2320, 400, 1750, 590),
    ('launch-v10', 'B13', 10000, 10300, 0, 900, 2320, 450, 1750, 590),
    ('launch-v10', 'B14', 10300, 11100, 0, 900, 2320, 450, 1750, 640),
    ('launch-v10', 'B15', 11100, 12200, 0, 900, 2450, 450, 1850, 680),
    ('launch-v10', 'B16', 12200, 13400, 0, 900, 2770, 450, 2100, 740),
    ('launch-v10', 'B17', 13400, 14500, 0, 900, 2980, 450, 2250, 810),
    ('launch-v10', 'B18', 14500, 15000, 0, 900, 3170, 450, 2400, 870),
    ('launch-v10', 'B19', 15000, 15600, 0, 998, 3170, 500, 2400, 870),
    ('launch-v10', 'B20', 15600, 16800, 0, 998, 3430, 500, 2600, 930),
    ('launch-v10', 'B21', 16800, 17900, 0, 998, 3640, 500, 2750, 990),
    ('launch-v10', 'B22', 17900, 19000, 0, 998, 3830, 500, 2900, 1050),
    ('launch-v10', 'B23', 19000, 20100, 0, 998, 4160, 500, 3150, 1110),
    ('launch-v10', 'B24', 20100, 21000, 0, 998, 4360, 500, 3300, 1170),
    ('launch-v10', 'B25', 21000, 21200, 0, 1100, 4360, 550, 3300, 1170),
    ('launch-v10', 'B26', 21200, 22300, 0, 1100, 4560, 550, 3450, 1230),
    ('launch-v10', 'B27', 22300, 23400, 0, 1100, 4750, 550, 3600, 1290),
    ('launch-v10', 'B28', 23400, 24500, 0, 1100, 4960, 550, 3750, 1350),
    ('launch-v10', 'B29', 24500, 25000, 0, 1100, 5150, 550, 3900, 1410),
    ('launch-v10', 'B30', 25000, 25600, 0, 1180, 5150, 590, 3900, 1410),
    ('launch-v10', 'B31', 25600, 26700, 0, 1180, 5350, 590, 4050, 1460),
    ('launch-v10', 'B32', 26700, 27800, 0, 1180, 5540, 590, 4200, 1520),
    ('launch-v10', 'B33', 27800, 28900, 0, 1180, 5750, 590, 4350, 1580),
    ('launch-v10', 'B34', 28900, 30000, 0, 1180, 5940, 590, 4500, 1640),
    ('launch-v10', 'B35', 30000, 30001, 0, 1250, 5940, 626, 4500, 1640),
    ('launch-v10', 'B36', 30001, 31100, 0, 1250, 6140, 626, 4650, 1700),
    ('launch-v10', 'B37', 31100, 32200, 0, 1250, 6340, 626, 4800, 1760),
    ('launch-v10', 'B38', 32200, 33300, 0, 1250, 6540, 626, 4950, 1820),
    ('launch-v10', 'B39', 33300, 34400, 0, 1250, 6730, 626, 5100, 1880),
    ('launch-v10', 'B40', 34400, 35500, 0, 1250, 6940, 626, 5250, 1940),
    ('launch-v10', 'B41', 35500, 36000, 0, 1250, 7130, 626, 5400, 2000),
    ('launch-v10', 'B42', 36000, 36600, 0, 1320, 7130, 660, 5400, 2000),
    ('launch-v10', 'B43', 36600, 37700, 0, 1320, 7330, 660, 5550, 2060),
    ('launch-v10', 'B44', 37700, 38800, 0, 1320, 7520, 660, 5700, 2120),
    ('launch-v10', 'B45', 38800, 39900, 0, 1320, 7730, 660, 5850, 2180),
    ('launch-v10', 'B46', 39900, 41000, 0, 1320, 7920, 660, 6000, 2240),
    ('launch-v10', 'B47', 41000, 42100, 0, 1390, 8120, 696, 6150, 2300),
    ('launch-v10', 'B48', 42100, 43200, 0, 1390, 8320, 696, 6300, 2360),
    ('launch-v10', 'B49', 43200, 44300, 0, 1390, 8520, 696, 6450, 2420),
    ('launch-v10', 'B50', 44300, 45400, 0, 1390, 8720, 696, 6600, 2480),
    ('launch-v10', 'B51', 45400, 46000, 0, 1390, 8920, 696, 6750, 2540),
    ('launch-v10', 'B52', 46000, 46500, 0, 1460, 8920, 730, 6750, 2540),
    ('launch-v10', 'B53', 46500, 47600, 0, 1460, 9110, 730, 6900, 2600),
    ('launch-v10', 'B54', 47600, 48700, 0, 1460, 9320, 730, 7050, 2660),
    ('launch-v10', 'B55', 48700, 49800, 0, 1460, 9500, 730, 7200, 2720),
    ('launch-v10', 'B56', 49800, 50900, 0, 1460, 9710, 730, 7350, 2780),
    ('launch-v10', 'B57', 50900, 51000, 0, 1460, 9900, 730, 7500, 2840),
    ('launch-v10', 'B58', 51000, 52000, 0, 1530, 9900, 766, 7500, 2840),
    ('launch-v10', 'B59', 52000, 53100, 0, 1530, 10100, 766, 7650, 2900),
    ('launch-v10', 'B60', 53100, 54200, 0, 1530, 10300, 766, 7800, 2960),
    ('launch-v10', 'B61', 54200, 55300, 0, 1530, 10500, 766, 7950, 3020),
    ('launch-v10', 'B62', 55300, 56000, 0, 1530, 10690, 766, 8100, 3080),
    ('launch-v10', 'B63', 56000, 56400, 0, 1600, 10690, 800, 8100, 3080),
    ('launch-v10', 'B64', 56400, 57500, 0, 1600, 10900, 800, 8250, 3140),
    ('launch-v10', 'B65', 57500, 58600, 0, 1600, 11090, 800, 8400, 3200),
    ('launch-v10', 'B66', 58600, 59700, 0, 1600, 11290, 800, 8550, 3260),
    ('launch-v10', 'B67', 59700, 60000, 1, 1600, 11480, 800, 8700, 3320);

-- Les prix choisis depuis l'administration, s'il y en a : les nouveaux passent en vente pour tous, et « Revenir aux prix
-- d'avant » ne ramene pas a une grille que le tableau du fondateur remplace. Sans ligne, le serveur vend deja launch-v10.
UPDATE fare_choice SET version = 'launch-v10', previous_version = 'launch-v10', changed_at = UTC_TIMESTAMP(6);
