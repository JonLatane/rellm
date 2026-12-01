-- A ledger of attempts to prove who someone is by something they *know* -- a password, or a one-time code sent to a phone/email --
-- kept in the database (not in a server process's memory) so the limits hold across replicas and restarts. Each attempt is recorded
-- *before* it is checked (so concurrent guesses can't all slip through on one count) and marked `succeeded` once it passes; the
-- limiter (`logic::auth_throttle`) counts the failures since the last success within a window, per `subject_key`. Who is guessing
-- (an address, a header) is deliberately not recorded: the limits are on what is being guessed at.
--
--   kind          'password' (the Login RPC), 'current_password' (ResetPassword), 'code' (SMS/email Login codes and the
--                 first-password confirmation code)
--   subject_key   SHA-256 of what is being guessed at: the account (its id, or -- for a username that doesn't exist -- the name,
--                 so unknown names are throttled exactly like real ones) or the contact method. Hashed so the table holds no
--                 usernames, phone numbers or email addresses of people who never signed up.
--   user_id       the account, when there is one, so its rows go when it is deleted.
-- Nothing counts for longer than a couple of days, so every row older than that is removed (by `delete_expired_tokens`, and by the
-- limiter itself as attempts come in).
CREATE TABLE auth_attempts (
  id BIGSERIAL PRIMARY KEY,
  kind VARCHAR NOT NULL,
  subject_key VARCHAR NOT NULL,
  user_id BIGINT REFERENCES users ON DELETE CASCADE,
  succeeded BOOLEAN NOT NULL DEFAULT FALSE,
  attempted_at TIMESTAMP NOT NULL DEFAULT now()
);
CREATE INDEX auth_attempts_subject_idx ON auth_attempts (kind, subject_key, attempted_at);
CREATE INDEX auth_attempts_user_idx ON auth_attempts (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX auth_attempts_attempted_at_idx ON auth_attempts (attempted_at);
