-- When a session was last active: the last time an access token was minted from its refresh token (see `generate_access_token`).
-- Kept on the refresh token itself rather than derived from `user_access_tokens`, which `delete_expired_tokens` sweeps once they
-- expire (they live 15 minutes), so the latest one would soon be gone.
ALTER TABLE user_refresh_tokens ADD COLUMN last_active_at TIMESTAMP NOT NULL DEFAULT now();
-- Existing sessions: when they were created...
UPDATE user_refresh_tokens SET last_active_at = created_at;
-- ...or, for those with an access token that hasn't been swept yet, the latest one. The access tokens are aggregated in one pass and
-- joined in (`user_access_tokens.refresh_token_id` has no index, so a lookup per refresh token would scan the whole table each time).
UPDATE user_refresh_tokens r
  SET last_active_at = latest.at
  FROM (
    SELECT refresh_token_id, max(created_at) AS at
    FROM user_access_tokens
    GROUP BY refresh_token_id
  ) latest
  WHERE latest.refresh_token_id = r.id AND latest.at > r.last_active_at;
