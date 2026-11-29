use std::time::SystemTime;

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::schema::post_tags;

/// A user tagged in a post or event -- see `Tag` in posts.proto. `moderation` is `PENDING`, `APPROVED`
/// or `REJECTED` (a rejected row is kept so the tagger can't just re-tag the user).
#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = post_tags)]
pub struct PostTag {
    pub id: i64,
    pub post_id: i64,
    pub tagged_user_id: i64,
    pub tagged_by_user_id: Option<i64>,
    pub moderation: String,
    pub created_at: SystemTime,
    pub updated_at: SystemTime,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = post_tags)]
pub struct NewPostTag {
    pub post_id: i64,
    pub tagged_user_id: i64,
    pub tagged_by_user_id: Option<i64>,
    pub moderation: String,
}

/// Every tag on `post_ids`, oldest first.
pub fn get_post_tags(post_ids: &[i64], conn: &mut PgPooledConnection) -> QueryResult<Vec<PostTag>> {
    if post_ids.is_empty() {
        return Ok(vec![]);
    }
    post_tags::table
        .filter(post_tags::post_id.eq_any(post_ids))
        .order((post_tags::created_at.asc(), post_tags::id.asc()))
        .load::<PostTag>(conn)
}
