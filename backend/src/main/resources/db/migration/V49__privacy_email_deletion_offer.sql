-- K46, after the second review of 5 December 2026: a small balance is given up only with the person's own proof. The code
-- e-mail states the balance left when the code was sent (offered_xaf, 0 when none or when it can still be withdrawn);
-- sending the code back gives up that exact amount. If the balance has changed by then, the agent sends a new code.
ALTER TABLE privacy_email_deletion ADD COLUMN offered_xaf INT NOT NULL DEFAULT 0;
ALTER TABLE privacy_email_deletion ADD CONSTRAINT ck_privacy_email_deletion_offered CHECK (offered_xaf >= 0 AND offered_xaf < 10000
    AND (account_id IS NOT NULL OR offered_xaf = 0));
