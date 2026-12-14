-- The APNs provider keys (`ApnsConfig`) this server pushes to the native app's devices with, one row per slot: `shared` (one
-- key for both Apple environments), or `production`/`sandbox` (a key of its own for that environment). Rows are absent until
-- an admin saves them; with no row at all the server falls back to its `APNS_*` environment variables.
-- A table of its own, not a `server_configurations` column: that table is at Diesel's 32-column limit, and the private key is
-- a secret that must never travel in a public JSON column. Write-only: no RPC ever sends `private_key` back.
CREATE TABLE apns_credentials (
    slot VARCHAR PRIMARY KEY CHECK (slot IN ('shared', 'production', 'sandbox')),
    team_id VARCHAR NOT NULL DEFAULT '',
    key_id VARCHAR NOT NULL DEFAULT '',
    private_key VARCHAR NOT NULL DEFAULT '',
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);
