-- A Rellm Subdomain's own site identity and navigation (`SubdomainSettings.site_name`, `site_short_name`,
-- `site_description`, `custom_tabs`), alongside its stylesheet. NULL = the owner never set it, so the virtual
-- `ServerConfiguration` falls back to the owner's display name / username / bio and to the default subdomain tab set.
-- Bounded by `logic::subdomain_site` (100 / 30 / 10,000 characters; `custom_tabs` is a serialized
-- `CustomNavigationTabSet` of at most 12 tabs).
ALTER TABLE user_subdomains
    ADD COLUMN site_name VARCHAR,
    ADD COLUMN site_short_name VARCHAR,
    ADD COLUMN site_description TEXT,
    ADD COLUMN custom_tabs JSONB;
