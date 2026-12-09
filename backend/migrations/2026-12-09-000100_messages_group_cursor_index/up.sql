-- `GetMessages` lists a conversation newest first by `(created_at, id)` and continues a page from a `(created_at, id)`
-- cursor: this index serves that order, and the row-comparison seek, directly.
CREATE INDEX idx_messages_messaging_group_id_created_id
    ON messages(messaging_group_id, created_at DESC, id DESC);
