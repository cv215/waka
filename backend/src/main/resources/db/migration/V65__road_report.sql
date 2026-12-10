-- Founder, 10 December 2026: drivers report road events (traffic jam, accident, road check, speed camera), seen by
-- drivers only. One driver's report is « attention »; at least two distinct drivers reporting the same kind within
-- 500 m confirm it. It ends by itself (lifetime of its kind from the latest confirmation) or after two distinct
-- « Plus là ». No reporter, account or vote ever leaves the server; rows are erased an hour after the end.
CREATE TABLE road_report (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind VARCHAR(8) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    latitude DECIMAL(8,6) NOT NULL,
    longitude DECIMAL(9,6) NOT NULL,
    created_at DATETIME(6) NOT NULL,
    last_seen_at DATETIME(6) NOT NULL,
    expires_at DATETIME(6) NOT NULL,
    confirmations INT NOT NULL,
    gone_votes INT NOT NULL DEFAULT 0,
    state VARCHAR(6) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ended_at DATETIME(6) NULL,
    PRIMARY KEY (gate_hash, id),
    CONSTRAINT ck_road_report_kind CHECK (kind IN ('traffic', 'accident', 'check', 'camera')),
    CONSTRAINT ck_road_report_state CHECK ((state = 'active' AND ended_at IS NULL) OR (state = 'ended' AND ended_at IS NOT NULL)),
    CONSTRAINT ck_road_report_counts CHECK (confirmations >= 1 AND gone_votes BETWEEN 0 AND 2),
    CONSTRAINT ck_road_report_position CHECK (latitude BETWEEN 1.5 AND 13.2 AND longitude BETWEEN 8.3 AND 16.3),
    CONSTRAINT ck_road_report_times CHECK (last_seen_at >= created_at AND expires_at > last_seen_at),
    INDEX ix_road_report_area (gate_hash, state, latitude, longitude),
    INDEX ix_road_report_expiry (gate_hash, expires_at)
) ENGINE=InnoDB;

-- A driver counts once per report and per vote: 'seen' (he reported it, or confirmed it) and 'gone' (« Plus là »). The
-- votes also give the hourly limits of each driver. Never returned to anyone.
CREATE TABLE road_report_vote (
    gate_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    report_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vote VARCHAR(4) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    voted_at DATETIME(6) NOT NULL,
    PRIMARY KEY (gate_hash, report_id, account_id, vote),
    CONSTRAINT fk_road_report_vote_report FOREIGN KEY (gate_hash, report_id) REFERENCES road_report(gate_hash, id),
    CONSTRAINT fk_road_report_vote_account FOREIGN KEY (gate_hash, account_id) REFERENCES identity_account(gate_hash, id),
    CONSTRAINT ck_road_report_vote CHECK (vote IN ('seen', 'gone')),
    INDEX ix_road_report_vote_account (gate_hash, account_id, vote, voted_at)
) ENGINE=InnoDB;
