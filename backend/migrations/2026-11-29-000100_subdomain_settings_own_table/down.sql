ALTER TABLE users
    ADD COLUMN subdomain VARCHAR,
    ADD COLUMN subdomain_granted_by_admin BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN subdomain_share_followers BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN subdomain_share_following BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN subdomain_share_friends BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN subdomain_custom_css JSONB;

UPDATE users u SET
    subdomain = s.subdomain,
    subdomain_granted_by_admin = s.granted_by_admin,
    subdomain_share_followers = s.share_followers,
    subdomain_share_following = s.share_following,
    subdomain_share_friends = s.share_friends,
    subdomain_custom_css = s.custom_css
FROM user_subdomains s
WHERE s.user_id = u.id;

CREATE UNIQUE INDEX idx_users_subdomain ON users (subdomain) WHERE subdomain IS NOT NULL;
DROP TABLE user_subdomains;
