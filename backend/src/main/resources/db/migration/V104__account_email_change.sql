-- K81 (22 décembre 2026) : la personne voit l'adresse e-mail de son compte, la confirme et la change elle-même.
-- Rien n'est modifié dans les comptes existants : les deux sortes de codes et la date du dernier changement d'adresse.

-- CONFIRM : un code envoyé à l'adresse du compte pour la confirmer. CHANGE : un code envoyé à la nouvelle adresse.
ALTER TABLE identity_email_code DROP CHECK ck_email_code_purpose;
ALTER TABLE identity_email_code ADD CONSTRAINT ck_email_code_purpose
    CHECK (purpose IN ('SIGNUP', 'RESET', 'PAYOUT', 'DELETE', 'CONFIRM', 'CHANGE'));

-- Les codes d'un compte se comptent aussi par compte : essayer adresse après adresse ne donne pas plus d'envois.
ALTER TABLE identity_email_code ADD KEY ix_email_code_account (gate_hash, account_id, created_at);

-- Après un changement d'adresse, le numéro de retrait attend un délai de sécurité avant de pouvoir changer.
ALTER TABLE identity_account ADD COLUMN email_changed_at DATETIME(6) NULL;
