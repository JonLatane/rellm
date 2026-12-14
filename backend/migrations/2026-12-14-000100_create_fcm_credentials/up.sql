-- The Firebase Cloud Messaging service account (`FcmConfig`) this server pushes to the native Android app's devices with: at most
-- one row. Absent until an admin saves one; with no row the server falls back to its `FCM_SERVICE_ACCOUNT_JSON` environment variable.
-- A table of its own, not a `server_configurations` column: that table is at Diesel's 32-column limit, and the key file holds a
-- private key that must never travel in a public JSON column. Write-only: no RPC ever sends `service_account_json` back.
CREATE TABLE fcm_credentials (
    id BOOLEAN PRIMARY KEY DEFAULT TRUE CHECK (id),
    service_account_json VARCHAR NOT NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);
