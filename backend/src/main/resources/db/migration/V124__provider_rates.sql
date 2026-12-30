-- K108. Fondateur, 30 décembre 2026 : « il faut aussi faire une alerte sur les frais saspay ou d'un autre agrégateur de
-- paiement dans le cas où ça change et le mettre dans l'app pour recalculer au cas où », puis « Prévenir, je valide » et
-- « Les retraits seulement ». Rien ne change tant que personne n'a rien appliqué : sans ligne ici, les tarifs restent ceux
-- du 30 décembre 2026 (3 %, plus 100 F au-dessus de 2 000 F ; retrait 2,7 % + 100 F).

-- Les tarifs appliqués, dans l'ordre : le dernier compte. Une ligne n'est jamais modifiée ni effacée ; chacune porte son
-- sceau (money_seal, PROVIDER_RATES), et une ligne écrite à la main ne compte pas. Écriture : « 3000+100>2000 », soit 3 %
-- (millièmes de pour cent) et 100 F au-dessus de 2 000 F ; paiement MTN, paiement Orange, retrait MTN, retrait Orange.
-- « listed » : ce que le prestataire annonçait à ce moment-là. Si la personne a écrit autre chose, elle le savait déjà.
CREATE TABLE provider_rates (
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    rates VARCHAR(96) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    listed VARCHAR(96) CHARACTER SET ascii COLLATE ascii_bin NULL,
    applied_at DATETIME(6) NOT NULL,
    applied_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT uq_provider_rates UNIQUE (gate_hash, id),
    CONSTRAINT ck_provider_rates_rates CHECK (rates REGEXP '^([0-9]{1,6}[+][0-9]{1,6}>[0-9]{1,6} ){2}[0-9]{1,6}[+][0-9]{1,6} [0-9]{1,6}[+][0-9]{1,6}$'),
    INDEX ix_provider_rates_last (gate_hash, provider, seq)
) ENGINE=InnoDB;

-- Ce que le prestataire annonce, lu chez lui : la dernière lecture, et combien de fois de suite elle a dit la même chose.
-- « silent_since » : depuis quand sa liste ne se lit plus ; « operations_silent_since » : depuis quand ses opérations ne se lisent
-- plus ; « fees_silent_since » : première opération sans ses frais, « fees_unsaid_at » : la dernière.
CREATE TABLE provider_rates_read (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    rates VARCHAR(96) CHARACTER SET ascii COLLATE ascii_bin NULL,
    times INT NOT NULL,
    since_at DATETIME(6) NULL,
    last_at DATETIME(6) NULL,
    silent_since DATETIME(6) NULL,
    operations_silent_since DATETIME(6) NULL,
    fees_silent_since DATETIME(6) NULL,
    fees_unsaid_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, provider),
    CONSTRAINT ck_provider_rates_read CHECK ((rates IS NULL AND since_at IS NULL AND last_at IS NULL)
        OR (rates IS NOT NULL AND since_at IS NOT NULL AND last_at IS NOT NULL)),
    CONSTRAINT ck_provider_rates_read_unsaid CHECK ((fees_silent_since IS NULL) = (fees_unsaid_at IS NULL))
) ENGINE=InnoDB;

-- Une différence avec les tarifs appliqués. « list » : ses tarifs annoncés ont changé. « payment » : il a pris autre chose
-- que prévu sur une opération. Une seule ouverte à la fois par origine. « applied », « kept » : décidé ; « gone » : revenu.
CREATE TABLE provider_rates_notice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    provider VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    source VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    rates VARCHAR(96) CHARACTER SET ascii COLLATE ascii_bin NULL,
    incoming TINYINT(1) NULL,
    method VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NULL,
    amount_xaf BIGINT NULL,
    expected_xaf BIGINT NULL,
    taken_xaf BIGINT NULL,
    summary VARCHAR(400) NOT NULL,
    state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    open_marker TINYINT NULL,
    found_at DATETIME(6) NOT NULL,
    told_at DATETIME(6) NULL,
    closed_at DATETIME(6) NULL,
    closed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_provider_rates_notice_open UNIQUE (gate_hash, provider, source, open_marker),
    CONSTRAINT ck_provider_rates_notice_rates CHECK (rates REGEXP '^([0-9]{1,6}[+][0-9]{1,6}>[0-9]{1,6} ){2}[0-9]{1,6}[+][0-9]{1,6} [0-9]{1,6}[+][0-9]{1,6}$'),
    CONSTRAINT ck_provider_rates_notice_source CHECK ((source = 'list' AND rates IS NOT NULL AND taken_xaf IS NULL)
        OR (source = 'payment' AND rates IS NULL AND incoming IS NOT NULL AND method IS NOT NULL AND amount_xaf IS NOT NULL
            AND expected_xaf IS NOT NULL AND taken_xaf IS NOT NULL)),
    CONSTRAINT ck_provider_rates_notice_state CHECK ((state = 'open' AND open_marker = 1 AND closed_at IS NULL)
        OR (state IN ('applied', 'kept', 'gone') AND open_marker IS NULL AND closed_at IS NOT NULL)),
    INDEX ix_provider_rates_notice_open (gate_hash, state, found_at)
) ENGINE=InnoDB;

ALTER TABLE founder_control_change
    DROP CHECK ck_founder_control_change_control,
    ADD CONSTRAINT ck_founder_control_change_control CHECK (control IN ('service', 'subscription', 'android', 'announcement', 'prices',
        'provider_rates'));

ALTER TABLE founder_notice
    DROP CHECK ck_founder_notice_kind,
    ADD CONSTRAINT ck_founder_notice_kind CHECK (kind IN ('PAYMENT_DISPUTES_OVERDUE', 'LEDGER_ALARM', 'PROVIDER_GAPS', 'PROVIDER_CHECK_LATE',
        'WITHDRAWALS_REOPENED', 'PROVIDER_RATES', 'PROVIDER_RATES_SILENT'));
