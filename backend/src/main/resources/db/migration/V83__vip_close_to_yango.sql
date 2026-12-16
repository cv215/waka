-- R03/R04, decisions du fondateur du 16 decembre 2026 : VIP proche de Yango, bonus des parrains baisses.
-- Yango plus 100 F, jusqu'a 300 F de plus au maximum sur les longs trajets, jamais plus de 3,8 places.
-- Bonus en partage : 5 F par place pour le parrain du client et 2 F pour celui du chauffeur, au lieu de
-- 10 F et 5 F. Places et bonus VIP (20/10 F) comme launch-v3. Les grilles precedentes restent intactes : un devis
-- ou une course deja faits gardent leur prix, leur commission et leurs bonus.

-- Les grilles deja en base gardent 10 F et 5 F par place (valeurs par defaut). Le VIP garde sa propre regle,
-- vip_referral_units fois 10 F et 5 F.
ALTER TABLE fare_schedule
    ADD COLUMN seat_payer_referral_xaf TINYINT NOT NULL DEFAULT 10,
    ADD COLUMN seat_driver_referral_xaf TINYINT NOT NULL DEFAULT 5,
    ADD CONSTRAINT chk_fare_schedule_seat_referral
        CHECK (seat_payer_referral_xaf BETWEEN 0 AND 10 AND seat_driver_referral_xaf BETWEEN 0 AND 5);

INSERT INTO fare_schedule (version, currency, vip_referral_units, seat_payer_referral_xaf, seat_driver_referral_xaf)
VALUES ('launch-v4', 'XAF', 2, 5, 2);
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf, vip_price_xaf)
VALUES
    ('launch-v4', 'B01', 0, 1000, 0, 150, 550),
    ('launch-v4', 'B02', 1000, 1900, 0, 170, 550),
    ('launch-v4', 'B03', 1900, 2700, 0, 190, 550),
    ('launch-v4', 'B04', 2700, 3600, 0, 230, 650),
    ('launch-v4', 'B05', 3600, 4400, 0, 280, 800),
    ('launch-v4', 'B06', 4400, 5300, 0, 320, 950),
    ('launch-v4', 'B07', 5300, 6100, 0, 370, 1050),
    ('launch-v4', 'B08', 6100, 7000, 0, 420, 1200),
    ('launch-v4', 'B09', 7000, 7800, 0, 460, 1300),
    ('launch-v4', 'B10', 7800, 8600, 0, 510, 1500),
    ('launch-v4', 'B11', 8600, 9400, 0, 550, 1600),
    ('launch-v4', 'B12', 9400, 10300, 0, 590, 1750),
    ('launch-v4', 'B13', 10300, 11100, 0, 640, 1750),
    ('launch-v4', 'B14', 11100, 12200, 0, 680, 1850),
    ('launch-v4', 'B15', 12200, 13400, 0, 740, 2100),
    ('launch-v4', 'B16', 13400, 14500, 0, 810, 2250),
    ('launch-v4', 'B17', 14500, 15600, 0, 870, 2400),
    ('launch-v4', 'B18', 15600, 16800, 0, 930, 2600),
    ('launch-v4', 'B19', 16800, 17900, 0, 990, 2750),
    ('launch-v4', 'B20', 17900, 19000, 0, 1050, 2900),
    ('launch-v4', 'B21', 19000, 20100, 0, 1110, 3150),
    ('launch-v4', 'B22', 20100, 21200, 0, 1170, 3300),
    ('launch-v4', 'B23', 21200, 22300, 0, 1230, 3450),
    ('launch-v4', 'B24', 22300, 23400, 0, 1290, 3600),
    ('launch-v4', 'B25', 23400, 24500, 0, 1350, 3750),
    ('launch-v4', 'B26', 24500, 25600, 0, 1410, 3900),
    ('launch-v4', 'B27', 25600, 26700, 0, 1460, 4050),
    ('launch-v4', 'B28', 26700, 27800, 0, 1520, 4200),
    ('launch-v4', 'B29', 27800, 28900, 0, 1580, 4350),
    ('launch-v4', 'B30', 28900, 30000, 1, 1640, 4500);
