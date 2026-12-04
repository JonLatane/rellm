-- A tag the inbox shows carries its post as the tagged user may see it (title, link, content, media, whether they can see it at all),
-- and `post_tags` triggers announce only the tag itself. So editing a tagged post -- or changing who may see it -- is announced to
-- everyone tagged in it too: a TAG event whose `entity_id` is the post, the same as when their tag changes.
-- Only the columns the Tags tab shows (and a post's visibility/moderation, which decide whether it is shown at all) count: a post's
-- reply and star counters change all the time and say nothing a tag displays.
CREATE FUNCTION inbox_tagged_post_changed() RETURNS TRIGGER AS $$
DECLARE
    tagged BIGINT;
BEGIN
    FOR tagged IN SELECT DISTINCT tagged_user_id FROM post_tags WHERE post_id = NEW.id LOOP
        PERFORM inbox_record(tagged, 'TAG', NEW.id);
    END LOOP;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER inbox_tagged_post_changed
    AFTER UPDATE OF title, link, content, media, visibility, moderation, published_at ON posts
    FOR EACH ROW WHEN (
        OLD.title IS DISTINCT FROM NEW.title OR OLD.link IS DISTINCT FROM NEW.link OR OLD.content IS DISTINCT FROM NEW.content
        OR OLD.media IS DISTINCT FROM NEW.media OR OLD.visibility IS DISTINCT FROM NEW.visibility
        OR OLD.moderation IS DISTINCT FROM NEW.moderation OR OLD.published_at IS DISTINCT FROM NEW.published_at
    )
    EXECUTE FUNCTION inbox_tagged_post_changed();
