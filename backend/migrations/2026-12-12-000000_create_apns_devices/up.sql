-- Apple Push Notification service device tokens registered by the native iOS/macOS app (see `protos/messages.proto`'s
-- `RegisterApnsDeviceRequest`). One row per (user, device token): a device signed in to several accounts on this server
-- registers its token once for each, and a user with several devices registers several tokens. The twin of
-- `push_subscriptions`, which holds browsers' Web Push subscriptions.
CREATE TABLE apns_devices(
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_token VARCHAR NOT NULL,
  -- The app's bundle identifier, which is the push's `apns-topic` (one app per brand, so it varies).
  bundle_id VARCHAR NOT NULL,
  -- Whether the token came from a build using Apple's sandbox service (run from Xcode) rather than production.
  sandbox BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (user_id, device_token)
);
