-- R14 (founder, 3 December 2026): a gauge of WAKA's balance at the payment provider, as its API reports it, against
-- the balance it started from. One row per provider: a new provider starts its own gauge. The starting balance is
-- the first reading above zero, until FINANCE sets it again (audited). Below 20 % of it, the administration warns.
CREATE TABLE provider_balance_gauge (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reference_xaf BIGINT NOT NULL,
    reference_at DATETIME(6) NULL,
    available_xaf BIGINT NOT NULL,
    pending_xaf BIGINT NOT NULL,
    frozen_xaf BIGINT NOT NULL,
    is_frozen BOOLEAN NOT NULL,
    read_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, provider),
    CONSTRAINT ck_provider_gauge_amounts CHECK (reference_xaf >= 0 AND available_xaf >= 0 AND pending_xaf >= 0 AND frozen_xaf >= 0),
    CONSTRAINT ck_provider_gauge_reference CHECK ((reference_xaf = 0) = (reference_at IS NULL))
);
