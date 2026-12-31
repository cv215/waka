-- Founder, 31 December 2026 (« les deux parties ne peuvent plus se contacter […] elle peut juste contacter le service client »):
-- a report is now the only way left. One person kept a single problem report per ride, so a danger written after a lost bag
-- (or a lost bag after a danger) was never recorded, and nobody was told. Each of the two has its own place from now on,
-- beside the payment dispute (V52) and the « Urgence » alert (V105); every other problem stays one report. No row is added or
-- changed by hand: the class follows the category, and the reports already kept hold in classes that only became finer.
ALTER TABLE incident
    MODIFY COLUMN report_class VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin
        GENERATED ALWAYS AS (IF(emergency = 1, 'alert', CASE category WHEN 'payment' THEN 'payment' WHEN 'safety' THEN 'danger'
            WHEN 'lost_item' THEN 'lost' ELSE 'other' END)) STORED NOT NULL;
