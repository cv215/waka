-- Founder, 16 December 2026 (« oui affiche le ») : while the provider has not activated the withdrawals of Ouimoon, the
-- app says « Retraits bientôt ouverts » instead of showing a failure. The answer is read from the withdrawals
-- themselves: the provider's own short code when it refused one at once (« payout_not_enabled »), never a sentence, a
-- number or a name. A withdrawal it takes opens them for everybody, with nothing to press. Older withdrawals keep NULL.
ALTER TABLE withdrawal
    ADD COLUMN refusal_code VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL AFTER state,
    ADD CONSTRAINT ck_withdrawal_refusal CHECK (refusal_code IS NULL OR state = 'failed');
