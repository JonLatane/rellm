use std::collections::HashMap;
use std::time::SystemTime;

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::schema::{post_tags, user_tag_settings};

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

/// `friend_tag_moderation` (`PENDING` or `UNMODERATED`, as stored) for each of `user_ids` that has changed it from the
/// default -- see `user_tag_settings`' migration. Users missing from the result use the default (`PENDING`).
pub fn get_friend_tag_moderations(
    user_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> QueryResult<HashMap<i64, String>> {
    if user_ids.is_empty() {
        return Ok(HashMap::new());
    }
    Ok(user_tag_settings::table
        .select((user_tag_settings::user_id, user_tag_settings::friend_tag_moderation))
        .filter(user_tag_settings::user_id.eq_any(user_ids))
        .load::<(i64, String)>(conn)?
        .into_iter()
        .collect())
}

/// Sets `user_id`'s `friend_tag_moderation` (`"PENDING"` or `"UNMODERATED"`).
pub fn set_friend_tag_moderation(
    user_id: i64,
    moderation: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<()> {
    insert_into(user_tag_settings::table)
        .values((
            user_tag_settings::user_id.eq(user_id),
            user_tag_settings::friend_tag_moderation.eq(moderation),
        ))
        .on_conflict(user_tag_settings::user_id)
        .do_update()
        .set((
            user_tag_settings::friend_tag_moderation.eq(moderation),
            user_tag_settings::updated_at.eq(SystemTime::now()),
        ))
        .execute(conn)?;
    Ok(())
}
