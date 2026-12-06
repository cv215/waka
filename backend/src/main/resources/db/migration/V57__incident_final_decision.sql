-- Founder, 6 December 2026 (review 8, M-1): « 20e décision définitive », and the agent in charge may close an incident
-- definitively at any decision, even the first. A final decision is never contested, nor followed by a reply or another
-- decision; FINANCE still settles the refund request it may have created. The twentieth decision is always final.
ALTER TABLE incident ADD COLUMN decision_final TINYINT(1) NOT NULL DEFAULT 0;

-- An incident that already holds twenty decisions could take no other: it is closed now, decided (one contested after
-- its twentieth decision could never have been answered). Its version moves, so that a page read before sees the change.
UPDATE incident i SET i.decision_final = 1, i.state = 'decided', i.version = i.version + 1
WHERE (SELECT COUNT(*) FROM incident_message m WHERE m.gate_hash = i.gate_hash AND m.incident_id = i.id AND m.kind = 'decision') >= 20;

ALTER TABLE incident
    ADD CONSTRAINT ck_incident_final CHECK (decision_final IN (0, 1) AND (decision_final = 0 OR state = 'decided'));
