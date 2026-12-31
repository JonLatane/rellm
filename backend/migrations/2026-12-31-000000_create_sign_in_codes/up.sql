-- One-time codes standing for a completed sign-in, for another client to redeem (`Login` with a `code_challenge`, then
-- `RedeemSignInCode`). Only the code's hash is kept, and `challenge` is itself the hash of a secret the server never sees until
-- the code is redeemed. A row goes when it is redeemed, revoked with the user's sessions, or swept once expired.
CREATE TABLE sign_in_codes (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  code_hash VARCHAR NOT NULL UNIQUE,
  challenge VARCHAR NOT NULL,
  -- The expiry the login asked for the session's refresh token; NULL = never.
  refresh_token_expires_at TIMESTAMP,
  expires_at TIMESTAMP NOT NULL
);
CREATE INDEX idx_sign_in_codes_user ON sign_in_codes(user_id);
CREATE INDEX idx_sign_in_codes_expires_at ON sign_in_codes(expires_at);
