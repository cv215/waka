-- R14 (founder, 3 December 2026): what the provider is expected to charge WAKA for each withdrawal, kept for
-- reconciliation like expected_provider_cost_xaf on payments. Older withdrawals keep 0 (not recorded then).
ALTER TABLE withdrawal
    ADD COLUMN expected_provider_cost_xaf INT NOT NULL DEFAULT 0 AFTER fee_xaf,
    ADD CONSTRAINT ck_withdrawal_provider_cost CHECK (expected_provider_cost_xaf >= 0);
