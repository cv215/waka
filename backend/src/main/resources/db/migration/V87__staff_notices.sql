-- Fondateur, 16 décembre 2026 : « je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur ce
-- qui concerne leur travail ». Ce qui attend quelqu'un de l'équipe, qui en est prévenu, et les téléphones de l'équipe.
-- Aucun nom, aucun montant, aucun numéro : un genre de travail, la référence interne de la chose, et des heures.

-- Une chose qui attend (un dossier, un signalement...). open_marker : une seule fois à la fois ; si elle est traitée puis
-- attend de nouveau (une décision contestée), c'est une nouvelle ligne.
CREATE TABLE staff_notice (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    subject_ref VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    open_marker TINYINT NULL,
    -- Depuis quand la chose attend (affiché), et quand le serveur l'a vue.
    waiting_since DATETIME(6) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    ended_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_staff_notice_open UNIQUE (gate_hash, kind, subject_ref, open_marker),
    CONSTRAINT ck_staff_notice_kind CHECK (kind REGEXP '^[A-Z_]{3,24}$'),
    CONSTRAINT ck_staff_notice_open CHECK ((open_marker = 1 AND ended_at IS NULL) OR (open_marker IS NULL AND ended_at IS NOT NULL)),
    CONSTRAINT ck_staff_notice_dates CHECK (ended_at IS NULL OR ended_at >= created_at),
    INDEX ix_staff_notice_ended (gate_hash, ended_at)
) ENGINE=InnoDB;

-- Qui en est prévenu, choisi au moment où la chose arrive (et revérifié à chaque lecture et à chaque envoi).
-- push_state : due (à envoyer), sending (en cours), sent (arrivé au service d'envoi), none (pas de téléphone, déjà lu ou déjà traité).
-- push_reached : les appareils déjà servis quand un autre n'a pas pu l'être ; seul celui-là est réessayé.
CREATE TABLE staff_notice_recipient (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    notice_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    read_at DATETIME(6) NULL,
    push_state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    push_tries TINYINT NOT NULL DEFAULT 0,
    push_reached VARCHAR(190) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT '',
    pushed_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, notice_id, account_id),
    CONSTRAINT fk_staff_notice_recipient_notice FOREIGN KEY (gate_hash, notice_id) REFERENCES staff_notice(gate_hash, id),
    CONSTRAINT fk_staff_notice_recipient_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_staff_notice_recipient_push CHECK (push_state IN ('due', 'sending', 'sent', 'none')),
    CONSTRAINT ck_staff_notice_recipient_pushed CHECK (push_state NOT IN ('sending', 'sent') OR pushed_at IS NOT NULL),
    CONSTRAINT ck_staff_notice_recipient_tries CHECK (push_tries BETWEEN 0 AND 100),
    INDEX ix_staff_notice_recipient_account (gate_hash, account_id, read_at),
    INDEX ix_staff_notice_recipient_push (gate_hash, push_state, account_id)
) ENGINE=InnoDB;

-- Les sujets qu'une personne ne veut plus recevoir. Les urgences (un danger, les retraits arrêtés) n'y sont jamais.
CREATE TABLE staff_notice_mute (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    subject VARCHAR(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    muted_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, account_id, subject),
    CONSTRAINT fk_staff_notice_mute_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_staff_notice_mute_subject CHECK (subject REGEXP '^[a-z]{3,16}$')
) ENGINE=InnoDB;

-- Les téléphones et navigateurs où une personne de l'équipe a touché « Activer » : leur adresse d'envoi est chiffrée, et
-- retrouvée par son empreinte à clé. failing_since : les derniers envois y ont été refusés (la page le dit).
CREATE TABLE staff_push_device (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    token_cipher VARBINARY(4200) NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    label VARCHAR(60) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    last_seen_at DATETIME(6) NOT NULL,
    failing_since DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_staff_push_device_token UNIQUE (gate_hash, token_mac),
    CONSTRAINT fk_staff_push_device_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_staff_push_device_dates CHECK (last_seen_at >= created_at),
    INDEX ix_staff_push_device_account (gate_hash, account_id, last_seen_at)
) ENGINE=InnoDB;
