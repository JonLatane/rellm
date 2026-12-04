CREATE OR REPLACE FUNCTION inbox_message_inserted() RETURNS TRIGGER AS $$
DECLARE
    member BIGINT;
BEGIN
    PERFORM inbox_record(NEW.from_user_id, 'MESSAGE', NEW.id);
    FOR member IN
        SELECT DISTINCT m FROM messaging_groups g, unnest(g.sorted_user_ids) AS m
        WHERE g.id = NEW.messaging_group_id AND m IS NOT NULL AND m IS DISTINCT FROM NEW.from_user_id
    LOOP
        PERFORM inbox_record(member, 'MESSAGE', NEW.id);
    END LOOP;
    FOR member IN
        SELECT id FROM users WHERE permissions @> '["READ_ALL_SYSTEM_MESSAGES"]'::jsonb AND id IS DISTINCT FROM NEW.from_user_id
    LOOP
        PERFORM inbox_record(member, 'MESSAGE', NEW.id);
    END LOOP;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
