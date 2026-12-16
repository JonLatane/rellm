DROP INDEX fcm_devices_refresh_token_id_idx;
DROP INDEX apns_devices_refresh_token_id_idx;
ALTER TABLE fcm_devices DROP COLUMN refresh_token_id;
ALTER TABLE apns_devices DROP COLUMN refresh_token_id;
