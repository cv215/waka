-- Founder, 11 December 2026: « permet aux services d'ajouter le nombre de place d'un véhicule mais c'est éligible que pour
-- les transport transville »; answers: up to 30 passenger seats, set by the examiners (ADMISSION) and the founder, a client
-- still books 5 seats at most at once. City rides keep five passengers at most (R01).
--
-- One row per driver and car: the passenger seats an examiner set for the voyages of that car, checked against its
-- authorized capacity (registration certificate). The car is the opaque key of the declared vehicle: when the driver
-- changes car, the row no longer applies and he is back to the seats of his approved file. Each change is in audit_event.
CREATE TABLE voyage_vehicle_seats (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vehicle_key CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    seats TINYINT NOT NULL,
    set_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    set_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id, vehicle_key),
    CONSTRAINT fk_voyage_vehicle_seats_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_voyage_vehicle_seats CHECK (seats BETWEEN 6 AND 30)
) ENGINE=InnoDB;

-- A voyage may now offer up to 30 seats (a booking stays at 5 at most: ck_voyage_reservation_seats is unchanged).
ALTER TABLE voyage DROP CHECK ck_voyage_seats;
ALTER TABLE voyage ADD CONSTRAINT ck_voyage_seats CHECK (seats BETWEEN 1 AND 30);
