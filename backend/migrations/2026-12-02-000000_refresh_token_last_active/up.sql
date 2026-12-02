-- When a session was last active: the last time an access token was minted from its refresh token (see `generate_access_token`).
-- Kept on the refresh token itself rather than derived from `user_access_tokens`, which `delete_expired_tokens` sweeps once they
-- expire (they live 15 minutes), so the latest one would soon be gone.
ALTER TABLE user_refresh_tokens ADD COLUMN last_active_at TIMESTAMP NOT NULL DEFAULT now();
-- Existing sessions: the latest access token that hasn't been swept yet, else when they were created.
UPDATE user_refresh_tokens r
  SET last_active_at = COALESCE(
    (SELECT max(a.created_at) FROM user_access_tokens a WHERE a.refresh_token_id = r.id),
    r.created_at
  );
