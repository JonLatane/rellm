DROP INDEX idx_posts_recently_popular;
CREATE INDEX idx_posts_recently_popular
    ON posts (context, sort_published_at DESC)
    INCLUDE (unauthenticated_star_count, response_count)
    WHERE parent_post_id IS NULL AND user_id IS NOT NULL;
DROP TABLE user_saved_federated_posts;
DROP TABLE user_starred_federated_posts;
DROP TABLE user_saved_posts;
DROP TABLE user_starred_posts;
DROP FUNCTION count_user_starred_post();
ALTER TABLE posts DROP COLUMN authenticated_star_count;
DROP TABLE user_starred_media;
DROP TABLE user_saved_media;
DROP TABLE user_starred_federated_media;
DROP TABLE user_saved_federated_media;
