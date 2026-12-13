-- Firebase Cloud Messaging registration tokens registered by the native Android app (see `protos/messages.proto`'s
-- `RegisterFcmDeviceRequest`). One row per (user, registration token): a device signed in to several accounts on this server
-- registers its token once for each, and a user with several devices registers several tokens. The Android twin of `apns_devices`.
CREATE TABLE fcm_devices(
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  registration_token VARCHAR NOT NULL,
  -- The app's package name (its application ID), one per brand.
  package_name VARCHAR NOT NULL,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (user_id, registration_token)
);
