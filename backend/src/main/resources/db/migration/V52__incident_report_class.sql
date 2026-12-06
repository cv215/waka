-- Second review of E1/E5 (6 December 2026, R1). A payment dispute leads to a refund and a problem report never does:
-- they are two classes of incident, and a reporter may hold one of each on the same reservation (one per reservation,
-- reporter and class). The class follows the category, which never changes after the report. No row is inserted or
-- changed; the incidents already stored hold at most one per reservation and reporter, so the new keys hold for them.

ALTER TABLE incident
    ADD COLUMN report_class VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin
        GENERATED ALWAYS AS (IF(category = 'payment', 'payment', 'other')) STORED NOT NULL;

-- The new keys first: each also serves its reservation's foreign key once the old key is gone.
ALTER TABLE incident
    ADD CONSTRAINT uq_incident_voyage_class UNIQUE (gate_hash, voyage_reservation_id, reporter_account_id, report_class),
    ADD CONSTRAINT uq_incident_ride_class UNIQUE (gate_hash, ride_reservation_id, reporter_account_id, report_class);

ALTER TABLE incident
    DROP INDEX uq_incident_open,
    DROP INDEX uq_incident_open_ride;
