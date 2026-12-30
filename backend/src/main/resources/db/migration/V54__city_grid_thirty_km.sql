-- R04, decision du fondateur du 6 decembre 2026 : « grille validee par le fondateur ».
-- Les courses en ville vont jusqu'a 30 000 m de route. launch-v1 reste intacte (immuable) ;
-- la nouvelle version launch-v2 reprend ses 18 premieres tranches, ferme la 19e a 17 900 m
-- (borne exclue) et ajoute 11 tranches de 1 100 m, +65 F par place a chaque tranche.
-- Les prix VIP, commissions et bonus restent calcules par les formules R03, jamais stockes.

-- Les contraintes acceptent desormais les deux fins de grille adoptees : 17 900 m et 30 000 m.
ALTER TABLE fare_band DROP CHECK chk_fare_band_range;
ALTER TABLE fare_band DROP CHECK chk_fare_band_inclusive;
ALTER TABLE fare_band
    ADD CONSTRAINT chk_fare_band_range CHECK (
        lower_metres >= 0 AND upper_metres > lower_metres AND upper_metres <= 30000),
    ADD CONSTRAINT chk_fare_band_inclusive CHECK (
        (upper_inclusive = 0 AND upper_metres < 30000)
        OR (upper_inclusive = 1 AND upper_metres IN (17900, 30000)));

ALTER TABLE quote DROP CHECK ck_quote_distance;
ALTER TABLE quote ADD CONSTRAINT ck_quote_distance CHECK (distance_metres BETWEEN 0 AND 30000);

INSERT INTO fare_schedule (version, currency) VALUES ('launch-v2', 'XAF');
INSERT INTO fare_band
    (schedule_version, band_code, lower_metres, upper_metres, upper_inclusive, unit_price_xaf)
VALUES
    ('launch-v2', 'B01', 0, 1000, 0, 150),
    ('launch-v2', 'B02', 1000, 1900, 0, 205),
    ('launch-v2', 'B03', 1900, 2700, 0, 260),
    ('launch-v2', 'B04', 2700, 3600, 0, 315),
    ('launch-v2', 'B05', 3600, 4400, 0, 370),
    ('launch-v2', 'B06', 4400, 5300, 0, 430),
    ('launch-v2', 'B07', 5300, 6100, 0, 485),
    ('launch-v2', 'B08', 6100, 7000, 0, 540),
    ('launch-v2', 'B09', 7000, 7800, 0, 600),
    ('launch-v2', 'B10', 7800, 8600, 0, 655),
    ('launch-v2', 'B11', 8600, 9400, 0, 715),
    ('launch-v2', 'B12', 9400, 10300, 0, 770),
    ('launch-v2', 'B13', 10300, 11100, 0, 830),
    ('launch-v2', 'B14', 11100, 12200, 0, 890),
    ('launch-v2', 'B15', 12200, 13400, 0, 950),
    ('launch-v2', 'B16', 13400, 14500, 0, 1010),
    ('launch-v2', 'B17', 14500, 15600, 0, 1070),
    ('launch-v2', 'B18', 15600, 16800, 0, 1130),
    ('launch-v2', 'B19', 16800, 17900, 0, 1200),
    ('launch-v2', 'B20', 17900, 19000, 0, 1265),
    ('launch-v2', 'B21', 19000, 20100, 0, 1330),
    ('launch-v2', 'B22', 20100, 21200, 0, 1395),
    ('launch-v2', 'B23', 21200, 22300, 0, 1460),
    ('launch-v2', 'B24', 22300, 23400, 0, 1525),
    ('launch-v2', 'B25', 23400, 24500, 0, 1590),
    ('launch-v2', 'B26', 24500, 25600, 0, 1655),
    ('launch-v2', 'B27', 25600, 26700, 0, 1720),
    ('launch-v2', 'B28', 26700, 27800, 0, 1785),
    ('launch-v2', 'B29', 27800, 28900, 0, 1850),
    ('launch-v2', 'B30', 28900, 30000, 1, 1915);
