-- Fondateur, 25 decembre 2026 : « il faut encore augmenter les prix du transport en commun et aussi restreindre le nombre
-- de place a 4 places de ce fait 3 places derriere et une devant donc le prix minimal devra monter a 250 meme pour une
-- courte distance », puis dans le formulaire : « +25 % » et 4 passagers « En ville ».
-- launch-v8 reprend les tranches et les VIP de launch-v7 tels quels. Chaque place partagee monte de 25 %, arrondie a 10 F
-- pres (380 F -> 480 F a 4,5 km), jamais sous 250 F, et jamais au point que deux places coutent plus que la voiture
-- entiere. base_unit_price_xaf garde la meme base qu'avant : Ouimoon garde la moitie de la hausse, le chauffeur l'autre
-- moitie (a 4,5 km : le chauffeur 359 F au lieu de 309 F, Ouimoon 121 F au lieu de 71 F), et le VIP ne bouge pas d'un
-- franc. Les grilles precedentes restent intactes : un devis ou une course deja faits gardent leur prix. Aucune ligne
-- d'argent, aucun droit ici. Les 4 passagers en ville sont tenus par le serveur, pas par la base : une course a 5 deja
-- payee doit pouvoir finir.
INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf)
VALUES ('launch-v8', 'XAF', 2, 5, 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf)
VALUES
    ('launch-v8', 'B01', 0, 1000, 0, 250, 610, 150, 550),
    ('launch-v8', 'B02', 1000, 1900, 0, 250, 610, 170, 550),
    ('launch-v8', 'B03', 1900, 2700, 0, 290, 610, 190, 550),
    ('launch-v8', 'B04', 2700, 3600, 0, 350, 720, 230, 650),
    ('launch-v8', 'B05', 3600, 4400, 0, 430, 880, 280, 800),
    ('launch-v8', 'B06', 4400, 5300, 0, 480, 1050, 320, 950),
    ('launch-v8', 'B07', 5300, 6100, 0, 550, 1160, 370, 1050),
    ('launch-v8', 'B08', 6100, 7000, 0, 630, 1320, 420, 1200),
    ('launch-v8', 'B09', 7000, 7800, 0, 690, 1430, 460, 1300),
    ('launch-v8', 'B10', 7800, 8600, 0, 760, 1650, 510, 1500),
    ('launch-v8', 'B11', 8600, 9400, 0, 830, 1760, 550, 1600),
    ('launch-v8', 'B12', 9400, 10300, 0, 890, 1930, 590, 1750),
    ('launch-v8', 'B13', 10300, 11100, 0, 960, 1930, 640, 1750),
    ('launch-v8', 'B14', 11100, 12200, 0, 1020, 2040, 680, 1850),
    ('launch-v8', 'B15', 12200, 13400, 0, 1110, 2310, 740, 2100),
    ('launch-v8', 'B16', 13400, 14500, 0, 1210, 2480, 810, 2250),
    ('launch-v8', 'B17', 14500, 15600, 0, 1300, 2640, 870, 2400),
    ('launch-v8', 'B18', 15600, 16800, 0, 1400, 2860, 930, 2600),
    ('launch-v8', 'B19', 16800, 17900, 0, 1490, 3030, 990, 2750),
    ('launch-v8', 'B20', 17900, 19000, 0, 1580, 3190, 1050, 2900),
    ('launch-v8', 'B21', 19000, 20100, 0, 1660, 3470, 1110, 3150),
    ('launch-v8', 'B22', 20100, 21200, 0, 1750, 3630, 1170, 3300),
    ('launch-v8', 'B23', 21200, 22300, 0, 1850, 3800, 1230, 3450),
    ('launch-v8', 'B24', 22300, 23400, 0, 1940, 3960, 1290, 3600),
    ('launch-v8', 'B25', 23400, 24500, 0, 2030, 4130, 1350, 3750),
    ('launch-v8', 'B26', 24500, 25600, 0, 2110, 4290, 1410, 3900),
    ('launch-v8', 'B27', 25600, 26700, 0, 2190, 4460, 1460, 4050),
    ('launch-v8', 'B28', 26700, 27800, 0, 2280, 4620, 1520, 4200),
    ('launch-v8', 'B29', 27800, 28900, 0, 2380, 4790, 1580, 4350),
    ('launch-v8', 'B30', 28900, 30001, 0, 2460, 4950, 1640, 4500),
    ('launch-v8', 'B31', 30001, 31100, 0, 2550, 5120, 1700, 4650),
    ('launch-v8', 'B32', 31100, 32200, 0, 2640, 5280, 1760, 4800),
    ('launch-v8', 'B33', 32200, 33300, 0, 2720, 5450, 1820, 4950),
    ('launch-v8', 'B34', 33300, 34400, 0, 2800, 5610, 1880, 5100),
    ('launch-v8', 'B35', 34400, 35500, 0, 2890, 5780, 1940, 5250),
    ('launch-v8', 'B36', 35500, 36600, 0, 2970, 5940, 2000, 5400),
    ('launch-v8', 'B37', 36600, 37700, 0, 3050, 6110, 2060, 5550),
    ('launch-v8', 'B38', 37700, 38800, 0, 3130, 6270, 2120, 5700),
    ('launch-v8', 'B39', 38800, 39900, 0, 3220, 6440, 2180, 5850),
    ('launch-v8', 'B40', 39900, 41000, 0, 3300, 6600, 2240, 6000),
    ('launch-v8', 'B41', 41000, 42100, 0, 3380, 6770, 2300, 6150),
    ('launch-v8', 'B42', 42100, 43200, 0, 3460, 6930, 2360, 6300),
    ('launch-v8', 'B43', 43200, 44300, 0, 3550, 7100, 2420, 6450),
    ('launch-v8', 'B44', 44300, 45400, 0, 3630, 7260, 2480, 6600),
    ('launch-v8', 'B45', 45400, 46500, 0, 3710, 7430, 2540, 6750),
    ('launch-v8', 'B46', 46500, 47600, 0, 3790, 7590, 2600, 6900),
    ('launch-v8', 'B47', 47600, 48700, 0, 3880, 7760, 2660, 7050),
    ('launch-v8', 'B48', 48700, 49800, 0, 3960, 7920, 2720, 7200),
    ('launch-v8', 'B49', 49800, 50900, 0, 4040, 8090, 2780, 7350),
    ('launch-v8', 'B50', 50900, 52000, 0, 4120, 8250, 2840, 7500),
    ('launch-v8', 'B51', 52000, 53100, 0, 4210, 8420, 2900, 7650),
    ('launch-v8', 'B52', 53100, 54200, 0, 4290, 8580, 2960, 7800),
    ('launch-v8', 'B53', 54200, 55300, 0, 4370, 8750, 3020, 7950),
    ('launch-v8', 'B54', 55300, 56400, 0, 4450, 8910, 3080, 8100),
    ('launch-v8', 'B55', 56400, 57500, 0, 4540, 9080, 3140, 8250),
    ('launch-v8', 'B56', 57500, 58600, 0, 4620, 9240, 3200, 8400),
    ('launch-v8', 'B57', 58600, 59700, 0, 4700, 9410, 3260, 8550),
    ('launch-v8', 'B58', 59700, 60000, 1, 4780, 9570, 3320, 8700);

-- Les prix choisis depuis l'administration, s'il y en a : les nouveaux passent en vente, ceux d'avant se retrouvent d'un
-- bouton. Sans ligne, le serveur vend deja launch-v8.
UPDATE fare_choice SET previous_version = version, version = 'launch-v8', changed_at = UTC_TIMESTAMP(6);
