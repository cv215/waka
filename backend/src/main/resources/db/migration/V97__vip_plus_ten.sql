-- Fondateur, 21 decembre 2026, apres la hausse des places partagees : « reajuste encore que le prix du vip soit plus
-- grand », puis dans le formulaire : « VIP + 10% » et « Moitie-moitie ».
-- launch-v7 reprend les tranches et les places de launch-v6 telles quelles. Chaque prix VIP monte de 10 %, arrondi a
-- 10 F pres (950 F -> 1 050 F a 4,5 km). base_vip_price_xaf garde le prix VIP de launch-v6 : la commission VIP reste
-- calculee sur lui, et Ouimoon garde la moitie de la hausse, le chauffeur l'autre moitie (a 4,5 km : Ouimoon 173 F au
-- lieu de 123 F, le chauffeur 877 F au lieu de 827 F). Les grilles precedentes restent intactes : un devis ou une course
-- deja faits gardent leur prix. Aucune ligne d'argent, aucun droit ici.

-- Une seule commande : la colonne et son controle arrivent ensemble ou pas du tout. La hausse est paire, pour se partager
-- en deux au franc pres.
ALTER TABLE fare_band
    ADD COLUMN base_vip_price_xaf INT NULL,
    ADD CONSTRAINT chk_fare_band_base_vip CHECK (
        base_vip_price_xaf IS NULL OR (vip_price_xaf IS NOT NULL AND base_vip_price_xaf > 0
            AND base_vip_price_xaf <= vip_price_xaf AND MOD(vip_price_xaf - base_vip_price_xaf, 2) = 0));

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf)
VALUES ('launch-v7', 'XAF', 2, 5, 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf,
     base_vip_price_xaf)
VALUES
    ('launch-v7', 'B01', 0, 1000, 0, 180, 610, 150, 550),
    ('launch-v7', 'B02', 1000, 1900, 0, 200, 610, 170, 550),
    ('launch-v7', 'B03', 1900, 2700, 0, 230, 610, 190, 550),
    ('launch-v7', 'B04', 2700, 3600, 0, 280, 720, 230, 650),
    ('launch-v7', 'B05', 3600, 4400, 0, 340, 880, 280, 800),
    ('launch-v7', 'B06', 4400, 5300, 0, 380, 1050, 320, 950),
    ('launch-v7', 'B07', 5300, 6100, 0, 440, 1160, 370, 1050),
    ('launch-v7', 'B08', 6100, 7000, 0, 500, 1320, 420, 1200),
    ('launch-v7', 'B09', 7000, 7800, 0, 550, 1430, 460, 1300),
    ('launch-v7', 'B10', 7800, 8600, 0, 610, 1650, 510, 1500),
    ('launch-v7', 'B11', 8600, 9400, 0, 660, 1760, 550, 1600),
    ('launch-v7', 'B12', 9400, 10300, 0, 710, 1930, 590, 1750),
    ('launch-v7', 'B13', 10300, 11100, 0, 770, 1930, 640, 1750),
    ('launch-v7', 'B14', 11100, 12200, 0, 820, 2040, 680, 1850),
    ('launch-v7', 'B15', 12200, 13400, 0, 890, 2310, 740, 2100),
    ('launch-v7', 'B16', 13400, 14500, 0, 970, 2480, 810, 2250),
    ('launch-v7', 'B17', 14500, 15600, 0, 1040, 2640, 870, 2400),
    ('launch-v7', 'B18', 15600, 16800, 0, 1120, 2860, 930, 2600),
    ('launch-v7', 'B19', 16800, 17900, 0, 1190, 3030, 990, 2750),
    ('launch-v7', 'B20', 17900, 19000, 0, 1260, 3190, 1050, 2900),
    ('launch-v7', 'B21', 19000, 20100, 0, 1330, 3470, 1110, 3150),
    ('launch-v7', 'B22', 20100, 21200, 0, 1400, 3630, 1170, 3300),
    ('launch-v7', 'B23', 21200, 22300, 0, 1480, 3800, 1230, 3450),
    ('launch-v7', 'B24', 22300, 23400, 0, 1550, 3960, 1290, 3600),
    ('launch-v7', 'B25', 23400, 24500, 0, 1620, 4130, 1350, 3750),
    ('launch-v7', 'B26', 24500, 25600, 0, 1690, 4290, 1410, 3900),
    ('launch-v7', 'B27', 25600, 26700, 0, 1750, 4460, 1460, 4050),
    ('launch-v7', 'B28', 26700, 27800, 0, 1820, 4620, 1520, 4200),
    ('launch-v7', 'B29', 27800, 28900, 0, 1900, 4790, 1580, 4350),
    ('launch-v7', 'B30', 28900, 30001, 0, 1970, 4950, 1640, 4500),
    ('launch-v7', 'B31', 30001, 31100, 0, 2040, 5120, 1700, 4650),
    ('launch-v7', 'B32', 31100, 32200, 0, 2110, 5280, 1760, 4800),
    ('launch-v7', 'B33', 32200, 33300, 0, 2180, 5450, 1820, 4950),
    ('launch-v7', 'B34', 33300, 34400, 0, 2260, 5610, 1880, 5100),
    ('launch-v7', 'B35', 34400, 35500, 0, 2330, 5780, 1940, 5250),
    ('launch-v7', 'B36', 35500, 36600, 0, 2400, 5940, 2000, 5400),
    ('launch-v7', 'B37', 36600, 37700, 0, 2470, 6110, 2060, 5550),
    ('launch-v7', 'B38', 37700, 38800, 0, 2540, 6270, 2120, 5700),
    ('launch-v7', 'B39', 38800, 39900, 0, 2620, 6440, 2180, 5850),
    ('launch-v7', 'B40', 39900, 41000, 0, 2690, 6600, 2240, 6000),
    ('launch-v7', 'B41', 41000, 42100, 0, 2760, 6770, 2300, 6150),
    ('launch-v7', 'B42', 42100, 43200, 0, 2830, 6930, 2360, 6300),
    ('launch-v7', 'B43', 43200, 44300, 0, 2900, 7100, 2420, 6450),
    ('launch-v7', 'B44', 44300, 45400, 0, 2980, 7260, 2480, 6600),
    ('launch-v7', 'B45', 45400, 46500, 0, 3050, 7430, 2540, 6750),
    ('launch-v7', 'B46', 46500, 47600, 0, 3120, 7590, 2600, 6900),
    ('launch-v7', 'B47', 47600, 48700, 0, 3190, 7760, 2660, 7050),
    ('launch-v7', 'B48', 48700, 49800, 0, 3260, 7920, 2720, 7200),
    ('launch-v7', 'B49', 49800, 50900, 0, 3340, 8090, 2780, 7350),
    ('launch-v7', 'B50', 50900, 52000, 0, 3410, 8250, 2840, 7500),
    ('launch-v7', 'B51', 52000, 53100, 0, 3480, 8420, 2900, 7650),
    ('launch-v7', 'B52', 53100, 54200, 0, 3550, 8580, 2960, 7800),
    ('launch-v7', 'B53', 54200, 55300, 0, 3620, 8750, 3020, 7950),
    ('launch-v7', 'B54', 55300, 56400, 0, 3700, 8910, 3080, 8100),
    ('launch-v7', 'B55', 56400, 57500, 0, 3770, 9080, 3140, 8250),
    ('launch-v7', 'B56', 57500, 58600, 0, 3840, 9240, 3200, 8400),
    ('launch-v7', 'B57', 58600, 59700, 0, 3910, 9410, 3260, 8550),
    ('launch-v7', 'B58', 59700, 60000, 1, 3980, 9570, 3320, 8700);
