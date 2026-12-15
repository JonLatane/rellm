-- A browser's Web Push subscription belongs to the *session* (refresh token) that registered it, like a native app's
-- (`2026-12-15-000000_bind_push_devices_to_sessions`): signing that session out -- or any other way it ends, a password reset, expiry --
-- takes the subscription with it, so a browser that signed out (or whose account was removed from it) can't be sent message previews. The
-- web app registers again whenever the reader signs in to an account that had notifications on (it remembers which).
--
-- Rows from before this column have no session (NULL). They can't just be deleted: the web app finds out which accounts a browser is
-- registered for by asking the server, and registers the confirmed ones again once per page load, which binds the row to that session -- so a
-- browser still in use heals itself at its next visit, but only if its row is still there to be confirmed. What nobody has bound after
-- `UNBOUND_PUSH_GRACE` (14 days) is a browser nobody has opened since, often one that signed out before registrations belonged to sessions
-- (which nothing else would ever stop): it is no longer *sent to*, but the row stays -- the account's record of that opt-in, so a reader
-- who returns later is re-bound at once, however long they were away (it is never deleted by age; native APNs/FCM rows, which the apps
-- register again at every launch, are deleted after `UNBOUND_PUSH_RETENTION`, 180 days, by the `delete_expired_tokens` job). The
-- clock for both is the row's `created_at`, which registering again also resets, so it is restarted here: the periods are counted from this
-- deploy, not from when the browser first subscribed.
ALTER TABLE push_subscriptions ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
CREATE INDEX push_subscriptions_refresh_token_id_idx ON push_subscriptions(refresh_token_id);

UPDATE push_subscriptions SET created_at = now() WHERE refresh_token_id IS NULL;
