-- The Inbox stream (`StreamInbox`, `inbox.proto`): a small change log of "something changed for this user" rows that the
-- server's inbox dispatcher polls (one query per process, not one per open stream -- see `logic::inbox_dispatcher`), so a
-- client holding a stream open learns about new/changed messages, tags and subscriptions without polling the API itself.
--
-- A row says only *what* changed (`kind` + `entity_id`, deliberately not a foreign key: the entity may be deleted, which
-- is itself a change worth announcing); a stream re-reads the entity as the user may see it when it delivers the event, so
-- nothing stale or unauthorized is ever stored here. Rows are written by the triggers below, in the same transaction as the
-- change, so no code path that changes a message/tag/subscription can forget to announce it. They are only useful for a
-- short while (a reconnecting stream replays what it missed; anything older gets a fresh snapshot), so the dispatcher deletes
-- rows older than a day.
--
-- kind (`entity_id` is the id of):
--   MESSAGE       a `messages` row: it arrived, or its read state for the user changed (`message_reads`).
--   TAG           a `posts` row: the user's tag on that post changed or was removed.
--   SUBSCRIPTION  a `market_subscriptions` row the user *bought* (changed, a note arrived, canceled, ...).
--   FULFILLMENT   a `market_subscriptions` row, for every Admin: any subscription of anyone, or their own read marker, changed.
CREATE TABLE inbox_events (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind VARCHAR NOT NULL CHECK (kind IN ('MESSAGE', 'TAG', 'SUBSCRIPTION', 'FULFILLMENT')),
    entity_id BIGINT NOT NULL,
    -- The *transaction's* start time (`NOW()`), in UTC like every timestamp the server reads and writes -- which is what the
    -- dispatcher's time cursor compares against; a row that commits a moment after a later one is still found, because the
    -- dispatcher re-reads a short window and de-duplicates.
    created_at TIMESTAMP NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);
-- The dispatcher's poll: the registered users' rows newer than a time.
CREATE INDEX inbox_events_user_created_idx ON inbox_events (user_id, created_at);
-- Pruning, and the "is this resume point still covered" check.
CREATE INDEX inbox_events_created_idx ON inbox_events (created_at);

-- Writes one row, unless the user is gone (a cascade deleting a user's messages/tags/subscriptions fires the triggers below
-- for rows that are going away with them, and a row for a deleted user would violate the foreign key).
CREATE FUNCTION inbox_record(p_user_id BIGINT, p_kind VARCHAR, p_entity_id BIGINT) RETURNS VOID AS $$
BEGIN
    IF p_user_id IS NULL THEN
        RETURN;
    END IF;
    INSERT INTO inbox_events (user_id, kind, entity_id)
    SELECT p_user_id, p_kind, p_entity_id WHERE EXISTS (SELECT 1 FROM users WHERE id = p_user_id);
END;
$$ LANGUAGE plpgsql;

-- A new Message: its sender, every member of its group (To/Cc), and whoever may list *every* message on the server.
-- (Bcc recipients are announced by `message_recipients` below: they're inserted after the message.)
CREATE FUNCTION inbox_message_inserted() RETURNS TRIGGER AS $$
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
CREATE TRIGGER inbox_message_inserted AFTER INSERT ON messages
    FOR EACH ROW EXECUTE FUNCTION inbox_message_inserted();

CREATE FUNCTION inbox_message_recipient_inserted() RETURNS TRIGGER AS $$
BEGIN
    PERFORM inbox_record(NEW.user_id, 'MESSAGE', NEW.message_id);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_message_recipient_inserted AFTER INSERT ON message_recipients
    FOR EACH ROW EXECUTE FUNCTION inbox_message_recipient_inserted();

-- A read/unread mark (`MarkMessagesRead`: a read is a row, unread deletes it) -- for the user's *other* tabs and devices.
CREATE FUNCTION inbox_message_read_changed() RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM inbox_record(OLD.user_id, 'MESSAGE', OLD.message_id);
    ELSE
        PERFORM inbox_record(NEW.user_id, 'MESSAGE', NEW.message_id);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_message_read_changed AFTER INSERT OR UPDATE OR DELETE ON message_reads
    FOR EACH ROW EXECUTE FUNCTION inbox_message_read_changed();

-- A tag added, moderated or removed: announced to the tagged user.
CREATE FUNCTION inbox_tag_changed() RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM inbox_record(OLD.tagged_user_id, 'TAG', OLD.post_id);
    ELSE
        PERFORM inbox_record(NEW.tagged_user_id, 'TAG', NEW.post_id);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_tag_changed AFTER INSERT OR UPDATE OR DELETE ON post_tags
    FOR EACH ROW EXECUTE FUNCTION inbox_tag_changed();

-- A subscription created, renewed, canceled, written to (a fulfillment note), marked read by its buyer...: announced to its
-- buyer (SUBSCRIPTION) and to every Admin (FULFILLMENT), whose Fulfillment tab lists every subscription.
CREATE FUNCTION inbox_announce_subscription(p_subscription_id BIGINT, p_buyer_id BIGINT) RETURNS VOID AS $$
DECLARE
    admin BIGINT;
BEGIN
    PERFORM inbox_record(p_buyer_id, 'SUBSCRIPTION', p_subscription_id);
    FOR admin IN SELECT id FROM users WHERE permissions @> '["ADMIN"]'::jsonb LOOP
        PERFORM inbox_record(admin, 'FULFILLMENT', p_subscription_id);
    END LOOP;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION inbox_subscription_changed() RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM inbox_announce_subscription(OLD.id, OLD.buyer_id);
    ELSE
        PERFORM inbox_announce_subscription(NEW.id, NEW.buyer_id);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_subscription_changed AFTER INSERT OR UPDATE OR DELETE ON market_subscriptions
    FOR EACH ROW EXECUTE FUNCTION inbox_subscription_changed();

-- Each host admin's own read marker on a subscription's fulfillment chat. A subscription's buyer has theirs inside the
-- subscription's `details` (`notes_last_read`); admins share the subscriptions, so each needs a marker of their own to have
-- unread notes of their own -- see `MarketSubscription.admin_notes_last_read`.
CREATE TABLE fulfillment_admin_reads (
    admin_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    market_subscription_id BIGINT NOT NULL REFERENCES market_subscriptions(id) ON DELETE CASCADE,
    last_read_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (admin_user_id, market_subscription_id)
);

-- Moving a marker changes only that admin's own unread count: announce to that admin alone, in their other tabs/devices.
CREATE FUNCTION inbox_fulfillment_admin_read_changed() RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM inbox_record(OLD.admin_user_id, 'FULFILLMENT', OLD.market_subscription_id);
    ELSE
        PERFORM inbox_record(NEW.admin_user_id, 'FULFILLMENT', NEW.market_subscription_id);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_fulfillment_admin_read_changed AFTER INSERT OR UPDATE OR DELETE ON fulfillment_admin_reads
    FOR EACH ROW EXECUTE FUNCTION inbox_fulfillment_admin_read_changed();
