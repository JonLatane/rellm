-- Panics and errors of this server's processes (`failures.rs`), for admins to read (`GetServerFailures`). One row per place in
-- the code they came from, with how often; `message` is the latest one's, without what might be personal data. `kind` and
-- `source` are the names of `ServerFailureKind`/`ServerFailureSource`. Rows not seen for a month are swept.
CREATE TABLE server_failures (
  id BIGSERIAL PRIMARY KEY,
  kind VARCHAR NOT NULL,
  source VARCHAR NOT NULL,
  component VARCHAR NOT NULL,
  location VARCHAR NOT NULL,
  message VARCHAR NOT NULL,
  server_version VARCHAR NOT NULL,
  occurrences BIGINT NOT NULL,
  first_at TIMESTAMP NOT NULL,
  last_at TIMESTAMP NOT NULL,
  UNIQUE (kind, source, component, location)
);
CREATE INDEX idx_server_failures_last_at ON server_failures(last_at);
