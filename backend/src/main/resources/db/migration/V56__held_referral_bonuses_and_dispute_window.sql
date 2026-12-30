-- Founder, 6 December 2026 (review 5, M4): the payment-dispute window of a city ride becomes a setting of the super
-- administrator, from 1 to 4 whole hours (4 at first), frozen on each ride when it ends; the referral bonuses of a ride
-- are held at its end and paid at the first Douala midnight after they are acquired (window over with no payment dispute
-- open, or the dispute decided without a full refund); a full refund before payment cancels them, nothing is posted.
-- The finished rides already there keep the old rule: 48 hours after their end. The bonuses they already paid (in their
-- release, at their end) are written below as paid, so that one table answers for every bonus.

-- The service's settings: one row per setting once changed (none means the default). Only names known here.
CREATE TABLE platform_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    name VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    int_value INT NOT NULL,
    updated_at DATETIME(6) NOT NULL,
    updated_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, name),
    CONSTRAINT fk_platform_setting_by FOREIGN KEY (gate_hash, updated_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_platform_setting_name CHECK (name IN ('payment_dispute_window_hours')),
    CONSTRAINT ck_platform_setting_window CHECK (name <> 'payment_dispute_window_hours' OR int_value BETWEEN 1 AND 4)
) ENGINE=InnoDB;

-- Every change, kept: who, when, the value, and the request's fingerprints (the same Idempotency-Key is one change).
CREATE TABLE platform_setting_change (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    name VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    int_value INT NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_platform_setting_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT fk_platform_setting_change_by FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_platform_setting_change_name CHECK (name IN ('payment_dispute_window_hours')),
    INDEX ix_platform_setting_change_at (gate_hash, name, changed_at)
) ENGINE=InnoDB;

-- Each finished city ride's own deadline for a payment dispute: its end plus the window in force when it ended.
ALTER TABLE ride_reservation ADD COLUMN dispute_until DATETIME(6) NULL;
UPDATE ride_reservation SET dispute_until = DATE_ADD(ended_at, INTERVAL 48 HOUR) WHERE state = 'finished' AND ended_at IS NOT NULL;

-- A referral bonus owed at the end of a ride, one row per ride and referrer (both parts together when he referred both
-- its client and its driver). HELD until paid (PAID, posted from Ouimoon's revenue to his earnings in its own journal
-- "referral-bonus:<id>") or CANCELLED (a full refund before payment, or a referrer whose account was deleted). The
-- ride's end and deadline are copied here, never changed. taken_back_xaf and unrecovered_xaf: only when a full refund
-- comes after payment (safety net), what came back from his earnings and what Ouimoon lost (never below zero).
CREATE TABLE referral_bonus (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ride_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    beneficiary_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    amount_xaf INT NOT NULL,
    state VARCHAR(9) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ride_ended_at DATETIME(6) NOT NULL,
    dispute_until DATETIME(6) NOT NULL,
    held_at DATETIME(6) NOT NULL,
    paid_at DATETIME(6) NULL,
    payout_midnight DATETIME(6) NULL,
    cancelled_at DATETIME(6) NULL,
    cancel_reason VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NULL,
    taken_back_at DATETIME(6) NULL,
    taken_back_xaf INT NULL,
    unrecovered_xaf INT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_referral_bonus_ride UNIQUE (gate_hash, ride_id, beneficiary_account_id),
    CONSTRAINT fk_referral_bonus_ride FOREIGN KEY (gate_hash, ride_id) REFERENCES ride_reservation(gate_hash, id),
    CONSTRAINT fk_referral_bonus_beneficiary FOREIGN KEY (gate_hash, beneficiary_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_referral_bonus_amount CHECK (amount_xaf > 0),
    CONSTRAINT ck_referral_bonus_deadline CHECK (dispute_until > ride_ended_at),
    CONSTRAINT ck_referral_bonus_state CHECK (
        (state = 'HELD' AND paid_at IS NULL AND payout_midnight IS NULL AND cancelled_at IS NULL AND cancel_reason IS NULL)
        OR (state = 'PAID' AND paid_at IS NOT NULL AND payout_midnight IS NOT NULL AND cancelled_at IS NULL AND cancel_reason IS NULL)
        OR (state = 'CANCELLED' AND paid_at IS NULL AND cancelled_at IS NOT NULL AND cancel_reason IN ('FULL_REFUND', 'REFERRER_GONE'))),
    CONSTRAINT ck_referral_bonus_take_back CHECK ((taken_back_at IS NULL AND taken_back_xaf IS NULL AND unrecovered_xaf IS NULL)
        OR (state = 'PAID' AND taken_back_at IS NOT NULL AND taken_back_xaf >= 0 AND unrecovered_xaf >= 0
            AND taken_back_xaf + unrecovered_xaf = amount_xaf)),
    INDEX ix_referral_bonus_due (gate_hash, state, dispute_until),
    INDEX ix_referral_bonus_beneficiary (gate_hash, beneficiary_account_id, state)
) ENGINE=InnoDB;

-- The bonuses paid before this change: each line of a finished ride's release into the earnings of someone who is not
-- its driver (one per person, both parts together), paid on the day of the release; one taken back already after a full
-- refund (its line in "referral-reversal:ride:<id>" out of his earnings) stays taken back, in full as it was then.
INSERT INTO referral_bonus (gate_hash, id, ride_id, beneficiary_account_id, amount_xaf, state, ride_ended_at, dispute_until, held_at,
        paid_at, payout_midnight, taken_back_at, taken_back_xaf, unrecovered_xaf)
SELECT b.gate_hash, UUID(), b.ride_id, b.beneficiary, b.amount, 'PAID', b.ended_at, b.dispute_until, b.ended_at, b.paid_at,
        DATE_SUB(TIMESTAMP(DATE(DATE_ADD(b.paid_at, INTERVAL 1 HOUR))), INTERVAL 1 HOUR),
        b.taken_at, CASE WHEN b.taken_at IS NULL THEN NULL ELSE b.amount END, CASE WHEN b.taken_at IS NULL THEN NULL ELSE 0 END
FROM (
    SELECT r.gate_hash, r.id AS ride_id, SUBSTRING(e.credit_account, 6) AS beneficiary, SUM(e.amount_xaf) AS amount, r.ended_at,
            r.dispute_until, MIN(e.created_at) AS paid_at,
            (SELECT MIN(x.created_at) FROM ledger_entry x WHERE x.gate_hash = r.gate_hash
                AND x.journal = CONCAT('referral-reversal:ride:', r.id) AND x.debit_account = e.credit_account) AS taken_at
    FROM ride_reservation r
    JOIN ledger_entry e ON e.gate_hash = r.gate_hash AND e.journal = CONCAT('release:hold:ride:', r.id)
    WHERE r.state = 'finished' AND r.ended_at IS NOT NULL AND e.credit_account LIKE 'earn:%'
        AND e.credit_account <> CONCAT('earn:', r.driver_account_id)
    GROUP BY r.gate_hash, r.id, e.credit_account, r.ended_at, r.dispute_until
) b;

-- The founder's summaries that leave at most once a window (one per hour for the payment disputes waiting more than
-- 24 hours), also across a restart and with several servers: the last one claimed.
CREATE TABLE founder_notice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    last_sent_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, kind),
    CONSTRAINT ck_founder_notice_kind CHECK (kind IN ('PAYMENT_DISPUTES_OVERDUE'))
) ENGINE=InnoDB;

-- The payment disputes of a ride, read by the payout run and the founder's summary.
ALTER TABLE incident ADD INDEX ix_incident_ride_category (gate_hash, ride_reservation_id, category, state);
