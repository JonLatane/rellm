-- Users tagged in Posts and Events (`Tag` in posts.proto). An Event is tagged through its own post, so this one table
-- covers both. `moderation` is `PENDING` (awaiting the tagged user's approval), `APPROVED` or `REJECTED`; a rejected row is kept
-- (hidden) so the author can't simply re-tag someone who already said no. `tagged_by_user_id` is who added the tag (the post's
-- author, or an Admin), nulled if that account is deleted.
CREATE TABLE post_tags (
    id BIGSERIAL PRIMARY KEY,
    post_id BIGINT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    tagged_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    tagged_by_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    moderation VARCHAR NOT NULL DEFAULT 'PENDING',
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP NOT NULL DEFAULT NOW(),
    UNIQUE (post_id, tagged_user_id)
);
-- `GetTags` (a user's own tags, newest first, optionally by moderation).
CREATE INDEX post_tags_tagged_user_idx ON post_tags (tagged_user_id, moderation, created_at DESC);

-- `User.friend_tag_moderation`: whether friends (mutual follows) may tag a user without approval (`UNMODERATED`) or every tag
-- waits for the user (`PENDING`, the default). A table of its own rather than a `users` column: `users` is at Diesel's
-- 32-column limit (see `subdomain_frontend_hosts`). No row means the default.
CREATE TABLE user_tag_settings (
    user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    friend_tag_moderation VARCHAR NOT NULL DEFAULT 'PENDING',
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);
