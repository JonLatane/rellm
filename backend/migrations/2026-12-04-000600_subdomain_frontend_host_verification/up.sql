-- A custom frontend domain (`SubdomainSettings.custom_frontend_host`) only serves its owner's subdomain once they have
-- proven the domain is theirs by publishing a DNS TXT record (`_rellm-challenge.<host>` = `rellm-site-verification=<token>`;
-- `logic::subdomains`). `verification_token` is the random, per-claim value to publish; `verified_at` is when the server
-- last saw it (NULL = pending: stored and shown to its owner, but not resolved).
--
-- Domains already serving a site before this migration are grandfathered as verified.
ALTER TABLE subdomain_frontend_hosts
    ADD COLUMN verification_token VARCHAR NOT NULL DEFAULT '',
    ADD COLUMN verified_at TIMESTAMP;
UPDATE subdomain_frontend_hosts
    SET verification_token = md5(random()::text || clock_timestamp()::text || host),
        verified_at = NOW();
ALTER TABLE subdomain_frontend_hosts ALTER COLUMN verification_token DROP DEFAULT;
