-- What the candidate said about a missing piece when sending the file: "absent" (he does not have it)
-- or "unable" (he cannot provide it now). Only codes are stored (a vehicle field name, a photo view or a
-- document code), never a value. Each sending replaces the previous answers of the same file.
CREATE TABLE admission_declaration (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    application_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item_code VARCHAR(40) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    answer VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    declared_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, application_id, item_code),
    CONSTRAINT ck_admission_declaration_answer CHECK (answer IN ('absent', 'unable')),
    CONSTRAINT fk_admission_declaration_application FOREIGN KEY (gate_hash, application_id)
        REFERENCES driver_application(gate_hash, id)
);
