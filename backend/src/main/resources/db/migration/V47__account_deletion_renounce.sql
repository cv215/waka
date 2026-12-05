-- Review of 5 December 2026 (account deletion): a pocket can be withdrawn only from 2 000 F plus its fee, so a balance
-- given up can reach that amount less 1 F in each pocket (about 4 350 F in all), above the first bound. renounced_xaf now
-- holds, from the closure, the exact balance the person accepted to give up; at the erasure, what was really given up,
-- never more.
ALTER TABLE account_deletion DROP CHECK ck_account_deletion_renounced;
ALTER TABLE account_deletion ADD CONSTRAINT ck_account_deletion_renounced CHECK (renounce_accepted IN (0, 1)
    AND renounced_xaf >= 0 AND renounced_xaf < 10000 AND (renounce_accepted = 1 OR renounced_xaf = 0));
