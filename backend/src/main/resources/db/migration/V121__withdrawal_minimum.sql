-- K104 (founder, 28 December 2026): the smallest withdrawal becomes a setting of the super administrator, from 500 to 10 000 F
-- by steps of 100 F. No row means the value in force until now, 2 000 F: nothing changes before he changes it.
ALTER TABLE platform_setting
    DROP CHECK ck_platform_setting_name,
    ADD CONSTRAINT ck_platform_setting_name CHECK (name IN ('payment_dispute_window_hours', 'withdrawal_minimum_xaf')),
    ADD CONSTRAINT ck_platform_setting_minimum CHECK (name <> 'withdrawal_minimum_xaf' OR (int_value BETWEEN 500 AND 10000 AND MOD(int_value, 100) = 0));

ALTER TABLE platform_setting_change
    DROP CHECK ck_platform_setting_change_name,
    ADD CONSTRAINT ck_platform_setting_change_name CHECK (name IN ('payment_dispute_window_hours', 'withdrawal_minimum_xaf'));
