-- A user whose permissions change (promoted to Admin, granted the right to read messages by a purchase, demoted, ...) has an
-- inbox that no longer looks like the one their open or soon-to-resume `StreamInbox` last showed: a *delta* since their last
-- cursor can't contain the orders an Admin can suddenly see. So that change is announced too, as a RESET, and a stream that
-- hears one (live, or while replaying what it missed) sends a fresh snapshot instead (see `rpcs::inbox::stream_inbox`).
-- The same goes for the one setting the inbox snapshot carries, `friend_tag_moderation`: announcing a change to it is how the
-- user's other tabs and devices (and a page opened later from the shared snapshot) learn the new value.
--   RESET   the user's own row (`entity_id` = the user's id): their permissions or `friend_tag_moderation` changed.
ALTER TABLE inbox_events DROP CONSTRAINT inbox_events_kind_check;
ALTER TABLE inbox_events ADD CONSTRAINT inbox_events_kind_check
    CHECK (kind IN ('MESSAGE', 'TAG', 'SUBSCRIPTION', 'FULFILLMENT', 'RESET'));

CREATE FUNCTION inbox_permissions_changed() RETURNS TRIGGER AS $$
BEGIN
    PERFORM inbox_record(NEW.id, 'RESET', NEW.id);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_permissions_changed AFTER UPDATE OF permissions, friend_tag_moderation ON users
    FOR EACH ROW WHEN (OLD.permissions IS DISTINCT FROM NEW.permissions OR OLD.friend_tag_moderation IS DISTINCT FROM NEW.friend_tag_moderation)
    EXECUTE FUNCTION inbox_permissions_changed();
