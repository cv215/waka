-- Keep the Cameroon bounds from V65. The service also accepts mainland France and
-- the Nord circles, regardless of the switch for selling rides in France.
-- Mainland envelope = france-frontiere.txt + CountryServiceArea's 0.02 degree margin.
-- Only the 25 km Dunkerque circle extends north of that envelope.
-- PersistentRoadReportService.requireServed still checks the exact service areas.
ALTER TABLE road_report
    DROP CHECK ck_road_report_position,
    ADD CONSTRAINT ck_road_report_position_v120 CHECK (
        (latitude BETWEEN 1.5 AND 13.2 AND longitude BETWEEN 8.3 AND 16.3)
        OR (latitude BETWEEN 42.30 AND 51.11 AND longitude BETWEEN -4.81 AND 8.23)
        OR (latitude BETWEEN 51.11 AND 51.26 AND longitude BETWEEN 2.01 AND 2.74)
    );
