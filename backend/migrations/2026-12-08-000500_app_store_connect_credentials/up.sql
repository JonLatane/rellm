-- The App Store Connect API credentials (`AppStoreConnectConfig`) this server prices its App Store products with: one row at most.
-- A table of its own, not a `server_configurations` column: that table is at Diesel's 32-column limit, and the private key is
-- a secret that must never travel in the public `market_settings` JSON.
CREATE TABLE app_store_connect_credentials (
    singleton BOOLEAN PRIMARY KEY DEFAULT TRUE CHECK (singleton),
    issuer_id VARCHAR NOT NULL,
    key_id VARCHAR NOT NULL,
    private_key VARCHAR NOT NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);
