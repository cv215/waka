-- Founder, 9 December 2026: Ouimoon stays without cash. A client (or a driver) may report that the other asked to be
-- paid in cash; the assistance warns, then suspends the account (decisions driver_warning, then account_review).
ALTER TABLE incident
    DROP CHECK ck_incident_category,
    ADD CONSTRAINT ck_incident_category CHECK (category IN ('no_show_dispute', 'safety', 'behaviour', 'payment', 'vehicle',
        'lost_item', 'delay', 'cash_request', 'other'));
