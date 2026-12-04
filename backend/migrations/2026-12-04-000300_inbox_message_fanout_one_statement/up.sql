-- `inbox_message_inserted` ran one statement per member of the message's group (and per user who may read every message) inside the
-- sender's transaction, so a message addressed to a huge number of users cost that many statements while holding a pooled
-- connection. The same announcements as ONE `INSERT ... SELECT`, however many recipients there are.
CREATE OR REPLACE FUNCTION inbox_message_inserted() RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO inbox_events (user_id, kind, entity_id)
    SELECT u.id, 'MESSAGE', NEW.id
    FROM users u
    WHERE u.id = NEW.from_user_id
       OR u.id IN (
            SELECT m FROM messaging_groups g, unnest(g.sorted_user_ids) AS m
            WHERE g.id = NEW.messaging_group_id AND m IS NOT NULL
       )
       OR u.permissions @> '["READ_ALL_SYSTEM_MESSAGES"]'::jsonb;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
