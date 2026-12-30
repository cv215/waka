-- R03/R05 (defect E2 of the simulation of 5 December 2026): the referral bonuses paid at the end of a paid city ride,
-- out of its commission: the part of the client's referrer (Bclient) and that of the driver's referrer (Bchauffeur),
-- 0 when no referrer was eligible. Who received them is in the ledger only (earnings lines of the ride's release
-- journal), so no referrer is named here. No row is inserted or changed by this migration.
ALTER TABLE ride_reservation
    ADD COLUMN client_referrer_bonus_xaf INT NOT NULL DEFAULT 0,
    ADD COLUMN driver_referrer_bonus_xaf INT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_ride_reservation_bonuses CHECK (client_referrer_bonus_xaf >= 0 AND driver_referrer_bonus_xaf >= 0
        AND client_referrer_bonus_xaf + driver_referrer_bonus_xaf <= commission_xaf);
