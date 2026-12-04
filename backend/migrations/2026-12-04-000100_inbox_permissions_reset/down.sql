DROP TRIGGER inbox_permissions_changed ON users;
DROP FUNCTION inbox_permissions_changed();
DELETE FROM inbox_events WHERE kind = 'RESET';
ALTER TABLE inbox_events DROP CONSTRAINT inbox_events_kind_check;
ALTER TABLE inbox_events ADD CONSTRAINT inbox_events_kind_check
    CHECK (kind IN ('MESSAGE', 'TAG', 'SUBSCRIPTION', 'FULFILLMENT'));
