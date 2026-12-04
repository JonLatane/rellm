-- Pending (unverified) claims have never served anything, so they are simply dropped.
DELETE FROM subdomain_frontend_hosts WHERE verified_at IS NULL;
ALTER TABLE subdomain_frontend_hosts
    DROP COLUMN verification_token,
    DROP COLUMN verified_at;
