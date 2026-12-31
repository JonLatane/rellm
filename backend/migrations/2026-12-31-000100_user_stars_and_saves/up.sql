-- Stars and saves that belong to an account (`StarPost`, `SavePost` and their `*FederatedPost` twins). Each row is one user's
-- mark on one post, with when they made it. Unauthenticated stars stay what they were: `posts.unauthenticated_star_count`.
CREATE TABLE user_starred_posts (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    post_id BIGINT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, post_id)
);
CREATE INDEX user_starred_posts_user_idx ON user_starred_posts (user_id, created_at DESC);
CREATE INDEX user_starred_posts_post_idx ON user_starred_posts (post_id, created_at DESC);

CREATE TABLE user_saved_posts (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    post_id BIGINT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, post_id)
);
CREATE INDEX user_saved_posts_user_idx ON user_saved_posts (user_id, created_at DESC);
CREATE INDEX user_saved_posts_post_idx ON user_saved_posts (post_id);

-- The same for posts that live elsewhere: other Rellm servers, Mastodon, Bluesky. `federated_post_id` is the *canonical* spelling
-- made by `marshaling::FederatedPostId` (documented on `FederatedPostRequest` in posts.proto), the only code that writes it. The
-- checks here are a backstop, not the validation.
CREATE TABLE user_starred_federated_posts (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    federated_post_id VARCHAR(800) NOT NULL CHECK (federated_post_id ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, federated_post_id)
);
CREATE INDEX user_starred_federated_posts_user_idx ON user_starred_federated_posts (user_id, created_at DESC);
CREATE INDEX user_starred_federated_posts_post_idx ON user_starred_federated_posts (federated_post_id, created_at DESC);

CREATE TABLE user_saved_federated_posts (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    federated_post_id VARCHAR(800) NOT NULL CHECK (federated_post_id ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, federated_post_id)
);
CREATE INDEX user_saved_federated_posts_user_idx ON user_saved_federated_posts (user_id, created_at DESC);

-- The same four for media (`StarMedia`, `SaveMedia`). Only Rellm servers have media with an ID, so `federated_media_id` is always
-- `{media id}@{frontend host}`.
CREATE TABLE user_starred_media (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    media_id BIGINT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, media_id)
);
CREATE INDEX user_starred_media_user_idx ON user_starred_media (user_id, created_at DESC);
CREATE INDEX user_starred_media_media_idx ON user_starred_media (media_id, created_at DESC);

CREATE TABLE user_starred_federated_media (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    federated_media_id VARCHAR(400) NOT NULL CHECK (federated_media_id ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, federated_media_id)
);
CREATE INDEX user_starred_federated_media_user_idx ON user_starred_federated_media (user_id, created_at DESC);
CREATE INDEX user_starred_federated_media_media_idx ON user_starred_federated_media (federated_media_id, created_at DESC);

CREATE TABLE user_saved_media (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    media_id BIGINT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, media_id)
);
CREATE INDEX user_saved_media_user_idx ON user_saved_media (user_id, created_at DESC);
CREATE INDEX user_saved_media_media_idx ON user_saved_media (media_id, created_at DESC);

CREATE TABLE user_saved_federated_media (
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    federated_media_id VARCHAR(400) NOT NULL CHECK (federated_media_id ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, federated_media_id)
);
CREATE INDEX user_saved_federated_media_user_idx ON user_saved_federated_media (user_id, created_at DESC);

-- How many `user_starred_posts` rows a post has, kept by a trigger so that deleting an account (which cascades to its stars)
-- is counted too. It exists for ranking (`RECENTLY_POPULAR_POSTS`) and for reading many posts' counts at once. It is left out of
-- `models::POST_COLUMNS`, so that saving a post that was read earlier can't write an old count back.
ALTER TABLE posts ADD COLUMN authenticated_star_count BIGINT NOT NULL DEFAULT 0;

CREATE FUNCTION count_user_starred_post() RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        UPDATE posts SET authenticated_star_count = authenticated_star_count + 1 WHERE id = NEW.post_id;
    ELSE
        UPDATE posts SET authenticated_star_count = authenticated_star_count - 1 WHERE id = OLD.post_id;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER count_user_starred_post AFTER INSERT OR DELETE ON user_starred_posts
    FOR EACH ROW EXECUTE FUNCTION count_user_starred_post();

-- As before (2026-10-20-000000_add_recently_popular_posts_index), covering the new count as well.
DROP INDEX idx_posts_recently_popular;
CREATE INDEX idx_posts_recently_popular
    ON posts (context, sort_published_at DESC)
    INCLUDE (unauthenticated_star_count, authenticated_star_count, response_count)
    WHERE parent_post_id IS NULL AND user_id IS NOT NULL;
