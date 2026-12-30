-- Fondateur, 21 decembre 2026 : « faudrai que tu puisse aussi augmenter legerement les prix des places partage sans touche
-- aux vip », puis dans le formulaire : « 20% » et « Moitie-moitie ».
-- launch-v6 reprend les tranches de launch-v5 telles quelles. Chaque place partagee monte de 20 %, arrondie a 10 F pres
-- (320 F -> 380 F a 4,5 km) ; le prix VIP ne bouge pas. base_unit_price_xaf garde le prix de place de launch-v5 : la
-- commission R03 et le VIP restent calcules sur lui, et Ouimoon garde la moitie de la hausse, le chauffeur l'autre moitie
-- (a 4,5 km, une place : Ouimoon 71 F au lieu de 41 F, le chauffeur 309 F au lieu de 279 F). Les grilles precedentes
-- restent intactes : un devis ou une course deja faits gardent leur prix. Aucune ligne d'argent, aucun droit ici.

-- Une seule commande : la colonne et son controle arrivent ensemble ou pas du tout. La hausse est paire, pour se partager
-- en deux au franc pres.
ALTER TABLE fare_band
    ADD COLUMN base_unit_price_xaf INT NULL,
    ADD CONSTRAINT chk_fare_band_base CHECK (
        base_unit_price_xaf IS NULL OR (base_unit_price_xaf > 0 AND base_unit_price_xaf <= unit_price_xaf
            AND MOD(unit_price_xaf - base_unit_price_xaf, 2) = 0 AND vip_price_xaf IS NOT NULL));

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf)
VALUES ('launch-v6', 'XAF', 2, 5, 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf, base_unit_price_xaf)
VALUES
    ('launch-v6', 'B01', 0, 1000, 0, 180, 550, 150),
    ('launch-v6', 'B02', 1000, 1900, 0, 200, 550, 170),
    ('launch-v6', 'B03', 1900, 2700, 0, 230, 550, 190),
    ('launch-v6', 'B04', 2700, 3600, 0, 280, 650, 230),
    ('launch-v6', 'B05', 3600, 4400, 0, 340, 800, 280),
    ('launch-v6', 'B06', 4400, 5300, 0, 380, 950, 320),
    ('launch-v6', 'B07', 5300, 6100, 0, 440, 1050, 370),
    ('launch-v6', 'B08', 6100, 7000, 0, 500, 1200, 420),
    ('launch-v6', 'B09', 7000, 7800, 0, 550, 1300, 460),
    ('launch-v6', 'B10', 7800, 8600, 0, 610, 1500, 510),
    ('launch-v6', 'B11', 8600, 9400, 0, 660, 1600, 550),
    ('launch-v6', 'B12', 9400, 10300, 0, 710, 1750, 590),
    ('launch-v6', 'B13', 10300, 11100, 0, 770, 1750, 640),
    ('launch-v6', 'B14', 11100, 12200, 0, 820, 1850, 680),
    ('launch-v6', 'B15', 12200, 13400, 0, 890, 2100, 740),
    ('launch-v6', 'B16', 13400, 14500, 0, 970, 2250, 810),
    ('launch-v6', 'B17', 14500, 15600, 0, 1040, 2400, 870),
    ('launch-v6', 'B18', 15600, 16800, 0, 1120, 2600, 930),
    ('launch-v6', 'B19', 16800, 17900, 0, 1190, 2750, 990),
    ('launch-v6', 'B20', 17900, 19000, 0, 1260, 2900, 1050),
    ('launch-v6', 'B21', 19000, 20100, 0, 1330, 3150, 1110),
    ('launch-v6', 'B22', 20100, 21200, 0, 1400, 3300, 1170),
    ('launch-v6', 'B23', 21200, 22300, 0, 1480, 3450, 1230),
    ('launch-v6', 'B24', 22300, 23400, 0, 1550, 3600, 1290),
    ('launch-v6', 'B25', 23400, 24500, 0, 1620, 3750, 1350),
    ('launch-v6', 'B26', 24500, 25600, 0, 1690, 3900, 1410),
    ('launch-v6', 'B27', 25600, 26700, 0, 1750, 4050, 1460),
    ('launch-v6', 'B28', 26700, 27800, 0, 1820, 4200, 1520),
    ('launch-v6', 'B29', 27800, 28900, 0, 1900, 4350, 1580),
    ('launch-v6', 'B30', 28900, 30001, 0, 1970, 4500, 1640),
    ('launch-v6', 'B31', 30001, 31100, 0, 2040, 4650, 1700),
    ('launch-v6', 'B32', 31100, 32200, 0, 2110, 4800, 1760),
    ('launch-v6', 'B33', 32200, 33300, 0, 2180, 4950, 1820),
    ('launch-v6', 'B34', 33300, 34400, 0, 2260, 5100, 1880),
    ('launch-v6', 'B35', 34400, 35500, 0, 2330, 5250, 1940),
    ('launch-v6', 'B36', 35500, 36600, 0, 2400, 5400, 2000),
    ('launch-v6', 'B37', 36600, 37700, 0, 2470, 5550, 2060),
    ('launch-v6', 'B38', 37700, 38800, 0, 2540, 5700, 2120),
    ('launch-v6', 'B39', 38800, 39900, 0, 2620, 5850, 2180),
    ('launch-v6', 'B40', 39900, 41000, 0, 2690, 6000, 2240),
    ('launch-v6', 'B41', 41000, 42100, 0, 2760, 6150, 2300),
    ('launch-v6', 'B42', 42100, 43200, 0, 2830, 6300, 2360),
    ('launch-v6', 'B43', 43200, 44300, 0, 2900, 6450, 2420),
    ('launch-v6', 'B44', 44300, 45400, 0, 2980, 6600, 2480),
    ('launch-v6', 'B45', 45400, 46500, 0, 3050, 6750, 2540),
    ('launch-v6', 'B46', 46500, 47600, 0, 3120, 6900, 2600),
    ('launch-v6', 'B47', 47600, 48700, 0, 3190, 7050, 2660),
    ('launch-v6', 'B48', 48700, 49800, 0, 3260, 7200, 2720),
    ('launch-v6', 'B49', 49800, 50900, 0, 3340, 7350, 2780),
    ('launch-v6', 'B50', 50900, 52000, 0, 3410, 7500, 2840),
    ('launch-v6', 'B51', 52000, 53100, 0, 3480, 7650, 2900),
    ('launch-v6', 'B52', 53100, 54200, 0, 3550, 7800, 2960),
    ('launch-v6', 'B53', 54200, 55300, 0, 3620, 7950, 3020),
    ('launch-v6', 'B54', 55300, 56400, 0, 3700, 8100, 3080),
    ('launch-v6', 'B55', 56400, 57500, 0, 3770, 8250, 3140),
    ('launch-v6', 'B56', 57500, 58600, 0, 3840, 8400, 3200),
    ('launch-v6', 'B57', 58600, 59700, 0, 3910, 8550, 3260),
    ('launch-v6', 'B58', 59700, 60000, 1, 3980, 8700, 3320);
