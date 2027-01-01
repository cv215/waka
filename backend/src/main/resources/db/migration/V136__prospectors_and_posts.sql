-- K119. Founder, 1 January 2027: « faut mettre dans l'admin le role de prospect qui doivent deja avoir un compte ouimoon [...] ils
-- peuvent voir le nom des personnes qu'ils ont enregistré et leur nombre via leur code de prospect qui dans ce cas remplacera
-- le code de parainage [...] et permet moi de facilement géré chaque personnes de l'admin et chaque poste à mon bon vouloir ».
-- Nobody receives anything here: a right, a post, a setting, a pause and a link each carry a seal only the server makes.

-- « Mes inscrits »: the only page of a prospector. No other post carries it, and it is never given one by one.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES','STATISTICS_RESET','SUPPORT_MAIL','PROMOTION_APPROVAL','CONTROLS','LIVE_RIDES',
         'SETTINGS','MAPS','FOUNDER_NOTES','DIRECTION','PROSPECTION'));

-- The post of prospector, and the pause of a member: his rights are ended at once; paused_grants says which ones he gets back.
ALTER TABLE admin_staff_post
    DROP CHECK ck_admin_staff_post_post,
    ADD CONSTRAINT ck_admin_staff_post_post CHECK (post IN ('SUPPLEANT','EXAMINATEUR','SERVICE_CLIENT','FINANCES','RH',
        'MARKETING','PUBLICITAIRE','DESIGNER','GRAPHISTE','AUDITEUR','PROSPECTEUR')),
    ADD CONSTRAINT ck_admin_staff_post_prospector CHECK (post <> 'PROSPECTEUR' OR post_level = 'MEMBRE'),
    ADD COLUMN paused_at DATETIME(6) NULL,
    ADD COLUMN paused_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN paused_grants VARCHAR(1024) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD CONSTRAINT ck_admin_staff_post_pause CHECK ((paused_at IS NULL) = (paused_by IS NULL) AND (paused_at IS NULL) = (paused_grants IS NULL));

-- Who is invited as a prospector: the town of his future code, or the former commercial whose code becomes his.
ALTER TABLE admin_invitation
    DROP CHECK ck_admin_invitation_post,
    ADD CONSTRAINT ck_admin_invitation_post CHECK (post IN ('SUPPLEANT','EXAMINATEUR','SERVICE_CLIENT','FINANCES','RH',
        'MARKETING','PUBLICITAIRE','DESIGNER','GRAPHISTE','AUDITEUR','PROSPECTEUR')),
    ADD CONSTRAINT ck_admin_invitation_prospector CHECK (post <> 'PROSPECTEUR' OR post_level = 'MEMBRE'),
    ADD COLUMN city VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD COLUMN commercial_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD CONSTRAINT ck_admin_invitation_city CHECK (city IS NULL OR city IN ('YAOUNDE','DOUALA','OTHER')),
    ADD CONSTRAINT ck_admin_invitation_code CHECK ((post = 'PROSPECTEUR') = (city IS NOT NULL OR commercial_id IS NOT NULL));

-- What the founder changed in what a post opens, apart from what it opens by itself: « added » and « removed », names of
-- functions separated by commas. No row, or two empty lists: the post as it was at the start.
CREATE TABLE admin_post_setting (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id VARCHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    added VARCHAR(512) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    removed VARCHAR(512) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_by CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    changed_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT fk_admin_post_setting_author FOREIGN KEY (gate_hash, changed_by) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_admin_post_setting_id CHECK (id REGEXP '^[A-Z_]{2,24}-(CHEF|MEMBRE)$')
) ENGINE=InnoDB;

-- The commercials become prospectors: their codes, their printed QR codes and the drivers already counted stay. account_id:
-- the Ouimoon account of the person, NULL for a former commercial not linked yet.
ALTER TABLE commercial
    ADD COLUMN account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD CONSTRAINT uq_commercial_account UNIQUE (gate_hash, account_id),
    ADD CONSTRAINT fk_commercial_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id);

-- side: the door the person came through. Somebody who starts a driver's file is counted with the drivers from then on. The apps of
-- before did not say which door it was, and clients could give a code too: with the clients until a driver's file is started.
-- named: whether the person read, before keeping the code, that the prospector sees their first name and initial. Those who
-- came before today were told the opposite: they stay counted, without a name.
ALTER TABLE commercial_link
    ADD COLUMN side VARCHAR(6) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'CLIENT',
    ADD COLUMN named TINYINT NOT NULL DEFAULT 0,
    ADD CONSTRAINT ck_commercial_link_side CHECK (side IN ('DRIVER','CLIENT')),
    ADD CONSTRAINT ck_commercial_link_named CHECK (named IN (0, 1));

-- « sauf avis contraire de ma part »: a sponsor the founder gave himself.
ALTER TABLE referral_link
    DROP CHECK ck_referral_link_source,
    ADD CONSTRAINT ck_referral_link_source CHECK (source IN ('self_service','founder'));
