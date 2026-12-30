-- Fondateur, 19 decembre 2026 : « tant qu'on reste dans la ville le transport d'un point a un autre reste possible
-- meme si ca depasse la limite de distance fixee », puis dans le formulaire : « La grille continue » et « Depart et
-- arrivee dans le rayon ».
-- launch-v5 reprend launch-v4 telle quelle jusqu'a 30 000 m inclus (sa derniere tranche va donc jusqu'a 30 001 m
-- exclu), puis continue au meme rythme : +60 F la place et +150 F le VIP tous les 1 100 m, jusqu'a 60 000 m de route. Au-dela de 30 000 m, le serveur n'accepte la course que si le
-- depart et l'arrivee sont dans le rayon d'une meme ville ; entre deux villes, ce sont les voyages. Les grilles
-- precedentes restent intactes : un devis ou une course deja faits gardent leur prix.

ALTER TABLE fare_band DROP CHECK chk_fare_band_range;
ALTER TABLE fare_band DROP CHECK chk_fare_band_inclusive;
ALTER TABLE fare_band
    ADD CONSTRAINT chk_fare_band_range CHECK (
        lower_metres >= 0 AND upper_metres > lower_metres AND upper_metres <= 60000),
    ADD CONSTRAINT chk_fare_band_inclusive CHECK (
        (upper_inclusive = 0 AND upper_metres < 60000)
        OR (upper_inclusive = 1 AND upper_metres IN (17900, 30000, 60000)));

ALTER TABLE quote DROP CHECK ck_quote_distance;
ALTER TABLE quote ADD CONSTRAINT ck_quote_distance CHECK (distance_metres BETWEEN 0 AND 60000);

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf)
VALUES ('launch-v5', 'XAF', 2, 5, 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf)
VALUES
    ('launch-v5', 'B01', 0, 1000, 0, 150, 550),
    ('launch-v5', 'B02', 1000, 1900, 0, 170, 550),
    ('launch-v5', 'B03', 1900, 2700, 0, 190, 550),
    ('launch-v5', 'B04', 2700, 3600, 0, 230, 650),
    ('launch-v5', 'B05', 3600, 4400, 0, 280, 800),
    ('launch-v5', 'B06', 4400, 5300, 0, 320, 950),
    ('launch-v5', 'B07', 5300, 6100, 0, 370, 1050),
    ('launch-v5', 'B08', 6100, 7000, 0, 420, 1200),
    ('launch-v5', 'B09', 7000, 7800, 0, 460, 1300),
    ('launch-v5', 'B10', 7800, 8600, 0, 510, 1500),
    ('launch-v5', 'B11', 8600, 9400, 0, 550, 1600),
    ('launch-v5', 'B12', 9400, 10300, 0, 590, 1750),
    ('launch-v5', 'B13', 10300, 11100, 0, 640, 1750),
    ('launch-v5', 'B14', 11100, 12200, 0, 680, 1850),
    ('launch-v5', 'B15', 12200, 13400, 0, 740, 2100),
    ('launch-v5', 'B16', 13400, 14500, 0, 810, 2250),
    ('launch-v5', 'B17', 14500, 15600, 0, 870, 2400),
    ('launch-v5', 'B18', 15600, 16800, 0, 930, 2600),
    ('launch-v5', 'B19', 16800, 17900, 0, 990, 2750),
    ('launch-v5', 'B20', 17900, 19000, 0, 1050, 2900),
    ('launch-v5', 'B21', 19000, 20100, 0, 1110, 3150),
    ('launch-v5', 'B22', 20100, 21200, 0, 1170, 3300),
    ('launch-v5', 'B23', 21200, 22300, 0, 1230, 3450),
    ('launch-v5', 'B24', 22300, 23400, 0, 1290, 3600),
    ('launch-v5', 'B25', 23400, 24500, 0, 1350, 3750),
    ('launch-v5', 'B26', 24500, 25600, 0, 1410, 3900),
    ('launch-v5', 'B27', 25600, 26700, 0, 1460, 4050),
    ('launch-v5', 'B28', 26700, 27800, 0, 1520, 4200),
    ('launch-v5', 'B29', 27800, 28900, 0, 1580, 4350),
    ('launch-v5', 'B30', 28900, 30001, 0, 1640, 4500),
    ('launch-v5', 'B31', 30001, 31100, 0, 1700, 4650),
    ('launch-v5', 'B32', 31100, 32200, 0, 1760, 4800),
    ('launch-v5', 'B33', 32200, 33300, 0, 1820, 4950),
    ('launch-v5', 'B34', 33300, 34400, 0, 1880, 5100),
    ('launch-v5', 'B35', 34400, 35500, 0, 1940, 5250),
    ('launch-v5', 'B36', 35500, 36600, 0, 2000, 5400),
    ('launch-v5', 'B37', 36600, 37700, 0, 2060, 5550),
    ('launch-v5', 'B38', 37700, 38800, 0, 2120, 5700),
    ('launch-v5', 'B39', 38800, 39900, 0, 2180, 5850),
    ('launch-v5', 'B40', 39900, 41000, 0, 2240, 6000),
    ('launch-v5', 'B41', 41000, 42100, 0, 2300, 6150),
    ('launch-v5', 'B42', 42100, 43200, 0, 2360, 6300),
    ('launch-v5', 'B43', 43200, 44300, 0, 2420, 6450),
    ('launch-v5', 'B44', 44300, 45400, 0, 2480, 6600),
    ('launch-v5', 'B45', 45400, 46500, 0, 2540, 6750),
    ('launch-v5', 'B46', 46500, 47600, 0, 2600, 6900),
    ('launch-v5', 'B47', 47600, 48700, 0, 2660, 7050),
    ('launch-v5', 'B48', 48700, 49800, 0, 2720, 7200),
    ('launch-v5', 'B49', 49800, 50900, 0, 2780, 7350),
    ('launch-v5', 'B50', 50900, 52000, 0, 2840, 7500),
    ('launch-v5', 'B51', 52000, 53100, 0, 2900, 7650),
    ('launch-v5', 'B52', 53100, 54200, 0, 2960, 7800),
    ('launch-v5', 'B53', 54200, 55300, 0, 3020, 7950),
    ('launch-v5', 'B54', 55300, 56400, 0, 3080, 8100),
    ('launch-v5', 'B55', 56400, 57500, 0, 3140, 8250),
    ('launch-v5', 'B56', 57500, 58600, 0, 3200, 8400),
    ('launch-v5', 'B57', 58600, 59700, 0, 3260, 8550),
    ('launch-v5', 'B58', 59700, 60000, 1, 3320, 8700);
