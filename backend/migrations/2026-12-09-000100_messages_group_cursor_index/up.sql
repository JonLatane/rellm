-- `GetMessages` lists a conversation newest first by `(created_at, id)` and continues a page from a `(created_at, id)`
-- cursor: this index serves that order, and the row-comparison seek, directly.
--
-- Built CONCURRENTLY (see metadata.toml: it can't run inside a transaction) so replicas already serving traffic can keep
-- inserting messages and marking them read while it builds.
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_messages_messaging_group_id_created_id
    ON messages(messaging_group_id, created_at DESC, id DESC);
