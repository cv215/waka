-- K114. Fondateur, 31 décembre 2026 : « fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer
-- des images et d'ecrire aussi à chacun individuellement ». Les messages de l'équipe : toute l'équipe, le groupe d'un service,
-- et le fondateur ou le suppléant avec chacun. Textes et images chiffrés, gardés un an.

-- conversation_id : calculé par le serveur avec une clé, d'après qui est dans la conversation ; il ne dit rien à lui seul.
-- seq : l'ordre des messages. Retiré : le texte et l'image sont effacés, la ligne dit seulement par qui.
CREATE TABLE team_message (
    seq BIGINT NOT NULL AUTO_INCREMENT,
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    conversation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    author_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(5) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    text_cipher VARBINARY(8300) NULL,
    photo_file_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    photo_width SMALLINT NULL,
    photo_height SMALLINT NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    payload_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    removed_at DATETIME(6) NULL,
    removed_by VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL,
    erase_after DATETIME(6) NOT NULL,
    PRIMARY KEY (seq),
    CONSTRAINT uq_team_message_id UNIQUE (gate_hash, id),
    CONSTRAINT uq_team_message_request UNIQUE (gate_hash, request_mac),
    CONSTRAINT uq_team_message_photo UNIQUE (gate_hash, photo_file_id),
    CONSTRAINT fk_team_message_author FOREIGN KEY (gate_hash, author_account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_team_message_removed CHECK ((removed_at IS NULL) = (removed_by IS NULL) AND (removed_by IS NULL OR removed_by IN ('author', 'founder'))),
    CONSTRAINT ck_team_message_content CHECK (kind IN ('text', 'photo') AND IF(removed_at IS NOT NULL, text_cipher IS NULL AND photo_file_id IS NULL,
        IF(kind = 'text', text_cipher IS NOT NULL AND photo_file_id IS NULL, photo_file_id IS NOT NULL AND text_cipher IS NULL))),
    INDEX ix_team_message_conversation (gate_hash, conversation_id, seq),
    INDEX ix_team_message_removed (gate_hash, conversation_id, removed_at),
    INDEX ix_team_message_author (gate_hash, author_account_id, created_at),
    INDEX ix_team_message_erase (gate_hash, erase_after)
) ENGINE=InnoDB;

-- Jusqu'où chaque personne a lu chaque conversation.
CREATE TABLE team_message_reader (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    conversation_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    read_seq BIGINT NOT NULL,
    PRIMARY KEY (gate_hash, account_id, conversation_id),
    CONSTRAINT fk_team_message_reader_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;

-- Jusqu'où les téléphones de chaque personne ont été prévenus, et quand la dernière fois.
CREATE TABLE team_message_told (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    told_seq BIGINT NOT NULL,
    told_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, account_id),
    CONSTRAINT fk_team_message_told_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id)
) ENGINE=InnoDB;
