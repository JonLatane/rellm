-- A ledger of attempts to prove who someone is by something they *know* -- a password, or a one-time code sent to a phone/email --
-- kept in the database (not in a server process's memory) so the limits hold across replicas and restarts. Each attempt is recorded
-- *before* it is checked (so concurrent guesses can't all slip through on one count) and marked `succeeded` once it passes; the
-- limiter (`logic::auth_throttle`) counts the failures since the last success within a window, per `subject_key` and, where the
-- deployment can tell clients apart, per `client_key`.
--
--   kind          'password' (the Login RPC), 'current_password' (ResetPassword), 'code' (SMS/email Login codes and the
--                 first-password confirmation code)
--   subject_key   SHA-256 of what is being guessed at: the account (its id, or -- for a username that doesn't exist -- the name,
--                 so unknown names are throttled exactly like real ones) or the contact method. Hashed so the table holds no
--                 usernames, phone numbers or email addresses of people who never signed up.
--   client_key    SHA-256 of the client's network address (/64 for IPv6), when `RELLM_CLIENT_IP_SOURCE` says it can be trusted.
--   user_id       the account, when there is one (so an account's recent sign-in attempts can be shown to its owner).
-- Rows older than 30 days are removed by the `delete_expired_tokens` job.
CREATE TABLE auth_attempts (
  id BIGSERIAL PRIMARY KEY,
  kind VARCHAR NOT NULL,
  subject_key VARCHAR NOT NULL,
  client_key VARCHAR,
  user_id BIGINT REFERENCES users ON DELETE CASCADE,
  succeeded BOOLEAN NOT NULL DEFAULT FALSE,
  attempted_at TIMESTAMP NOT NULL DEFAULT now()
);
CREATE INDEX auth_attempts_subject_idx ON auth_attempts (kind, subject_key, attempted_at);
CREATE INDEX auth_attempts_client_idx ON auth_attempts (kind, client_key, attempted_at) WHERE client_key IS NOT NULL;
CREATE INDEX auth_attempts_user_idx ON auth_attempts (user_id, attempted_at) WHERE user_id IS NOT NULL;
CREATE INDEX auth_attempts_attempted_at_idx ON auth_attempts (attempted_at);
