-- A browser's Web Push subscription belongs to the *session* (refresh token) that registered it, like a native app's
-- (`2026-12-15-000000_bind_push_devices_to_sessions`): signing that session out -- or any other way it ends, a password reset, expiry --
-- takes the subscription with it, so a browser that signed out (or whose account was removed from it) can't be sent message previews. The
-- web app registers again whenever the reader signs in to an account that had notifications on (it remembers which).
--
-- Rows from before this column have no session (NULL) and stay as they are until the web app registers again, which it does once per page
-- load for every account the server still lists as registered; registering again binds the row to the registering session.
ALTER TABLE push_subscriptions ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
CREATE INDEX push_subscriptions_refresh_token_id_idx ON push_subscriptions(refresh_token_id);
