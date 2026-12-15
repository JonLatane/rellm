-- A native push registration belongs to the *session* (refresh token) that made it: signing that session out (or any other way it ends --
-- a password reset, expiry) takes its registrations with it, so a phone that signed out can't be sent message previews, whatever request of
-- the app was still in flight when it did. The foreign key is also what settles the race: a registration whose session was deleted an
-- instant before it was written fails (the insert waits for the delete), and one written first is removed by the delete's cascade.
--
-- Rows from before this column have no session (NULL), so nothing could ever remove one that belongs to a device that signed out. For these
-- two tables there are none in production (they were created in the same release), so a dev database's leftovers are simply dropped; the
-- apps register again at every launch, which binds a fresh row to the registering session.
ALTER TABLE apns_devices ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
ALTER TABLE fcm_devices ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
CREATE INDEX apns_devices_refresh_token_id_idx ON apns_devices(refresh_token_id);
CREATE INDEX fcm_devices_refresh_token_id_idx ON fcm_devices(refresh_token_id);

DELETE FROM apns_devices WHERE refresh_token_id IS NULL;
DELETE FROM fcm_devices WHERE refresh_token_id IS NULL;
