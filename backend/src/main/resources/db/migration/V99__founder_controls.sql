-- Fondateur, 21 décembre 2026 : « laisse moi la main pour decider depuis cet espace quand l'activer et à combien et met aussi
-- d'autres fonctionnalité du style dans le mode admin pour que je puisse avoir une main mise total sur l'app », puis dans le
-- formulaire : « Éteint au départ », « Essai pour tous », « Les trois blocs ». Aucune ligne d'argent, de droit ou de poste
-- n'est ajoutée ici : sans ligne, l'abonnement est éteint, tous les services sont ouverts, aucun message n'est affiché, et
-- les prix restent ceux de launch-v7.

-- L'abonnement des chauffeurs particuliers : allumé ou éteint, son prix, la durée de l'essai, le jour où il commence, et
-- jusqu'à quand tout le monde a son essai (décidé à l'allumage, jamais raccourci ensuite). frozen_at : éteint, le moment où les
-- jours déjà payés se sont arrêtés de compter ; ils reprennent après l'essai si l'abonnement est rallumé.
CREATE TABLE subscription_policy (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    active BOOLEAN NOT NULL,
    price_xaf INT NOT NULL,
    trial_days INT NOT NULL,
    starts_at DATETIME(6) NULL,
    trial_until DATETIME(6) NULL,
    frozen_at DATETIME(6) NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT ck_subscription_policy_price CHECK (price_xaf BETWEEN 500 AND 20000),
    CONSTRAINT ck_subscription_policy_trial CHECK (trial_days BETWEEN 1 AND 90),
    CONSTRAINT ck_subscription_policy_dates CHECK (active = 0 OR (starts_at IS NOT NULL AND trial_until IS NOT NULL AND trial_until > starts_at
        AND frozen_at IS NULL))
) ENGINE=InnoDB;

-- L'abonnement s'éteint avec cette version : là où un particulier en a déjà acheté un, ses jours payés s'arrêtent de compter
-- maintenant et lui restent. Rien n'est touché à son achat ni à son argent.
INSERT INTO subscription_policy (gate_hash, active, price_xaf, trial_days, frozen_at, changed_at, changed_by)
SELECT DISTINCT gate_hash, 0, 3000, 7, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), 'V99' FROM subscription_period;

-- Une période garde le prix payé ; le prix n'est plus toujours 3 000 F.
ALTER TABLE subscription_period
    DROP CHECK ck_subscription_period_price,
    ADD CONSTRAINT ck_subscription_period_price CHECK (price_xaf BETWEEN 500 AND 20000);

-- Les services mis en pause. Une course ou un voyage en cours va toujours à son terme.
CREATE TABLE service_pause (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    service VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    paused BOOLEAN NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, service),
    CONSTRAINT ck_service_pause_service CHECK (service IN ('rides', 'vip', 'voyages', 'sign_ups', 'top_ups', 'withdrawals'))
) ENGINE=InnoDB;

-- Les applications Android : en dessous de « minimum », l'écran « Mets à jour Ouimoon » ; « latest » est la dernière publiée.
CREATE TABLE app_build_floor (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    app VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    minimum_build INT NOT NULL,
    latest_build INT NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash, app),
    CONSTRAINT ck_app_build_floor_app CHECK (app IN ('client', 'driver')),
    CONSTRAINT ck_app_build_floor_builds CHECK (minimum_build >= 0 AND latest_build >= minimum_build AND latest_build <= 100000)
) ENGINE=InnoDB;

-- Un message à tout le monde : affiché dans l'application jusqu'à ends_at, et envoyé une fois par notification si push = 1.
-- cursor_account : la dernière personne à qui l'envoi est parti, écrite avant l'envoi (jamais deux fois à la même).
CREATE TABLE announcement (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    text_fr VARCHAR(240) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL,
    text_en VARCHAR(240) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL,
    audience VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    tone VARCHAR(12) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    shown BOOLEAN NOT NULL,
    push BOOLEAN NOT NULL,
    created_at DATETIME(6) NOT NULL,
    created_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ends_at DATETIME(6) NOT NULL,
    withdrawn_at DATETIME(6) NULL,
    cursor_account CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    push_people INT NOT NULL DEFAULT 0,
    push_sent INT NOT NULL DEFAULT 0,
    push_done_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    INDEX ix_announcement_shown (gate_hash, ends_at),
    INDEX ix_announcement_push (gate_hash, push, push_done_at, created_at),
    CONSTRAINT ck_announcement_audience CHECK (audience IN ('everyone', 'passengers', 'drivers', 'private_drivers')),
    CONSTRAINT ck_announcement_tone CHECK (tone IN ('info', 'important')),
    CONSTRAINT ck_announcement_use CHECK (shown = 1 OR push = 1),
    CONSTRAINT ck_announcement_end CHECK (ends_at > created_at)
) ENGINE=InnoDB;

-- La grille des prix en vente, quand le fondateur l'a changée depuis l'administration. Sans ligne : launch-v7.
CREATE TABLE fare_choice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    version VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    previous_version VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (gate_hash),
    CONSTRAINT fk_fare_choice_version FOREIGN KEY (version) REFERENCES fare_schedule (version),
    CONSTRAINT fk_fare_choice_previous FOREIGN KEY (previous_version) REFERENCES fare_schedule (version)
) ENGINE=InnoDB;

-- Le prix de place sur lequel la commission du VIP est calculée, quand la place est descendue sous sa base.
ALTER TABLE fare_band
    ADD COLUMN vip_rule_unit_price_xaf INT NULL,
    ADD CONSTRAINT chk_fare_band_vip_rule CHECK (vip_rule_unit_price_xaf IS NULL OR (vip_price_xaf IS NOT NULL AND vip_rule_unit_price_xaf > 0));

-- Chaque commande du fondateur, dans l'ordre, avec sa clé d'idempotence (empreinte) : la même demande rejouée ne compte
-- qu'une fois, et les 40 commandes par jour au plus se comptent ici. Jamais modifiée ni effacée.
CREATE TABLE founder_control_change (
    seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    control VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    detail VARCHAR(160) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT uq_founder_control_change_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT ck_founder_control_change_control CHECK (control IN ('service', 'subscription', 'android', 'announcement', 'prices')),
    INDEX ix_founder_control_change_day (gate_hash, changed_at)
) ENGINE=InnoDB;
