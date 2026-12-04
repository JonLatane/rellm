-- More of a Rellm Subdomain's own site settings, beside `site_name`/`site_short_name`/`site_description`/`custom_tabs`
-- (2026-12-04-000400): its logo and colors (serialized `ServerLogo`/`ServerColors`), its own privacy and media policy
-- (shown after the server's) and its Countabilibar override. NULL = the owner never set it, so the virtual
-- `ServerConfiguration` has no logo and no colors (the parent's never show on a subdomain), the server's policies alone,
-- and the server's own Countabilibar choice. Bounded by `logic::subdomain_site`.
ALTER TABLE user_subdomains
    ADD COLUMN site_logo JSONB,
    ADD COLUMN site_colors JSONB,
    ADD COLUMN site_privacy_policy TEXT,
    ADD COLUMN site_media_policy TEXT,
    ADD COLUMN disable_countabilibar BOOLEAN;
