-- Attempts at `ResetPassword`'s `current_password`, kept in the database (not in a server process's memory) so the limit holds
-- across replicas and restarts: checking a current password is a guessing oracle for anyone holding a copy of an access
-- token. One row per attempt; rows for an account are removed when it gets the password right, and rows older than an hour
-- are removed by the `delete_expired_tokens` job (the window counted is much shorter).
CREATE TABLE password_guesses (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users ON DELETE CASCADE,
  guessed_at TIMESTAMP NOT NULL DEFAULT now()
);
CREATE INDEX password_guesses_user_id_guessed_at_idx ON password_guesses (user_id, guessed_at);
CREATE INDEX password_guesses_guessed_at_idx ON password_guesses (guessed_at);
