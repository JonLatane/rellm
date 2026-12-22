-- Which version of the server's policies each user accepted (`ServerInfo.*_policy_updated_at`). A table of its own since
-- `users` is near Diesel's column limit; no row means nothing has been accepted.
CREATE TABLE user_policy_acceptances (
  user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  privacy_policy_version TIMESTAMP,
  privacy_policy_accepted_at TIMESTAMP,
  media_policy_version TIMESTAMP,
  media_policy_accepted_at TIMESTAMP
);
