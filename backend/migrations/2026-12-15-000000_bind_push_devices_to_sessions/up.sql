-- A native push registration belongs to the *session* (refresh token) that made it: signing that session out (or any other way it ends --
-- a password reset, expiry) takes its registrations with it, so a phone that signed out can't be sent message previews, whatever request of
-- the app was still in flight when it did. The foreign key is also what settles the race: a registration whose session was deleted an
-- instant before it was written fails (the insert waits for the delete), and one written first is removed by the delete's cascade.
--
-- Rows from before this column have no session (NULL) and stay as they are until the app registers again, which it does at every launch;
-- registering again binds the row to the registering session.
ALTER TABLE apns_devices ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
ALTER TABLE fcm_devices ADD COLUMN refresh_token_id BIGINT REFERENCES user_refresh_tokens(id) ON DELETE CASCADE;
CREATE INDEX apns_devices_refresh_token_id_idx ON apns_devices(refresh_token_id);
CREATE INDEX fcm_devices_refresh_token_id_idx ON fcm_devices(refresh_token_id);
