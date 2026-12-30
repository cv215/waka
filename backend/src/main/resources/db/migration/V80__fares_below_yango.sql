-- R03/R04, decision du fondateur du 15 decembre 2026 : baisser les prix, le VIP sous Yango.
-- launch-v1 et launch-v2 restent intactes : un devis ou une course deja faits gardent leur prix,
-- leur commission et leurs bonus (VIP = 12,5 places, bonus 100/50 F).
-- launch-v3 ecrit le prix VIP de chaque tranche (il ne depend plus de 12,5) et ramene le bonus
-- VIP a celui de deux places (20/10 F). La commission garde la formule R03.

ALTER TABLE fare_schedule
    ADD COLUMN vip_referral_units TINYINT NOT NULL DEFAULT 10,
    ADD CONSTRAINT chk_fare_schedule_vip_referral CHECK (vip_referral_units BETWEEN 0 AND 10);

-- NULL : regle d'origine, 12,5 fois la place.
ALTER TABLE fare_band
    ADD COLUMN vip_price_xaf INT NULL,
    ADD CONSTRAINT chk_fare_band_vip_price CHECK (vip_price_xaf IS NULL OR vip_price_xaf >= unit_price_xaf);

INSERT INTO fare_schedule (version, currency, vip_referral_units) VALUES ('launch-v3', 'XAF', 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf)
VALUES
    ('launch-v3', 'B01', 0, 1000, 0, 150, 400),
    ('launch-v3', 'B02', 1000, 1900, 0, 170, 400),
    ('launch-v3', 'B03', 1900, 2700, 0, 190, 400),
    ('launch-v3', 'B04', 2700, 3600, 0, 230, 500),
    ('launch-v3', 'B05', 3600, 4400, 0, 280, 650),
    ('launch-v3', 'B06', 4400, 5300, 0, 320, 800),
    ('launch-v3', 'B07', 5300, 6100, 0, 370, 900),
    ('launch-v3', 'B08', 6100, 7000, 0, 420, 1050),
    ('launch-v3', 'B09', 7000, 7800, 0, 460, 1150),
    ('launch-v3', 'B10', 7800, 8600, 0, 510, 1300),
    ('launch-v3', 'B11', 8600, 9400, 0, 550, 1400),
    ('launch-v3', 'B12', 9400, 10300, 0, 590, 1550),
    ('launch-v3', 'B13', 10300, 11100, 0, 640, 1550),
    ('launch-v3', 'B14', 11100, 12200, 0, 680, 1650),
    ('launch-v3', 'B15', 12200, 13400, 0, 740, 1850),
    ('launch-v3', 'B16', 13400, 14500, 0, 810, 2000),
    ('launch-v3', 'B17', 14500, 15600, 0, 870, 2150),
    ('launch-v3', 'B18', 15600, 16800, 0, 930, 2300),
    ('launch-v3', 'B19', 16800, 17900, 0, 990, 2450),
    ('launch-v3', 'B20', 17900, 19000, 0, 1050, 2600),
    ('launch-v3', 'B21', 19000, 20100, 0, 1110, 2800),
    ('launch-v3', 'B22', 20100, 21200, 0, 1170, 2950),
    ('launch-v3', 'B23', 21200, 22300, 0, 1230, 3100),
    ('launch-v3', 'B24', 22300, 23400, 0, 1290, 3250),
    ('launch-v3', 'B25', 23400, 24500, 0, 1350, 3400),
    ('launch-v3', 'B26', 24500, 25600, 0, 1410, 3550),
    ('launch-v3', 'B27', 25600, 26700, 0, 1460, 3700),
    ('launch-v3', 'B28', 26700, 27800, 0, 1520, 3850),
    ('launch-v3', 'B29', 27800, 28900, 0, 1580, 4000),
    ('launch-v3', 'B30', 28900, 30000, 1, 1640, 4150);
