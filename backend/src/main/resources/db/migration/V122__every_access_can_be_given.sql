-- Founder, 30 December 2026 (K106: « permet moi de pouvoir donner vraiment tout les acces »): what the super administrator
-- alone opened becomes six accesses he may give. Nobody receives anything here: a right carries a seal only the server makes.
ALTER TABLE admin_grant
    DROP CHECK ck_admin_grant_function,
    ADD CONSTRAINT ck_admin_grant_function CHECK (admin_function IN
        ('ADMISSION','ASSISTANCE','FINANCE','AUDIT','HABILITATIONS','PRIVACY','TEAM','STATISTICS','MEDIA','PROMOTIONS',
         'EMAIL_BUDGET','CONNECTION_ZONES','STATISTICS_RESET','SUPPORT_MAIL','PROMOTION_APPROVAL','CONTROLS','LIVE_RIDES',
         'SETTINGS','MAPS','FOUNDER_NOTES','DIRECTION'));
