-- Whether the user themself named this session's device (`UpdateRefreshToken`). Until they do, the name is the client's to keep
-- current: `AccessToken` refreshes it, so a device that updates its browser or OS is listed under its new name.
ALTER TABLE user_refresh_tokens ADD COLUMN device_name_customized BOOLEAN NOT NULL DEFAULT FALSE;
