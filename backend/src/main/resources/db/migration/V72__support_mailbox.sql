-- Founder, 13 December 2026: the assistance mailbox (assistance@ouimoon.com), read and answered from the administration
-- by the members he or the chief of the customer service allows (SUPPORT_MAIL). Addresses, subjects and texts are
-- kept encrypted; attachments (images and PDF only) live encrypted in the private directory, never in this database.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES','STATISTICS_RESET','SUPPORT_MAIL'));

CREATE TABLE support_mail_thread (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reference CHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    correspondent_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    correspondent_cipher VARBINARY(1024) NOT NULL,
    subject_cipher VARBINARY(1024) NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(6) NOT NULL,
    last_message_at DATETIME(6) NOT NULL,
    last_direction CHAR(3) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    message_count INT NOT NULL,
    -- Cloudflare found the sender's address authentic (DMARC pass) for at least one received message, or a member wrote
    -- first. Otherwise an answer never repeats the subject the unknown sender chose (review of 13 December 2026).
    sender_verified BOOLEAN NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_support_mail_thread_reference UNIQUE (gate_hash, reference),
    INDEX idx_support_mail_thread_recent (gate_hash, last_message_at, id),
    INDEX idx_support_mail_thread_correspondent (gate_hash, correspondent_mac),
    CONSTRAINT ck_support_mail_thread_direction CHECK (last_direction IN ('in', 'out')),
    CONSTRAINT ck_support_mail_thread_reference CHECK (reference REGEXP '^[A-HJ-NP-Z2-9]{8}$'),
    CONSTRAINT ck_support_mail_thread_count CHECK (message_count >= 0)
);

CREATE TABLE support_mail_message (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    thread_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    direction CHAR(3) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    -- Received: the Message-ID, kept encrypted for the replies, and its MAC so that a message is stored once.
    header_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    message_id_cipher VARBINARY(1024) NULL,
    -- Sent: who sent it, the key against a double click, the MAC of what was asked, and whether it left.
    sender_account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    request_key CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    request_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    send_state VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL,
    -- Sent: the MAC of the Message-ID Cloudflare gave it, so that the answer quoting it finds its conversation.
    sent_id_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    subject_cipher VARBINARY(1024) NOT NULL,
    body_cipher MEDIUMBLOB NOT NULL,
    key_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    refused_attachments INT NOT NULL DEFAULT 0,
    -- Received: whether Cloudflare found the sender's address authentic (DMARC pass); null for what a member sent.
    sender_verified BOOLEAN NULL,
    occurred_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT uq_support_mail_message_header UNIQUE (gate_hash, header_mac),
    CONSTRAINT uq_support_mail_message_request UNIQUE (gate_hash, sender_account_id, request_key),
    INDEX idx_support_mail_message_thread (gate_hash, thread_id, occurred_at),
    INDEX idx_support_mail_message_sender (gate_hash, direction, sender_account_id, occurred_at),
    INDEX idx_support_mail_message_sent_id (gate_hash, sent_id_mac),
    CONSTRAINT fk_support_mail_message_thread FOREIGN KEY (gate_hash, thread_id) REFERENCES support_mail_thread (gate_hash, id),
    CONSTRAINT ck_support_mail_message_direction CHECK (direction IN ('in', 'out')),
    CONSTRAINT ck_support_mail_message_sides CHECK (
        (direction = 'in' AND header_mac IS NOT NULL AND sender_account_id IS NULL AND request_key IS NULL AND send_state IS NULL
            AND sent_id_mac IS NULL AND sender_verified IS NOT NULL)
        OR (direction = 'out' AND header_mac IS NULL AND sender_verified IS NULL AND sender_account_id IS NOT NULL AND request_key IS NOT NULL
            AND request_mac IS NOT NULL AND send_state IN ('sending', 'sent', 'failed'))),
    CONSTRAINT ck_support_mail_message_refused CHECK (refused_attachments BETWEEN 0 AND 100)
);

CREATE TABLE support_mail_attachment (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    message_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    file_name_cipher VARBINARY(1024) NOT NULL,
    content_type VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    byte_size INT NOT NULL,
    position TINYINT NOT NULL,
    created_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    UNIQUE KEY uk_support_mail_attachment_position (gate_hash, message_id, position),
    INDEX idx_support_mail_attachment_message (gate_hash, message_id),
    CONSTRAINT fk_support_mail_attachment_message FOREIGN KEY (gate_hash, message_id) REFERENCES support_mail_message (gate_hash, id),
    CONSTRAINT ck_support_mail_attachment_type CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
    CONSTRAINT ck_support_mail_attachment_size CHECK (byte_size BETWEEN 1 AND 5242880),
    CONSTRAINT ck_support_mail_attachment_position CHECK (position BETWEEN 0 AND 4)
);

-- Each signed delivery of the mail Worker is accepted once (a copied request is refused).
CREATE TABLE support_mail_delivery (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    signature_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    correspondent_mac CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
    received_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, signature_mac),
    INDEX idx_support_mail_delivery_recent (gate_hash, received_at),
    INDEX idx_support_mail_delivery_sender (gate_hash, correspondent_mac, received_at)
);
