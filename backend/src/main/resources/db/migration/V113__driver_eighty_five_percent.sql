-- Fondateur, 25 et 26 decembre 2026 : « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », puis
-- « pour 3 kilometres, des clients, payent, 400 francs », « 420 francs meme », « il faut que le chauffeur touche environ 350
-- francs », « on va rester 85% » et « mets le VIP en question a 1000 francs ». Formulaire : « 420 F et 85 % », « 1 000 F au minimum ».
-- launch-v9 garde les 58 tranches de launch-v8. Chaque place monte de 20 %, arrondie a 10 F (350 F -> 420 F a 3 km, 300 F au
-- depart). Le VIP monte de 20 %, jamais sous 1 000 F, ni sous le prix de deux places.
-- commission_ceiling_percent est la part du prix qu'Ouimoon ne depasse jamais : la commission est la plus petite entre celle de
-- la regle d'avant et 15 % du prix, arrondie une fois. A 3 km, une place : le chauffeur 357 F, Ouimoon 63 F ; un VIP : 850 F et
-- 150 F. A chaque distance, aucun chauffeur ne touche moins qu'avant. Les bonus des parrains ne changent pas. Les grilles
-- precedentes n'ont pas de plafond (NULL) : un devis ou une course deja faits gardent leur prix et leurs parts.
-- Aucune ligne d'argent, aucun droit ici.
ALTER TABLE fare_schedule
    ADD COLUMN commission_ceiling_percent INT NULL,
    ADD CONSTRAINT chk_fare_schedule_ceiling CHECK (commission_ceiling_percent IS NULL OR commission_ceiling_percent BETWEEN 1 AND 100);

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, commission_ceiling_percent)
SELECT 'launch-v9', currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf, 15
FROM fare_schedule WHERE version = 'launch-v8';

INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf)
VALUES
    ('launch-v9', 'B01', 0, 1000, 0, 300, 1000, 150, 550),
    ('launch-v9', 'B02', 1000, 1900, 0, 300, 1000, 170, 550),
    ('launch-v9', 'B03', 1900, 2700, 0, 350, 1000, 190, 550),
    ('launch-v9', 'B04', 2700, 3600, 0, 420, 1000, 230, 650),
    ('launch-v9', 'B05', 3600, 4400, 0, 520, 1060, 280, 800),
    ('launch-v9', 'B06', 4400, 5300, 0, 580, 1260, 320, 950),
    ('launch-v9', 'B07', 5300, 6100, 0, 660, 1390, 370, 1050),
    ('launch-v9', 'B08', 6100, 7000, 0, 760, 1580, 420, 1200),
    ('launch-v9', 'B09', 7000, 7800, 0, 830, 1720, 460, 1300),
    ('launch-v9', 'B10', 7800, 8600, 0, 910, 1980, 510, 1500),
    ('launch-v9', 'B11', 8600, 9400, 0, 1000, 2110, 550, 1600),
    ('launch-v9', 'B12', 9400, 10300, 0, 1070, 2320, 590, 1750),
    ('launch-v9', 'B13', 10300, 11100, 0, 1150, 2320, 640, 1750),
    ('launch-v9', 'B14', 11100, 12200, 0, 1220, 2450, 680, 1850),
    ('launch-v9', 'B15', 12200, 13400, 0, 1330, 2770, 740, 2100),
    ('launch-v9', 'B16', 13400, 14500, 0, 1450, 2980, 810, 2250),
    ('launch-v9', 'B17', 14500, 15600, 0, 1560, 3170, 870, 2400),
    ('launch-v9', 'B18', 15600, 16800, 0, 1680, 3430, 930, 2600),
    ('launch-v9', 'B19', 16800, 17900, 0, 1790, 3640, 990, 2750),
    ('launch-v9', 'B20', 17900, 19000, 0, 1900, 3830, 1050, 2900),
    ('launch-v9', 'B21', 19000, 20100, 0, 1990, 4160, 1110, 3150),
    ('launch-v9', 'B22', 20100, 21200, 0, 2100, 4360, 1170, 3300),
    ('launch-v9', 'B23', 21200, 22300, 0, 2220, 4560, 1230, 3450),
    ('launch-v9', 'B24', 22300, 23400, 0, 2330, 4750, 1290, 3600),
    ('launch-v9', 'B25', 23400, 24500, 0, 2440, 4960, 1350, 3750),
    ('launch-v9', 'B26', 24500, 25600, 0, 2530, 5150, 1410, 3900),
    ('launch-v9', 'B27', 25600, 26700, 0, 2630, 5350, 1460, 4050),
    ('launch-v9', 'B28', 26700, 27800, 0, 2740, 5540, 1520, 4200),
    ('launch-v9', 'B29', 27800, 28900, 0, 2860, 5750, 1580, 4350),
    ('launch-v9', 'B30', 28900, 30001, 0, 2950, 5940, 1640, 4500),
    ('launch-v9', 'B31', 30001, 31100, 0, 3060, 6140, 1700, 4650),
    ('launch-v9', 'B32', 31100, 32200, 0, 3170, 6340, 1760, 4800),
    ('launch-v9', 'B33', 32200, 33300, 0, 3260, 6540, 1820, 4950),
    ('launch-v9', 'B34', 33300, 34400, 0, 3360, 6730, 1880, 5100),
    ('launch-v9', 'B35', 34400, 35500, 0, 3470, 6940, 1940, 5250),
    ('launch-v9', 'B36', 35500, 36600, 0, 3560, 7130, 2000, 5400),
    ('launch-v9', 'B37', 36600, 37700, 0, 3660, 7330, 2060, 5550),
    ('launch-v9', 'B38', 37700, 38800, 0, 3760, 7520, 2120, 5700),
    ('launch-v9', 'B39', 38800, 39900, 0, 3860, 7730, 2180, 5850),
    ('launch-v9', 'B40', 39900, 41000, 0, 3960, 7920, 2240, 6000),
    ('launch-v9', 'B41', 41000, 42100, 0, 4060, 8120, 2300, 6150),
    ('launch-v9', 'B42', 42100, 43200, 0, 4150, 8320, 2360, 6300),
    ('launch-v9', 'B43', 43200, 44300, 0, 4260, 8520, 2420, 6450),
    ('launch-v9', 'B44', 44300, 45400, 0, 4360, 8720, 2480, 6600),
    ('launch-v9', 'B45', 45400, 46500, 0, 4450, 8920, 2540, 6750),
    ('launch-v9', 'B46', 46500, 47600, 0, 4550, 9110, 2600, 6900),
    ('launch-v9', 'B47', 47600, 48700, 0, 4660, 9320, 2660, 7050),
    ('launch-v9', 'B48', 48700, 49800, 0, 4750, 9500, 2720, 7200),
    ('launch-v9', 'B49', 49800, 50900, 0, 4850, 9710, 2780, 7350),
    ('launch-v9', 'B50', 50900, 52000, 0, 4940, 9900, 2840, 7500),
    ('launch-v9', 'B51', 52000, 53100, 0, 5050, 10100, 2900, 7650),
    ('launch-v9', 'B52', 53100, 54200, 0, 5150, 10300, 2960, 7800),
    ('launch-v9', 'B53', 54200, 55300, 0, 5240, 10500, 3020, 7950),
    ('launch-v9', 'B54', 55300, 56400, 0, 5340, 10690, 3080, 8100),
    ('launch-v9', 'B55', 56400, 57500, 0, 5450, 10900, 3140, 8250),
    ('launch-v9', 'B56', 57500, 58600, 0, 5540, 11090, 3200, 8400),
    ('launch-v9', 'B57', 58600, 59700, 0, 5640, 11290, 3260, 8550),
    ('launch-v9', 'B58', 59700, 60000, 1, 5740, 11480, 3320, 8700);

-- Les prix choisis depuis l'administration, s'il y en a : les nouveaux passent en vente pour tous. Les prix d'avant deviennent
-- launch-v9 aussi : le bouton ne ramene jamais aux anciennes parts. Sans ligne, le serveur vend deja launch-v9.
UPDATE fare_choice SET version = 'launch-v9', previous_version = 'launch-v9', changed_at = UTC_TIMESTAMP(6);
