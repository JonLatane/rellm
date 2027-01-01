use crate::db_connection::PgPool;
use std::sync::Arc;

pub struct RocketState {
    /// Small (see `db_connection::SERVER_POOL_SIZE`), and `get()` blocks the async worker thread it is called on. So a
    /// handler must never hold a connection across an `.await`: requests waiting in `get()` then occupy the workers the
    /// holders need to resume and give theirs back, and the whole server stalls until the pool times out. Take one,
    /// query, drop it, then await.
    pub pool: Arc<PgPool>,
    pub bucket: Arc<s3::Bucket>,
    pub tempdir: Arc<tempfile::TempDir>,
}
