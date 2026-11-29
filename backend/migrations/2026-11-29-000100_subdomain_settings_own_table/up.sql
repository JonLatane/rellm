-- A user's Rellm Subdomain settings get a table of their own (they were six columns on `users`, which is at Diesel's
-- 32-column limit -- see `2026-11-26-000000_subdomain_settings_on_users`). One row per user that has ever had any of it;
-- no row means the defaults (no label, no admin grant, nothing shared, no stylesheet).
CREATE TABLE user_subdomains (
    user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    -- The DNS label the user holds (their lower-cased username, fixed when first enabled); NULL when none. Set only
    -- while the subdomain is enabled -- released when the grant and the subscription are both gone.
    subdomain VARCHAR,
    granted_by_admin BOOLEAN NOT NULL DEFAULT FALSE,
    share_followers BOOLEAN NOT NULL DEFAULT FALSE,
    share_following BOOLEAN NOT NULL DEFAULT FALSE,
    share_friends BOOLEAN NOT NULL DEFAULT FALSE,
    -- A serialized `CustomCSSConfiguration` (its `custom_css` text can be up to 64 KiB, so it is only loaded where served).
    custom_css JSONB
);

INSERT INTO user_subdomains (user_id, subdomain, granted_by_admin, share_followers, share_following, share_friends, custom_css)
SELECT id, subdomain, subdomain_granted_by_admin, subdomain_share_followers, subdomain_share_following,
       subdomain_share_friends, subdomain_custom_css
FROM users
WHERE subdomain IS NOT NULL OR subdomain_granted_by_admin OR subdomain_share_followers OR subdomain_share_following
   OR subdomain_share_friends OR subdomain_custom_css IS NOT NULL;

-- Reserves the label atomically -- two users whose paid checkouts or admin grants race can never both get it -- and
-- serves `logic::subdomains::resolve_subdomain`'s host lookup as an index probe.
CREATE UNIQUE INDEX idx_user_subdomains_subdomain ON user_subdomains (subdomain) WHERE subdomain IS NOT NULL;

DROP INDEX idx_users_subdomain;
ALTER TABLE users
    DROP COLUMN subdomain,
    DROP COLUMN subdomain_granted_by_admin,
    DROP COLUMN subdomain_share_followers,
    DROP COLUMN subdomain_share_following,
    DROP COLUMN subdomain_share_friends,
    DROP COLUMN subdomain_custom_css;
